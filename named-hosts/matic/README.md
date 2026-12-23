# matic (Framework 13 AMD AI 300)

Setup and operational notes for the `matic` NixOS host.

---

## Full Disk Encryption (LUKS + TPM2)

The root partition is encrypted with LUKS2. TPM2 auto-unlock is configured so no passphrase is needed on boot.

After a fresh install or kernel update, enroll the TPM2 key:

```bash
sudo systemd-cryptenroll --tpm2-device=auto /dev/nvme0n1p2
```

If the boot chain changes (firmware/kernel update), TPM2 will refuse and fall back to the passphrase. Re-enroll after booting with the passphrase.

TRIM passes through the encryption, so the daily `fstrim` can tell the SSD which
blocks are free. The setting applies from the next boot; `DISC-MAX` for the
`luks-…` device must not be `0B`:

```bash
lsblk -D
```

## Building and Switching

```bash
make build
make switch
```

The Makefile detects matic from its Framework 13 AMD AI 300 DMI identity, even
when a recovery generation still uses a generic hostname. `HOST=matic` remains
available as an explicit override.

Or use `boot` instead of `switch` for major config changes (avoids dbus reload issues):

```bash
sudo nixos-rebuild boot --flake .#matic --impure && sudo reboot
```

---

## Diagnosing an abrupt stop

`power-recorder` samples temperatures, load, I/O stalls, charger state, and
battery draw every 10 seconds and syncs each sample to disk. On every boot it
appends a verdict on the previous one to `stops.log`:

```bash
sudo tail -n 40 /var/log/power-recorder/stops.log   # clean or ABRUPT, last sample, SSD counters
sudo tail /var/log/power-recorder/samples-*.log     # the run-up to the stop
journalctl -b -1 -e                                 # the previous boot's journal
```

- **Clean:** something asked for the shutdown; the previous boot's journal names it.
- **ABRUPT, high CPU temperature in the last samples:** heat or a power limit.
- **ABRUPT, battery discharging while `ACAD.online=1`:** the charger cannot carry the load.
- **ABRUPT, `event=stall` or missing samples before the end:** the disk stopped
  answering. The machine looks off but is still running, and may recover. The
  hardware watchdog resets it only when a freeze blocks systemd for 20 minutes.
- **ABRUPT while asleep:** the host died in suspend.
- **Reset reason reported, or crash dumps above 0:** a kernel panic, watchdog, or
  hardware error; dumps are in `/var/lib/systemd/pstore`.

### Finding where a frozen disk request is stuck

`power-recorder-stalls` checks the disk every second from locked memory. Once
nothing has completed for 5 seconds while requests are outstanding, or an ext4
journal thread has been blocked in one wait that long, it captures block-layer
state in `/run/power-recorder`: every second for the first minute, then every
10 seconds. When the disk recovers, `power-recorder` copies the capture to disk
within seconds:

```bash
sudo sh -c 'ls /var/log/power-recorder/stall-*.log'
```

Each saved capture also adds a line to `samples-*.log`, which needs no root. It
gives the freeze's length, the most requests seen at once in each place, the
least free memory, and where the kernel's disk threads waited most often:

```bash
grep -h event=stall-capture /var/log/power-recorder/samples-*.log
```

**A freeze that ends in a reset loses its capture, because it exists only in RAM.**
Only stalls the disk recovered from before the reset are kept.

`no_progress` is the time since the device last completed a request, and
`seen` is how long the same request has shown up in consecutive samples.
Field 9 of `stat` counts requests from submission; `inflight` counts only those
the NVMe driver has started. Requests sent through the encryption count in field 9
of the partition, never of the whole disk. A flush the SSD is executing appears
only in `busy`. `flushes: no_progress` is the time since the SSD last finished one
while requests were outstanding; 15 seconds of that also counts as a freeze,
because reads can keep completing while a flush waits.

| During the stall | Where the request is |
| --- | --- |
| `busy` lists it with `.state=in_flight` | Started by the driver: in the SSD, or its completion was lost |
| Listed in `requeue_list`, `dispatch` or `*_rq_list` | Kernel block layer, waiting to be dispatched |
| Partition field 9 above 0, but no list shows a request | Block layer: a flush still waiting to be issued is on a list debugfs does not show |
| `dm-*` in flight, the partition's field 9 at 0, `dmcrypt_write=S` | Held back by a disk-speed cap on the program that sent it, so the SSD never sees it |
| `dm-*` in flight, the partition's field 9 at 0, `dmcrypt_write=D` | Encryption layer, above the disk; the `thread` lines show what its threads wait for |

**Never set `IOReadBandwidthMax`, `IOWriteBandwidthMax`, `IOReadIOPSMax` or
`IOWriteIOPSMax` on this host.** A capped program can hold the ext4 journal lock
while the kernel holds its requests back, and then every writer on `/` waits
while the SSD is idle. `eval-nixos-matic` refuses them in every system and user
unit. A cap set at runtime shows up here:

```bash
find /sys/fs/cgroup -name io.max -exec grep -H . {} +
```

The host has no disk swap, so `hibernate.target`, `hybrid-sleep.target`, and
`suspend-then-hibernate.target` are masked and `IdleAction` /
`HandleHibernateKey` / `HandleLidSwitchDocked` are ignored: the lid suspends on
battery, stays awake on AC, and a nearly empty battery shuts the host down.
Dirty writeback is capped (`vm.dirty_background_bytes = 64 MiB`,
`vm.dirty_bytes = 256 MiB`) and `nvme-hctm` sets volatile NVMe thermal
management thresholds (`TMT1 = 75C`, `TMT2 = 82C`) on boot.

---

## GNOME Keyring Auto-Unlock via TPM2

The system unlocks the GNOME Keyring automatically at login — including when using fingerprint auth — by storing the keyring password as a `systemd-creds` credential encrypted with the machine's TPM2 + host key. The credential can only be decrypted on this machine.

### One-time setup

After first running `make switch`, create the credential (requires sudo for TPM access):

```bash
sudo bash -c 'mkdir -p /etc/credstore.encrypted && \
  systemd-ask-password "Keyring password:" | \
  systemd-creds encrypt --name=gnome-keyring --with-key=tpm2+host \
  - /etc/credstore.encrypted/gnome-keyring.cred'
```

The keyring password must be your **system login password** (the one PAM uses when you log in with password).

### How it works

1. `pam_gnome_keyring.so` starts the keyring daemon during PAM session open (order 12600).
2. For **password login**: PAM forwards the password and the keyring auto-unlocks.
3. For **fingerprint login**: PAM has no password, so the keyring stays locked. Immediately after, `pam_exec.so type=open_session` (order 12610) runs a script that:
   - Decrypts the TPM2 credential via `systemd-creds decrypt` (runs as root, has TPM access)
   - Uses `runuser` to switch to the target user
   - Retries in the background until the keyring control socket is ready
   - Speaks the gnome-keyring **control socket protocol** directly to unlock the daemon
4. The script exits silently if the credential file does not exist.

> **Note:** `gnome-keyring-daemon --unlock` (v48+) ignores `GNOME_KEYRING_CONTROL` and always starts a fresh instance. The PAM script works around this by writing directly to `$XDG_RUNTIME_DIR/keyring/control` using the binary protocol: credentials byte + big-endian `[oplen][op=1][pwlen][password]`, reads `[8][result]`.

### Re-encrypting after keyring password change

If you change your keyring password (via seahorse), re-run the setup command above to update the credential.
