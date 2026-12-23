{
  inputs,
  username,
  ...
}:
import ../../hosts/nixos {
  inherit inputs username;
  hostname = "matic";
  isDesktop = true;
  userExtraGroups = [
    "input"
    "video"
    "audio"
    "docker"
    "keyd"
  ];
  modules = [
    # Framework 13" AMD AI 300 hardware support
    inputs.nixos-hardware.nixosModules.framework-amd-ai-300-series

    # Hardware configuration
    ./hardware-configuration.nix

    # Shared keyd config and application mapper wiring
    ../../config/keyd/default.nix

    # System configuration
    (
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        tailscaleSetFlags = [
          "--hostname=matic"
          "--accept-dns=true"
          "--accept-routes=false"
          "--operator=${username}"
          # Keep port 22 served by OpenSSH (sshAuthorizedKeys.matic) behind tailscale0
          # instead of Tailscale SSH, which cannot accept tagged servers on an untagged
          # personal workstation and intercepts port 22 before OpenSSH.
          "--ssh=false"
        ];
        sshAuthorizedKeys = import ../ssh-authorized-keys.nix;

        # Speaks the gnome-keyring control socket protocol directly.
        # gnome-keyring-daemon --unlock (v48) ignores GNOME_KEYRING_CONTROL
        # and always starts a new instance, so we bypass it entirely.
        #
        # Protocol (all big-endian):
        #   1. connect to $XDG_RUNTIME_DIR/keyring/control (UNIX stream)
        #   2. send \x00 - daemon reads our UID via SO_PEERCRED
        #   3. send [oplen:4][op=1:4][pwlen:4][password bytes]
        #          where oplen = 8 + 4 + len(password)
        #   4. read [8:4][result:4] - result 0 = OK
        keyringUnlockPy = pkgs.writeScript "unlock-gnome-keyring.py" (
          builtins.readFile (
            pkgs.replaceVars ./unlock-gnome-keyring.py {
              inherit (pkgs) python3;
            }
          )
        );

        # Runs as root, decrypts the TPM credential, then uses runuser to run
        # the Python unlock as the target user.
        keyringUnlockScript = pkgs.writeShellScript "gnome-keyring-tpm-unlock" (
          builtins.readFile (
            pkgs.replaceVars ./gnome-keyring-tpm-unlock.sh {
              logger = "${pkgs.util-linux}/bin/logger";
              systemd_creds = "${pkgs.systemd}/bin/systemd-creds";
              busctl = "${pkgs.systemd}/bin/busctl";
              id = "${pkgs.coreutils}/bin/id";
              sleep = "${pkgs.coreutils}/bin/sleep";
              env = "${pkgs.coreutils}/bin/env";
              runuser = "${pkgs.util-linux}/bin/runuser";
              unlock_py = keyringUnlockPy;
            }
          )
        );

        powerRecorder = pkgs.writeShellApplication {
          name = "power-recorder";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.findutils
            pkgs.gawk
            pkgs.gnugrep
            pkgs.nvme-cli
            pkgs.systemd
            pkgs.util-linux
          ];
          text = builtins.readFile ./power-recorder.sh;
        };

        stallSampler = pkgs.runCommandCC "stall-sampler" { meta.mainProgram = "stall-sampler"; } ''
          mkdir -p $out/bin
          $CC -O2 -Wall -Wextra -Werror ${./stall-sampler.c} -o $out/bin/stall-sampler
        '';
      in
      {
        # Reasonix's enforced Linux shell sandbox requires bubblewrap. Keep it
        # in the host system profile so the sandbox backend is available even
        # when Home Manager activation is interrupted or stale.
        environment.systemPackages = [
          pkgs.bubblewrap
          pkgs.nvme-cli
        ];

        # Boot loader (EFI/systemd-boot)
        boot.loader.systemd-boot.enable = true;
        boot.loader.systemd-boot.configurationLimit = 10;
        # The updater switches the system several times a day, and every system
        # generation pins a full closure until it is collected.
        nix.gc = {
          automatic = true;
          dates = "daily";
          options = "--delete-older-than 7d";
        };
        boot.loader.efi.canTouchEfiVariables = true;
        boot.loader.grub.enable = false;
        boot.loader.timeout = 3;

        # TPM2 auto-unlock for LUKS disk encryption
        boot.initrd.luks.devices."luks-eb20879c-a48d-4334-99a4-bf77a3ad289a".crypttabExtraOpts = [
          "tpm2-device=auto"
        ];
        # LUKS drops TRIM by default, so the weekly fstrim never reaches the SSD
        # and it treats every deleted block as live data. The cost is that the
        # raw drive shows which blocks are empty.
        boot.initrd.luks.devices."luks-eb20879c-a48d-4334-99a4-bf77a3ad289a".allowDiscards = true;

        # Filesystem, network, and kernel LPE zero-day hardening
        boot.kernel.sysctl = {
          "fs.protected_regular" = 2;
          "fs.protected_fifos" = 2;
          "fs.protected_symlinks" = 1;
          "fs.protected_hardlinks" = 1;
          "fs.suid_dumpable" = 0;

          # Keep NixOS's high inotify instance ceiling and raise watch limits above
          # 524,288 so concurrent agent worktrees and Docker watchers never
          # exhaust systemd .path units with ENOSPC.
          "fs.inotify.max_user_instances" = 524288;
          "user.max_inotify_instances" = 524288;
          "fs.inotify.max_user_watches" = 2097152;
          "user.max_inotify_watches" = 2097152;

          # Kernel exploit-mitigation sysctls (disable io_uring, unprivileged BPF,
          # kernel pointer leaks, TTY line-discipline autoload, and kexec; keep
          # ptrace_scope=1 so parent-child dev debuggers still work while blocking
          # arbitrary same-UID credential scraping).
          "kernel.io_uring_disabled" = 2;
          "kernel.unprivileged_bpf_disabled" = 1;
          "net.core.bpf_jit_harden" = 2;
          "kernel.kptr_restrict" = 2;
          "kernel.dmesg_restrict" = 1;
          "kernel.yama.ptrace_scope" = 1;
          "kernel.perf_event_paranoid" = 3;
          "kernel.kexec_load_disabled" = 1;
          "dev.tty.ldisc_autoload" = 0;

          # Network stack hardening (loose rp_filter=2 keeps Tailscale routing working)
          "net.ipv4.conf.all.accept_redirects" = 0;
          "net.ipv4.conf.default.accept_redirects" = 0;
          "net.ipv6.conf.all.accept_redirects" = 0;
          "net.ipv6.conf.default.accept_redirects" = 0;
          "net.ipv4.conf.all.send_redirects" = 0;
          "net.ipv4.conf.default.send_redirects" = 0;
          "net.ipv4.conf.all.accept_source_route" = 0;
          "net.ipv4.conf.default.accept_source_route" = 0;
          "net.ipv6.conf.all.accept_source_route" = 0;
          "net.ipv6.conf.default.accept_source_route" = 0;
          "net.ipv4.tcp_syncookies" = 1;
          "net.ipv4.icmp_echo_ignore_broadcasts" = 1;
          "net.ipv4.icmp_ignore_bogus_error_responses" = 1;
          "net.ipv4.conf.all.rp_filter" = 2;
          "net.ipv4.conf.default.rp_filter" = 2;

          # A hang otherwise leaves the machine frozen until someone power
          # cycles it, with nothing in the journal. Panicking lets efi_pstore
          # keep the dmesg, which systemd-pstore copies to
          # /var/lib/systemd/pstore on the next boot.
          "kernel.panic" = 10;
          "kernel.panic_on_oops" = 1;
          "kernel.softlockup_panic" = 1;
          # The kernel stops naming blocked tasks after ten by default, and one
          # disk stall uses those up.
          "kernel.hung_task_warnings" = -1;

          # Cap buffered writes into the encrypted NVMe SSD so sustained traffic
          # flushes continuously instead of building multi-GB writeback storms
          # that stall jbd2/dm-0 and spike controller temperature.
          "vm.dirty_background_bytes" = 67108864; # 64 MiB
          "vm.dirty_bytes" = 268435456; # 256 MiB
        };

        # powertop auto-tune turns the NMI watchdog off, so hard lockups are
        # never detected in-kernel. The SP5100 TCO hardware timer resets the
        # board when systemd stops petting it. systemd also stops when it touches
        # the disk during a freeze, and those have lasted almost ten minutes and
        # then cleared, so a short timeout resets a host that would recover.
        systemd.settings.Manager.RuntimeWatchdogSec = "20min";
        # Agent checkouts rewrite the free space several times a week.
        services.fstrim.interval = "daily";

        # Enable NVMe Host Controlled Thermal Management (volatile, reapplied
        # each boot) so the SSD throttles before reaching its 85C operating
        # limit and 90C warning threshold: TMT1=75C (348K), TMT2=82C (355K).
        systemd.services.nvme-hctm = {
          description = "Configure NVMe Host Controlled Thermal Management thresholds";
          wantedBy = [ "multi-user.target" ];
          unitConfig.ConditionPathExists = "/dev/nvme0";
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.nvme-cli}/bin/nvme feat hctm /dev/nvme0 --tmt1=348 --tmt2=355";
          };
        };

        # Agent fleets push this host into kernel OOM kills; with no swap at
        # all, reclaim has nothing to fall back on but page cache thrash.
        zramSwap.enable = true;

        # A single runaway user process (a language server reached 72G RSS)
        # drove the whole host into global OOM; reclaim stalled tailscaled
        # until its deadlock watchdog exited and the host dropped off the
        # tailnet. Capping user.slice keeps the OOM kill inside that cgroup and
        # leaves system services room to run.
        systemd.slices.user = {
          overrideStrategy = "asDropin";
          sliceConfig.MemoryMax = "80%";
        };

        # Prevent crashing processes from writing secret-bearing memory dumps to disk
        systemd.coredump.settings.Coredump = {
          Storage = "none";
          ProcessSizeMax = 0;
        };
        # The socket daemon skips itself when the kernel lacks coredump socket
        # support, and the unit bound to it then fails every switch. Crashes
        # still reach systemd-coredump through kernel.core_pattern.
        systemd.services.systemd-coredumpd.wantedBy = lib.mkForce [ ];

        # AMD power management & kernel heap/stack zero-day mitigations
        boot.kernelParams = [
          "amdgpu.abmlevel=3" # auto backlight management
          "amdgpu.runpm=1" # runtime power management for GPU
          "amd_pstate=active" # AMD P-state driver (better than acpi-cpufreq)
          "amdgpu.dcdebugmask=0x410" # disable PSR and REPLAY to fix screen flickering
          "slab_nomerge" # prevent cross-cache slab merging in heap UAF exploits
          "init_on_alloc=1" # zero newly allocated kernel pages/slabs
          "init_on_free=1" # zero freed kernel pages/slabs
          "page_alloc.shuffle=1" # randomize page allocator freelists
          "vsyscall=none" # remove fixed-address legacy vsyscall ROP page
          "randomize_kstack_offset=on" # randomize kernel stack offset per syscall
        ];

        # Networking
        networking.networkmanager = {
          dns = lib.mkForce "systemd-resolved";
          wifi = {
            powersave = true;
            scanRandMacAddress = true;
            macAddress = "stable-ssid";
          };
        };

        networking.nameservers = [
          "8.8.8.8"
          "8.8.4.4"
          "1.1.1.1"
          "1.0.0.1"
        ];

        # The shared NixOS base pins /etc/resolv.conf to public resolvers.
        # Release that override on matic so resolved can install its stub and
        # Tailscale can register the tailnet's split-DNS route through D-Bus.
        environment.etc."resolv.conf".text = lib.mkForce null;
        services.resolved = {
          enable = true;
          settings.Resolve.LLMNR = "false";
        };

        networking.firewall = {
          enable = true;
          trustedInterfaces = [ "tailscale0" ];
          allowedTCPPorts = [ ];
          allowedUDPPorts = [ ];
          logRefusedConnections = true;
        };

        # extraSetFlags is used instead of extraUpFlags because the latter only
        # applies when authKeyFile is set; `tailscale set` is applied on every boot.
        services.tailscale = {
          enable = true;
          useRoutingFeatures = "client";
          extraSetFlags = tailscaleSetFlags;
        };

        # Keep an independent, key-only recovery path when the Tailscale SSH
        # preference drifts. The firewall trusts tailscale0 but opens no public
        # TCP ports, so this sshd is reachable only through the tailnet.
        services.openssh = {
          enable = true;
          openFirewall = false;
          settings = {
            KbdInteractiveAuthentication = false;
            PasswordAuthentication = false;
            PermitEmptyPasswords = false;
            PermitRootLogin = "no";
            MaxAuthTries = 3;
            X11Forwarding = false;
            AllowAgentForwarding = false;
            PermitTunnel = false;
            LoginGraceTime = 30;
            ClientAliveInterval = 300;
            ClientAliveCountMax = 2;
            KexAlgorithms = [
              "sntrup761x25519-sha512@openssh.com"
              "curve25519-sha256"
              "curve25519-sha256@libssh.org"
            ];
            Ciphers = [
              "chacha20-poly1305@openssh.com"
              "aes256-gcm@openssh.com"
              "aes128-gcm@openssh.com"
            ];
            Macs = [
              "hmac-sha2-512-etm@openssh.com"
              "hmac-sha2-256-etm@openssh.com"
              "umac-128-etm@openssh.com"
            ];
          };
        };
        users.users.${username}.openssh.authorizedKeys.keys = sshAuthorizedKeys.matic;

        # nixos-rebuild starts tailscaled-set at boot or when its unit changes.
        # Reapply the same declared preferences during every switch as well.
        system.activationScripts.tailscalePreferences.text = ''
          if ${pkgs.tailscale}/bin/tailscale status >/dev/null 2>&1; then
            ${pkgs.tailscale}/bin/tailscale set ${lib.escapeShellArgs tailscaleSetFlags}
          fi
        '';

        # Audit logging
        security.auditd = {
          enable = true;
          # Without rotation auditd appends to one audit.log until the disk
          # fills.
          settings = {
            max_log_file = 1024;
            num_logs = 5;
            max_log_file_action = "rotate";
          };
        };
        security.audit = {
          enable = true;
          backlogLimit = 8192;
          rules = [
            # Only commands a logged-in user runs as root. Agents start hundreds
            # of processes a second; recording each one overflows the kernel
            # queue, stalls the disk, and rotates every useful record away
            # within the hour.
            "-a exit,always -F arch=b64 -S execve -F euid=0 -F auid>=1000 -F auid!=unset -k exec"
            "-a exit,always -F arch=b32 -S execve -F euid=0 -F auid>=1000 -F auid!=unset -k exec"
            "-a exit,always -F arch=b64 -S setuid,setgid,setresuid,setresgid -k priv_esc"
            "-a exit,always -F arch=b64 -S init_module,finit_module,delete_module -k kernel_modules"
            "-a exit,always -F arch=b32 -S init_module,finit_module,delete_module -k kernel_modules"
            "-a exit,always -F arch=b64 -S ptrace -k ptrace"
            "-a exit,always -F arch=b32 -S ptrace -k ptrace"
            "-w /etc/sudoers -p wa -k sudoers"
            "-w /etc/passwd -p wa -k identity"
            "-w /etc/shadow -p wa -k identity"
            "-w /etc/ssh -p wa -k ssh"
          ];
        };

        # auditd keeps its own log. A second copy in the journal pushes out the
        # boots that explain a crash.
        systemd.sockets.systemd-journald-audit.enable = false;
        services.journald.settings.Journal = {
          Storage = "persistent";
          SystemMaxUse = "4G";
          SystemKeepFree = "10G";
          MaxRetentionSec = "90day";
          # An abrupt stop loses everything since the last sync; the default
          # interval is five minutes.
          SyncIntervalSec = "15s";
        };

        # Heat, load, and power history in /var/log/power-recorder, with a
        # verdict on how each boot ended in stops.log.
        systemd.services.power-recorder = {
          description = "Record heat, load, and power for abrupt-stop diagnosis";
          wantedBy = [ "multi-user.target" ];
          after = [ "power-recorder-report.service" ];
          serviceConfig = {
            ExecStart = "${powerRecorder}/bin/power-recorder run";
            LogsDirectory = "power-recorder";
            Restart = "always";
            RestartSec = "10s";
            # Keep sampling while agents saturate the host.
            CPUWeight = 1000;
            OOMScoreAdjust = -900;
          };
        };
        # Keeps watching block-layer state in RAM while the disk, and so the
        # recorder above, is frozen. The recorder saves its captures afterwards.
        systemd.services.power-recorder-stalls = {
          description = "Capture block-layer state while the disk is stalled";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            ExecStart = lib.getExe stallSampler;
            RuntimeDirectory = "power-recorder";
            RuntimeDirectoryMode = "0700";
            RuntimeDirectoryPreserve = true;
            Restart = "always";
            RestartSec = "10s";
            CPUWeight = 1000;
            OOMScoreAdjust = -900;
          };
        };
        systemd.services.power-recorder-report = {
          description = "Record how the previous boot ended";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            LogsDirectory = "power-recorder";
            ExecStart = "${powerRecorder}/bin/power-recorder report";
          };
          # A switch must not record a second verdict for the same boot.
          restartIfChanged = false;
        };
        systemd.services.power-recorder-sleep = {
          description = "Mark system sleep in the power record";
          before = [ "sleep.target" ];
          wantedBy = [ "sleep.target" ];
          serviceConfig = {
            Type = "oneshot";
            LogsDirectory = "power-recorder";
            ExecStart = "${powerRecorder}/bin/power-recorder event sleep";
          };
        };

        # Docker
        virtualisation.docker = {
          enable = true;
          daemon.settings = builtins.fromJSON (
            builtins.readFile ../../home-manager/services/docker/daemon.json
          );
        };

        # Home Manager activation can take a long time (npm globals, cargo installs, etc.)
        systemd.services."home-manager-${username}".serviceConfig.TimeoutStartSec = lib.mkForce "30m";

        # Immutable root - prevents rm -rf / by blocking top-level entry removal
        systemd.services.immutable-root = {
          description = "Set immutable flag on /";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.e2fsprogs}/bin/chattr +i /";
            ExecStop = "${pkgs.e2fsprogs}/bin/chattr -i /";
          };
        };
        # Input remapping (xremap)
        hardware.uinput.enable = true;
        services.udev.extraRules = ''
          KERNEL=="uinput", GROUP="input", TAG+="uaccess", MODE:="0660", OPTIONS+="static_node=uinput"
          KERNEL=="event*", ATTRS{name}=="keyd virtual keyboard", GROUP="input", MODE:="0660"
          KERNEL=="event*", ATTRS{name}=="keyd virtual pointer", GROUP="input", MODE:="0660"
          # Prevent powertop autosuspend on touchpad so idle detection works on battery
          ACTION=="add", SUBSYSTEM=="i2c", DRIVERS=="i2c_hid_acpi", ATTRS{name}=="PIXA3854:00 093A:0274", ATTR{power/control}="on"
        '';

        # AMD graphics with hardware acceleration
        hardware.graphics.enable = true;
        hardware.graphics.extraPackages = with pkgs; [
          libva
          libva-vdpau-driver
          libvdpau-va-gl
        ];

        # Thunderbolt support
        services.hardware.bolt.enable = true;

        # GNOME Keyring - unlocked from a TPM2 credential, never from a password prompt
        services.gnome.gnome-keyring.enable = true;

        # Unlock the keyring every time a daemon publishes a control socket, not
        # only at login: pam_gnome_keyring starts one when the session opens, and
        # D-Bus activation starts another whenever the user session services are
        # restarted (a NixOS activation does that), which otherwise leaves a
        # locked secret service behind for the rest of the session.
        #
        # Credential stored at /etc/credstore.encrypted/gnome-keyring.cred - create once with:
        #   sudo bash -c 'mkdir -p /etc/credstore.encrypted && \
        #     systemd-ask-password "Keyring password:" | \
        #     systemd-creds encrypt --name=gnome-keyring --with-key=tpm2+host \
        #     - /etc/credstore.encrypted/gnome-keyring.cred'
        # PathChanged, not PathExists: PathExists restarts the oneshot every time it
        # exits while the socket is present, looping into start-limit-hit and
        # failing every NixOS switch. The timer's OnActiveSec covers a socket that
        # already exists when the watch starts.
        systemd.paths."gnome-keyring-tpm-unlock@" = {
          description = "Watch for a GNOME Keyring control socket for UID %i";
          partOf = [ "user@%i.service" ];
          pathConfig = {
            PathChanged = "/run/user/%i/keyring/control";
            Unit = "gnome-keyring-tpm-unlock@%i.service";
          };
        };

        systemd.services."gnome-keyring-tpm-unlock@" = {
          description = "Unlock the GNOME Keyring for UID %i from the TPM2 credential";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${keyringUnlockScript} %i";
          };
        };

        # The socket watch alone misses a daemon that replaces the old one at the
        # same control path, so a periodic pass catches any keyring left locked.
        systemd.timers."gnome-keyring-tpm-unlock@" = {
          description = "Periodically unlock a locked GNOME Keyring for UID %i";
          partOf = [ "user@%i.service" ];
          timerConfig = {
            OnActiveSec = "1min";
            OnUnitInactiveSec = "5min";
            Unit = "gnome-keyring-tpm-unlock@%i.service";
          };
        };

        # logind starts user@<uid>.service for every user session, so this is what
        # instantiates the watch for each logged-in UID without naming one here.
        # Upholds, not Wants: a NixOS switch can stop these instances without
        # starting them again, leaving the keyring locked.
        systemd.services."user@" = {
          overrideStrategy = "asDropin";
          upholds = [
            "gnome-keyring-tpm-unlock@%i.path"
            "gnome-keyring-tpm-unlock@%i.timer"
          ];
        };

        # YubiKey support
        services.pcscd.enable = true;
        services.udev.packages = [ pkgs.yubikey-personalization ];

        # Fingerprint authentication
        services.fprintd.enable = true;
        security.pam.services.greetd = {
          fprintAuth = true;
          enableGnomeKeyring = true;
        };
        security.pam.services.noctalia = {
          fprintAuth = true;
          rules.auth.fprintd.settings = {
            max-tries = -1;
            timeout = -1;
          };
        };
        security.pam.services.hyprlock = {
          fprintAuth = true;
        };
        security.pam.services.sudo = {
          fprintAuth = true;
        };
        security.pam.services.polkit-1 = {
          fprintAuth = true;
        };

        # Firmware updates
        services.fwupd.enable = true;

        # Power management
        powerManagement.enable = true;
        powerManagement.powertop.enable = true;
        services.upower.enable = true;
        # Shut down cleanly before the battery is empty; the default hybrid
        # sleep needs disk swap.
        services.upower.criticalPowerAction = "PowerOff";
        services.upower.percentageAction = 4;
        services.power-profiles-daemon.enable = false;
        services.auto-cpufreq = {
          enable = true;
          settings = {
            battery = {
              governor = "powersave";
              turbo = "never";
            };
            # Sustained agent load on AC runs the CPU into its 100C limit, and
            # the host then loses power without a shutdown. Cap the power
            # budget and the boost spikes above it.
            charger = {
              governor = "performance";
              turbo = "auto";
              platform_profile = "balanced";
              scaling_max_freq = 3500000;
            };
          };
        };
        # auto-cpufreq-gtk writes turbo overrides to /opt/auto-cpufreq/
        systemd.tmpfiles.rules = [
          "d /opt/auto-cpufreq 0755 root root -"
        ];

        # Power button behavior - lock screen instead of shutdown
        services.logind.settings.Login.HandlePowerKey = "lock";
        # Suspend on battery lid close; on AC, Hyprland locks on the lid switch event.
        # The host has no disk swap, so it cannot hibernate or hybrid-sleep.
        services.logind.settings.Login.HandleLidSwitch = "suspend";
        services.logind.settings.Login.HandleLidSwitchExternalPower = "ignore";
        services.logind.settings.Login.HandleLidSwitchDocked = "ignore";
        services.logind.settings.Login.HandleHibernateKey = "ignore";
        services.logind.settings.Login.IdleAction = "ignore";

        # Mask hibernation targets on this swapless host; keep sleep.target
        # and suspend.target enabled for battery lid-close suspend.
        systemd.targets.hibernate.enable = false;
        systemd.targets.hybrid-sleep.enable = false;
        systemd.targets.suspend-then-hibernate.enable = false;

        # Auto timezone (via geolocation)
        services.geoclue2.enable = true;
        services.localtimed.enable = true;

        # Audio (PipeWire)
        services.pipewire = {
          enable = true;
          alsa.enable = true;
          alsa.support32Bit = true;
          pulse.enable = true;
          wireplumber.enable = true;
        };
        services.pulseaudio.enable = false;
        security.rtkit.enable = true;

        # Bluetooth
        hardware.bluetooth.enable = true;
        hardware.bluetooth.powerOnBoot = true;

        # Login manager (greetd + tuigreet)
        services.greetd = {
          enable = true;
          settings = {
            default_session = {
              command = "${pkgs.tuigreet}/bin/tuigreet --time --remember --remember-session --asterisks --sessions /etc/greetd/wayland-sessions";
              user = "greeter";
            };
          };
        };
        # Ensure fprintd is ready before greetd starts to avoid PAM fingerprint timeout
        systemd.services.greetd.after = [ "fprintd.service" ];
        systemd.services.greetd.wants = [ "fprintd.service" ];

        # Restart fprintd after resume so the device isn't stuck in "already claimed" state
        systemd.services.fprintd-resume = {
          description = "Restart fprintd after resume to clear stale device claims";
          after = [
            "suspend.target"
          ];
          wantedBy = [
            "suspend.target"
          ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.systemd}/bin/systemctl restart fprintd.service";
          };
        };

        # Disk management
        services.gvfs.enable = true;
        services.udisks2.enable = true;

        # Provide Hyprland session file for tuigreet to discover
        environment.etc."greetd/wayland-sessions/hyprland.desktop".text = ''
          [Desktop Entry]
          Name=Hyprland
          Exec=uwsm start hyprland-uwsm.desktop
          Type=Application
        '';

        programs.hyprland = {
          enable = true;
          package = pkgs.hyprland;
          portalPackage = pkgs.xdg-desktop-portal-hyprland;
          xwayland.enable = true;
          withUWSM = true;
        };

        # Steam (for Wallpaper Engine assets)
        programs.steam.enable = true;

        programs.dconf.enable = true;

        xdg.portal = {
          enable = true;
          extraPortals = with pkgs; [
            xdg-desktop-portal-gtk
          ];
          config = {
            hyprland = {
              default = [
                "hyprland"
                "gtk"
              ];
              "org.freedesktop.impl.portal.Settings" = [
                "gtk"
              ];
            };
          };
        };

        # WiFi MT7925e fix (disable ASPM)
        boot.extraModprobeConfig = ''
          options mt7925e disable_aspm=1
        '';

        # Serve /bin and /usr/bin from the requesting process's PATH. Remote
        # build and CI tooling that drives this host over SSH runs its helper
        # scripts through hard-coded FHS paths such as /bin/bash and
        # /usr/bin/git, which a stock NixOS root does not provide.
        services.envfs.enable = true;

        # The PATH lookup is useless to a process that was started with a
        # scrubbed environment: `env -i PATH=/usr/bin:/bin /bin/bash` leaves
        # the shell asking envfs to resolve `git` against the very directories
        # envfs serves, so only the fallback set exists. Upstream ships just
        # `env` and `sh` there, which is short of what those helper scripts
        # call, so pin the rest of the FHS toolchain into the fallback.
        services.envfs.extraFallbackPathCommands = ''
          for fallbackPackage in ${
            lib.concatStringsSep " " (
              with pkgs;
              [
                bashInteractive
                coreutils
                findutils
                gawk
                git
                gnugrep
                gnused
              ]
            )
          }; do
            for fallbackBinary in "$fallbackPackage"/bin/*; do
              ln -sfn "$fallbackBinary" "$out/$(basename "$fallbackBinary")"
            done
          done
        '';

        # Enable nix-ld for running dynamically linked binaries
        programs.nix-ld.enable = true;
        programs.nix-ld.libraries = with pkgs; [
          alsa-lib
          at-spi2-atk
          atk
          cairo
          cups
          curl
          dbus
          expat
          gdk-pixbuf
          glib
          glibc
          gtk3
          libdrm
          libgbm
          libgcc
          libnl
          libsecret
          libx11
          libxcb
          libxcomposite
          libxdamage
          libxext
          libxfixes
          libxi
          libxkbcommon
          libxrandr
          libxrender
          libxshmfence
          libxtst
          mesa
          nspr
          nss
          openssl
          pango
          zlib
        ];

      }
    )

    # Fonts
    (
      { pkgs, ... }:
      {
        fonts.fontconfig.enable = true;
        fonts.packages = with pkgs; [
          inter
          ipaexfont
          ipafont
          joypixels
          nerd-fonts.jetbrains-mono
          noto-fonts-cjk-sans
          noto-fonts-cjk-serif
          noto-fonts-color-emoji
        ];
        fonts.fontconfig.defaultFonts = {
          serif = [
            "Noto Serif CJK JP"
            "DejaVu Serif"
          ];
          sansSerif = [
            "Inter"
            "Noto Sans CJK JP"
            "DejaVu Sans"
          ];
          monospace = [
            "JetBrainsMono Nerd Font"
            "Noto Sans Mono CJK JP"
          ];
          emoji = [
            "JoyPixels"
            "Noto Color Emoji"
          ];
        };
      }
    )

    # Home Manager integration
    inputs.home-manager.nixosModules.home-manager
    (
      { pkgs, ... }:
      {
        home-manager.backupFileExtension = "hm-backup";
        home-manager.extraSpecialArgs = {
          inherit pkgs username;
          isRunner = false;
          inputs = inputs // {
            host = (import ../../lib/host.nix) // {
              isDesktop = true;
              isMatic = true;
              nodeName = "matic";
            };
          };
        };
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        home-manager.users.${username} =
          {
            config,
            lib,
            pkgs,
            ...
          }:
          {
            imports = [
              ../../home-manager
            ];

            modules.tailscale.manageServeRoutes = true;

            # Fleet executor seats wake through this server's socket, so the
            # lingering user manager owns it and brings it back after a reboot.
            systemd.user.services.herdr-server = {
              Unit = {
                Description = "Herdr headless server";
                # Pane shells and agents live in this unit's cgroup, so restarting it
                # on switch kills every lane. A new herdr binary applies on the next
                # natural server restart instead.
                X-SwitchMethod = "keep-old";
              };
              Service = {
                ExecStart = "${pkgs.bash}/bin/bash ${../../home-manager/services/herdr/start.sh} ${pkgs.llm-agents.herdr}/bin/herdr";
                Restart = "on-failure";
                RestartSec = "5s";
                LimitNOFILE = 65536;
                Environment = [
                  "HERDR_ENV=1"
                  "SHELL=${config.home.profileDirectory}/bin/bash"
                  "PATH=/run/wrappers/bin:${config.home.homeDirectory}/.nix-profile/bin:/etc/profiles/per-user/${username}/bin:/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin"
                ];
                EnvironmentFile = [ "-${config.home.homeDirectory}/dotfiles/.env" ];
              };
              Install.WantedBy = [ "default.target" ];
            };

            # Animated wallpaper via Wallpaper Engine
            services.linux-wallpaperengine = {
              enable = true;
              assetsPath = "${config.home.homeDirectory}/.local/share/Steam/steamapps/common/wallpaper_engine/assets";
              fps = 1;
              audio.silent = true;
              wallpapers = [
                {
                  monitor = "eDP-1";
                  wallpaperId = "2826529529";
                  scaling = "fill";
                  extraOptions = [
                    "--no-audio-processing"
                    "--disable-mouse"
                    "--disable-parallax"
                    "--disable-particles"
                  ];
                }
              ];
            };

            # Force RADV (hardware Vulkan) for wallpaper engine instead of lavapipe (software rendering)
            systemd.user.services.linux-wallpaperengine.Service.Environment = [
              "VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/radeon_icd.x86_64.json"
            ];

            home.sessionVariables = {
              VK_DRIVER_FILES = "/run/opengl-driver/share/vulkan/icd.d/radeon_icd.x86_64.json";
            };

            # Pause animated wallpaper on battery to save power (SIGSTOP/SIGCONT)
            systemd.user.services.wallpaper-power-monitor = {
              Unit = {
                Description = "Pause wallpaper engine on battery, resume on AC";
                After = [ "linux-wallpaperengine.service" ];
                BindsTo = [ "linux-wallpaperengine.service" ];
              };
              Service = {
                Type = "simple";
                Restart = "on-failure";
                RestartSec = 5;
                ExecStart = pkgs.writeShellScript "wallpaper-power-check" (
                  builtins.readFile (
                    pkgs.replaceVars ../../scripts/wallpaper-power-check.sh {
                      ac_supply_path = "/sys/class/power_supply/ACAD/online";
                      systemctl = "${pkgs.systemd}/bin/systemctl";
                      kill = "${pkgs.coreutils}/bin/kill";
                      sleep = "${pkgs.coreutils}/bin/sleep";
                    }
                  )
                );
              };
              Install.WantedBy = [ "linux-wallpaperengine.service" ];
            };

            # Agenix configuration for GitHub SSH key
            age.identityPaths = [ "/home/${username}/.ssh/id_ed25519" ];
            age.secrets = builtins.mapAttrs (
              name: value:
              {
                inherit (value) file;
              }
              // (
                if name == "keys/id_github.age" then
                  {
                    path = "/home/${username}/.ssh/id_ed25519_github";
                    mode = "0600";
                  }
                else
                  { }
              )
            ) (import ./secrets.nix);

            # Ensure SSH directory exists before agenix tries to deploy secrets
            home.activation.ensureSshDirectory = lib.hm.dag.entryBefore [ "writeBoundary" ] ''
              $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/ensure-directory.sh}" "700" "${config.home.homeDirectory}/.ssh"
            '';

            # Ensure agenix config directory exists
            home.activation.ensureAgenixDirectory = lib.hm.dag.entryBefore [ "writeBoundary" ] ''
              $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/ensure-directory.sh}" "700" "${config.home.homeDirectory}/.config/agenix"
            '';

            # Manually deploy agenix secrets during activation
            home.activation.deployAgenixSecrets = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/deploy-agenix-secret.sh}" \
                "${config.home.homeDirectory}/.ssh/id_ed25519_github" \
                "${builtins.toString ../galactica/keys/id_ed25519.age}" \
                "${config.home.homeDirectory}/.ssh/id_ed25519" \
                "${pkgs.rage}/bin/rage"
            '';

            # GPG agent configuration
            services.gpg-agent = {
              enable = true;
              enableSshSupport = false;
              pinentry.package = pkgs.pinentry-gnome3;
              defaultCacheTtl = 2147483647;
              maxCacheTtl = 2147483647;
            };

            # GPG_TTY is set in fish shell init instead of sessionVariables
            # because it needs to be evaluated dynamically per shell session
            programs.fish.interactiveShellInit = lib.mkAfter ''
              set -gx GPG_TTY (tty)
            '';
          };
      }
    )
  ];
}
