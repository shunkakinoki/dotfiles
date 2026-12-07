#!@python3@/bin/python3
# Speaks the gnome-keyring control socket protocol directly.
# gnome-keyring-daemon --unlock (v48) ignores GNOME_KEYRING_CONTROL
# and always starts a new instance, so we bypass it entirely.
#
# Protocol (all big-endian):
#   1. connect to $XDG_RUNTIME_DIR/keyring/control (UNIX stream)
#   2. send \x00 — daemon reads our UID via SO_PEERCRED
#   3. send [oplen:4][op=1:4][pwlen:4][password bytes]
#          where oplen = 8 + 4 + len(password)
#   4. read [8:4][result:4] — result 0 = OK
import os
import socket
import stat
import struct
import sys

ALLOWED_KEYRING_EXES = (
    "gnome-keyring-daemon",
    ".gnome-keyring-daemon-wrapped",
)
ALLOWED_KEYRING_PREFIXES = (
    "/nix/store/",
    "/run/wrappers/bin/",
)
CAP_IPC_LOCK_BIT = 1 << 14


def _is_trusted_keyring_path(path):
    normalized = os.path.normpath(path)
    return (
        normalized == path
        and normalized.startswith(ALLOWED_KEYRING_PREFIXES)
        and os.path.basename(normalized) in ALLOWED_KEYRING_EXES
    )


def _read_effective_caps(peer_pid):
    with open(f"/proc/{peer_pid}/status", encoding="utf-8") as status_file:
        for line in status_file:
            if line.startswith("CapEff:"):
                return int(line.split(":", 1)[1].strip(), 16)
    return 0


def _read_cmdline_argv0(peer_pid):
    with open(f"/proc/{peer_pid}/cmdline", "rb") as cmdline_file:
        raw = cmdline_file.read()
    argv0 = raw.split(b"\x00", 1)[0]
    return argv0.decode("utf-8", errors="surrogateescape")


def _verify_peer(peer_pid, peer_uid, uid):
    if peer_uid != uid or peer_pid <= 0:
        raise RuntimeError(f"unexpected socket peer uid={peer_uid} pid={peer_pid}")
    try:
        peer_exe = os.readlink(f"/proc/{peer_pid}/exe")
    except PermissionError:
        # NixOS wraps gnome-keyring-daemon with CAP_IPC_LOCK, which marks the
        # process non-dumpable so same-UID readlink(/proc/<pid>/exe) raises
        # EACCES. Verify the kernel-enforced CAP_IPC_LOCK bit (unforgeable by
        # unprivileged same-UID processes) together with the Nix/wrapper argv[0].
        cap_eff = _read_effective_caps(peer_pid)
        argv0 = _read_cmdline_argv0(peer_pid)
        if not (cap_eff & CAP_IPC_LOCK_BIT) or not _is_trusted_keyring_path(argv0):
            raise RuntimeError(
                f"refusing to unlock non-keyring peer: "
                f"pid={peer_pid} cap_eff=0x{cap_eff:x} argv0={argv0}"
            ) from None
        return
    if not _is_trusted_keyring_path(peer_exe):
        raise RuntimeError(f"refusing to unlock non-keyring peer: {peer_exe}")


def unlock(password):
    uid = os.getuid()
    xdg = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{uid}")
    sock_path = os.path.join(xdg, "keyring", "control")
    st = os.lstat(sock_path)
    if not stat.S_ISSOCK(st.st_mode) or st.st_uid != uid:
        raise RuntimeError(f"bad socket: {sock_path}")
    pw = password.encode()
    oplen = 8 + 4 + len(pw)
    pkt = struct.pack(">II", oplen, 1) + struct.pack(">I", len(pw)) + pw
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(10)
        s.connect(sock_path)
        # Verify the peer listening on the user-owned socket is the genuine
        # gnome-keyring-daemon before transmitting the TPM2 master password.
        creds = s.getsockopt(
            socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i")
        )
        peer_pid, peer_uid, _peer_gid = struct.unpack("3i", creds)
        _verify_peer(peer_pid, peer_uid, uid)
        s.sendall(b"\x00")
        s.sendall(pkt)
        resp = b""
        while len(resp) < 8:
            chunk = s.recv(8 - len(resp))
            if not chunk:
                raise RuntimeError(f"daemon closed connection after {len(resp)} bytes")
            resp += chunk
    _, result = struct.unpack(">II", resp)
    return result


pw = sys.stdin.read().rstrip("\n")
result = unlock(pw)
codes = {0: "OK", 1: "DENIED", 2: "FAILED", 3: "NO_DAEMON"}
print(f"gnome-keyring unlock: {codes.get(result, result)}", flush=True)
sys.exit(0 if result == 0 else 1)
