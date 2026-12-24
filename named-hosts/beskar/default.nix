# Beskar - Ubuntu Linux dedicated T3 Code server
{
  inputs,
  system ? "x86_64-linux",
}:
let
  username = "root";
  inherit (inputs) home-manager;
  overlays = import ../../overlays { inherit inputs; };
  nixpkgsConfig = import ../../lib/nixpkgs-config.nix {
    nixpkgsLib = inputs.nixpkgs.lib;
  };
  pkgs = import inputs.nixpkgs {
    inherit system overlays;
    config = nixpkgsConfig;
  };
  baseHost = import ../../lib/host.nix;
  tailscaleUpArgs = [
    "--reset"
    "--operator=${username}"
    "--accept-dns=true"
    # Tailscale SSH lets cloud sessions ship here under the tailnet SSH policy,
    # as they do on Kamino workers; they hold no fleet OpenSSH key.
    "--ssh=true"
  ];
  sshAuthorizedKeys = import ../ssh-authorized-keys.nix;
  authorizedKeysFile = pkgs.writeText "beskar-authorized-keys" (
    pkgs.lib.concatStringsSep "\n" sshAuthorizedKeys.beskar + "\n"
  );
  mkCloudflaredBeskarIngressService =
    {
      description,
      metricsAddr,
    }:
    {
      Unit = {
        Description = description;
        After = [
          "network-online.target"
          "cliproxyapi.service"
        ];
        Wants = [
          "network-online.target"
          "cliproxyapi.service"
        ];
        ConditionPathExists = "%h/.config/cloudflared/beskar-ingress.token";
        # Keep active tunnel connectors running across home-manager switches so
        # dotfiles-updater never tears down all edge connections or aborts
        # in-flight LLM streams (which returns Cloudflare 530).
        X-SwitchMethod = "keep-old";
      };
      Service = {
        Type = "simple";
        ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate --metrics ${metricsAddr} run --token-file %h/.config/cloudflared/beskar-ingress.token";
        Restart = "always";
        RestartSec = 3;
        UMask = "0077";
        NoNewPrivileges = true;
        LimitCORE = 0;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        MemoryDenyWriteExecute = true;
        RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
      };
      Install.WantedBy = [ "default.target" ];
    };
in
home-manager.lib.homeManagerConfiguration {
  inherit pkgs;
  extraSpecialArgs = {
    inherit username pkgs;
    isRunner = false;
    inputs = inputs // {
      host = baseHost // {
        isAndor = false;
        isBeskar = true;
        isKyber = false;
        isK3sServer = false;
        k3s = null;
        nodeName = "beskar";
      };
    };
  };
  modules = [
    ../../home-manager/default.nix
    (
      { config, lib, ... }:
      {
        home = {
          inherit username;
          homeDirectory = lib.mkForce "/root";
          activation.backupExistingFiles = lib.mkForce {
            before = [ "checkLinkTargets" ];
            after = [ ];
            data = ''
              ${pkgs.bash}/bin/bash "${../../hosts/linux/activate-backup-files.sh}" "$newGenPath/home-files"
            '';
          };
          activation.installT3RuntimeLibs = config.lib.dag.entryAfter [ "writeBoundary" ] ''
            $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate-t3-runtime-libs.sh}
          '';
          activation.hardenSshd = config.lib.dag.entryAfter [ "writeBoundary" ] ''
            $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate-sshd.sh}
          '';
          activation.hardenNetwork = config.lib.dag.entryAfter [ "writeBoundary" ] ''
            export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
            $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate-net-hardening.sh}
          '';
          activation.capUserMemory = config.lib.dag.entryAfter [ "writeBoundary" ] ''
            export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
            $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate-user-memory-ceiling.sh}
          '';
          activation.configureDiskHygiene = config.lib.dag.entryAfter [ "writeBoundary" ] ''
            export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
            $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate-disk-hygiene.sh}
          '';
          activation.authorizeFleetSsh = config.lib.dag.entryAfter [ "linkGeneration" ] ''
            $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/authorize-ssh-keys.sh}" ${authorizedKeysFile} "${config.home.homeDirectory}/.ssh" ${pkgs.openssh}/bin/ssh-keygen
          '';
        };

        programs.home-manager.enable = true;
        xdg.enable = true;

        # The user manager is the distro systemd. Nix systemctl (260+) fails to
        # reach Ubuntu's older user bus, which breaks activation helpers like
        # ensureT3Service and reloadSystemd.
        systemd.user.systemctlPath = "/usr/bin/systemctl";

        # Cap the aggregate t3code slice tree below user@0.service (80%) so
        # co-located interactive agent sessions cannot exhaust host RAM or swap
        # and starve sibling services. Setting the ceiling on both parent
        # app-t3code.slice and app-t3code-agents.slice (90- sorts after
        # user.control's runtime 50-Memory*.conf drop-ins) guarantees the cap
        # holds even if the launcher updates app-t3code-agents.slice at runtime.
        xdg.configFile."systemd/user/app-t3code.slice.d/10-memory.conf".text = ''
          [Slice]
          MemoryHigh=48G
          MemoryMax=56G
          MemorySwapMax=0
        '';

        xdg.configFile."systemd/user/app-t3code-agents.slice.d/90-memory.conf".text = ''
          [Slice]
          MemoryHigh=48G
          MemoryMax=56G
          MemorySwapMax=0
        '';

        # Each t3code agent runs in its own transient app-t3code-agents-<id>.slice;
        # this prefix drop-in caps every one below the aggregate slice ceiling so a
        # runaway test suite is OOM-killed inside its lane instead of saturating
        # sibling lanes or dragging all of user.slice into reclaim.
        # Keep MemoryMax above /tmp's 32G tmpfs ceiling so tmpfs shmem charged to
        # the slice cannot starve anonymous process memory into an OOM loop.
        # Swap is off so the kill lands in seconds rather than after a swap storm.
        xdg.configFile."systemd/user/app-t3code-agents-.slice.d/10-memory.conf".text = ''
          [Slice]
          MemoryHigh=36G
          MemoryMax=48G
          MemorySwapMax=0
        '';

        # Planner survey scopes each carry their own cap, but dozens run at once
        # under openclaw.slice; align MemoryHigh with child openclaw-agents.slice
        # (70%) so kernel reclaim engages before the hard ceiling, and keep
        # MemoryMax below user@0.service (80%) so sibling services retain headroom.
        xdg.configFile."systemd/user/openclaw.slice.d/10-memory.conf".text = ''
          [Slice]
          MemoryHigh=70%
          MemoryMax=76%
          MemorySwapMax=0
        '';

        modules.tailscale = {
          enable = true;
          installSystemService = true;
          manageServeRoutes = true;
          extraUpArgs = tailscaleUpArgs;
        };

        systemd.user.services.herdr-server =
          let
            homeDir = config.home.homeDirectory;
          in
          {
            Unit = {
              Description = "Herdr headless fleet server";
              # Pane shells and agents live in this unit's cgroup, so restarting it
              # on switch kills every lane. A new herdr binary applies on the next
              # natural server restart instead.
              X-SwitchMethod = "keep-old";
            };
            Service = {
              Type = "simple";
              ExecStart = "${pkgs.bash}/bin/bash ${../../home-manager/services/herdr/start.sh} ${pkgs.llm-agents.herdr}/bin/herdr";
              WorkingDirectory = homeDir;
              Restart = "on-failure";
              RestartSec = "5s";
              # Pane shells share this cgroup, so a runaway test there must be
              # OOM-killed on its own: OOMPolicy=continue keeps systemd from
              # stopping the server (and every lane) after the kernel kills it.
              MemoryMax = "48G";
              MemorySwapMax = "0";
              OOMPolicy = "continue";
              LimitNOFILE = 65536;
              Environment = [
                "HOME=${homeDir}"
                "HERDR_ENV=1"
                "SHELL=${config.home.profileDirectory}/bin/bash"
                # Beskar mounts /tmp on a 32 GiB RAM-backed tmpfs; route agent
                # and survey scratch onto /var/tmp (/dev/md2) so scratch files
                # cannot starve RAM.
                "TMPDIR=/var/tmp"
                "PATH=${homeDir}/.local/bin:${homeDir}/.bun/bin:${homeDir}/.bun/install/global/node_modules/.bin:${config.home.profileDirectory}/bin:/usr/local/bin:/usr/bin:/bin"
              ];
              EnvironmentFile = [ "-${homeDir}/dotfiles/.env" ];
            };
            Install.WantedBy = [ "default.target" ];
          };

        systemd.user.services.cloudflared-beskar-ingress = mkCloudflaredBeskarIngressService {
          description = "Cloudflare Tunnel for Beskar ingress (primary)";
          metricsAddr = "127.0.0.1:20241";
        };

        systemd.user.services.cloudflared-beskar-ingress-2 = mkCloudflaredBeskarIngressService {
          description = "Cloudflare Tunnel for Beskar ingress (secondary)";
          metricsAddr = "127.0.0.1:20242";
        };

        systemd.user.services.beskar-root-guard = {
          Unit.Description = "Self-heal Beskar root directory permissions and systemd-resolved DNS";
          Service = {
            Type = "oneshot";
            ExecStart = "${pkgs.bash}/bin/bash ${./guard-root-permissions.sh}";
            Environment = [
              "PATH=${pkgs.coreutils}/bin:/usr/bin:/bin"
            ];
            UMask = "0077";
            NoNewPrivileges = true;
            LimitCORE = 0;
            LockPersonality = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            MemoryDenyWriteExecute = true;
            RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
          };
        };

        systemd.user.timers.beskar-root-guard = {
          Unit.Description = "Run Beskar root directory permissions and DNS guard every minute";
          Timer = {
            OnBootSec = "1m";
            OnUnitActiveSec = "1m";
            Unit = "beskar-root-guard.service";
          };
          Install.WantedBy = [ "timers.target" ];
        };
      }
    )
  ];
}
