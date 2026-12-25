# Kamino - root-managed Ubuntu worker host, without Kyber production services.
{
  inputs,
  name ? "kamino",
}:
let
  username = "root";
  overlays = import ../../overlays { inherit inputs; };
  pkgs = import inputs.nixpkgs {
    system = "x86_64-linux";
    inherit overlays;
    config = import ../../lib/nixpkgs-config.nix { nixpkgsLib = inputs.nixpkgs.lib; };
  };
  host = (import ../../lib/host.nix) // {
    isAndor = false;
    isGalactica = false;
    isKamino = true;
    isKyber = false;
    isMatic = false;
    isViper = false;
    isDesktop = false;
    isK3sServer = false;
    k3s = null;
    nodeName = name;
    t3ConnectDisabled = builtins.elem name t3ConnectDisabledHosts;
    inherit isCiBox;
  };
  # Crabbox static-SSH CI boxes. Tailnet port 22 reaches OpenSSH here because
  # Tailscale SSH sometimes closes a multiplexed session without sending
  # `exit-status`, which fails Crabbox workspace-owner calls closed.
  inherit (import ./fleet.nix { }) ciBoxHosts;
  isCiBox = builtins.elem name ciBoxHosts;
  herdrMode = if isCiBox then "disabled" else "enabled";
  tailscaleUpArgs = [
    "--hostname=${name}"
    "--accept-dns=true"
    # Other workers use Tailscale SSH identity policy for host login.
    "--ssh=${if isCiBox then "false" else "true"}"
  ]
  ++ exitNodeArgs;
  # Crabbox-only CI workers. Activation removes any T3 link and service here
  # and the keepalive timer is not installed, so nothing recreates them.
  t3ConnectDisabledHosts = [ "kamino7" ] ++ ciBoxHosts;
  t3ConnectMode = if host.t3ConnectDisabled then "disabled" else "publish-only";
  tunnelEntries = builtins.fromJSON (builtins.readFile ../../kamino-tunnels.json);
  hostTunnelEntries = builtins.filter (entry: entry.host == name) tunnelEntries;
  isEgressHost = hostTunnelEntries != [ ];
  # Per-account egress region: an entry's exit_node decides where that
  # credential's traffic leaves from. It may name one exit node or a pool; the
  # first is the host's baseline and the rotation daemon may switch the host to
  # any other entry in the pool. One host carries at most one credential in
  # practice, so disagreeing entries are a mapping bug, not a preference.
  declaredExitNodeLists = pkgs.lib.unique (
    map (
      entry:
      let
        value = entry.exit_node or [ ];
      in
      if builtins.isList value then value else [ value ]
    ) hostTunnelEntries
  );
  exitNodeList =
    if pkgs.lib.length declaredExitNodeLists > 1 then
      throw "kamino-tunnels.json: entries for ${name} disagree on exit_node"
    else
      builtins.head (declaredExitNodeLists ++ [ [ ] ]);
  exitNode = builtins.head (exitNodeList ++ [ "" ]);
  # An exit node moves the whole host, so a host shared with another provider's
  # OAuth would drag that credential into the same region. Two credentials of one
  # provider may share a host: the rotation daemon is allowed to land a second
  # Codex account on a Codex host, and both then use that region on purpose.
  hostFamilies = pkgs.lib.unique (
    map (
      entry:
      if (entry.provider or "") != "" then
        entry.provider
      else
        builtins.elemAt (pkgs.lib.splitString "-" (entry.credential or "")) 0
    ) hostTunnelEntries
  );
  exitNodeArgs =
    if exitNode == "" then
      [ ]
    else if builtins.elem name exitNodeList then
      throw "kamino-tunnels.json: ${name} cannot use itself as an exit node"
    else if pkgs.lib.length hostFamilies > 1 then
      throw "kamino-tunnels.json: ${name} carries several credentials, so exit_node is host-wide; split them or drop it"
    else
      [ "--exit-node=${exitNode}" ];
  tailnetSocks = pkgs.replaceVars ./kamino-tailnet-socks.sh {
    tailscale = "${pkgs.tailscale}/bin/tailscale";
    microsocks = "${pkgs.microsocks}/bin/microsocks";
  };
  sshAuthorizedKeys = import ../ssh-authorized-keys.nix;
  authorizedKeysFile = pkgs.writeText "kamino-authorized-keys" (
    pkgs.lib.concatStringsSep "\n" sshAuthorizedKeys.kamino + "\n"
  );
in
inputs.home-manager.lib.homeManagerConfiguration {
  inherit pkgs;
  extraSpecialArgs = {
    inherit username pkgs;
    isRunner = false;
    inputs = inputs // {
      inherit host;
    };
  };
  modules = [
    ../../home-manager/default.nix
    (
      { config, lib, ... }:
      {
        home.homeDirectory = lib.mkForce "/root";
        home.activation.backupExistingFiles = lib.mkForce {
          before = [ "checkLinkTargets" ];
          after = [ ];
          data = ''
            ${pkgs.bash}/bin/bash "${../../hosts/linux/activate-backup-files.sh}" "$newGenPath/home-files"
          '';
        };
        programs.home-manager.enable = true;
        programs.ssh.settings = {
          beskar = {
            IdentityFile = lib.mkForce [ "/etc/ssh/ssh_host_ed25519_key" ];
            IdentitiesOnly = "yes";
          };
          galactica = {
            HostName = "galactica.tail950b36.ts.net";
            User = "shunkakinoki";
            IdentityFile = lib.mkForce [ "/etc/ssh/ssh_host_ed25519_key" ];
            IdentitiesOnly = "yes";
          };
          kyber = {
            IdentityFile = lib.mkForce [ "/etc/ssh/ssh_host_ed25519_key" ];
            IdentitiesOnly = "yes";
          };
          matic = {
            IdentityFile = lib.mkForce [ "/etc/ssh/ssh_host_ed25519_key" ];
            IdentitiesOnly = "yes";
          };
          # The CI boxes authorize each worker's host key.
          kamino-ci-boxes = {
            header = "Host ${lib.concatMapStringsSep " " (box: "${box} ${box}.tail950b36.ts.net") ciBoxHosts}";
            IdentityFile = [ "/etc/ssh/ssh_host_ed25519_key" ];
          };
        };
        # The installer manages Determinate Nix and garbage collection. Reuse its
        # client during activation instead of mixing Lix with its configuration.
        nix.enable = lib.mkForce false;
        nix.gc.automatic = lib.mkForce false;
        # Each switch evaluates this source, but nothing else in the generation
        # references it. Without a root, the frequent store gc spends its bounded
        # run deleting tens of thousands of files that the next switch unpacks again.
        home.extraDependencies = [ inputs.nixpkgs.outPath ];
        xdg.enable = true;
        # The user manager is the distro systemd. Nix systemctl (260+) fails to
        # reach Ubuntu's older user bus, so keep Home Manager on the host client.
        systemd.user.systemctlPath = "/usr/bin/systemctl";
        systemd.user.startServices = true;
        xdg.configFile."kamino/name".text = "${name}\n";
        # Crabbox's rsync transport uses only its configured key (default
        # ~/.ssh/id_ed25519, absent on some workers) and ignores ssh_config, so
        # OpenSSH CI boxes reject it unless the authorized host key is set here.
        xdg.configFile."crabbox/config.yaml".text = ''
          ssh:
            key: /etc/ssh/ssh_host_ed25519_key
        '';

        home.activation.checkKaminoIdentity = config.lib.dag.entryBefore [ "writeBoundary" ] ''
          ${pkgs.bash}/bin/bash ${./activate.sh} check ${lib.escapeShellArg name} "${config.xdg.configHome}/kamino/name"
        '';
        home.activation.authorizeKaminoSsh = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/authorize-ssh-keys.sh}" ${authorizedKeysFile} "${config.home.homeDirectory}/.ssh" ${pkgs.openssh}/bin/ssh-keygen
        '';
        home.activation.startKaminoUserManager =
          config.lib.dag.entryBetween [ "reloadSystemd" ] [ "writeBoundary" ]
            ''
              export PATH=/usr/bin:$PATH
              $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} user-manager ${lib.escapeShellArg name}
              export XDG_RUNTIME_DIR=/run/user/0
            '';

        modules.tailscale = {
          enable = true;
          installSystemService = true;
          # Enrollment is explicit; an unattended install must not wait for login.
          extraUpArgs = [ ];
        };
        home.activation.installKaminoBrowserLibraries = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} browser-deps /etc/os-release
        '';
        home.activation.setKaminoRootNodiscard = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} root-nodiscard /etc/fstab
        '';
        home.activation.setKaminoTrimSchedule = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} trim-schedule /etc/cron.hourly/fstrim /etc/systemd/system/fstrim.service.d/worker-idle.conf /etc/systemd/system/fstrim.timer.d/worker-weekly.conf ${./trim-idle.sh}
        '';
        home.activation.setKaminoVmCompaction = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} vm-compaction /etc/sysctl.d/60-kamino-compaction.conf /etc/tmpfiles.d/60-kamino-thp.conf /sys/kernel/mm/transparent_hugepage/defrag
        '';
        home.activation.setKaminoNetHardening = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} net-hardening /etc/sysctl.d/60-kamino-net-hardening.conf
        '';
        home.activation.setKaminoJournaldLimits = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} journald-limits /etc/systemd/journald.conf.d/10-kamino-limits.conf
        '';
        home.activation.setKaminoDockerEgress = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} docker-egress /etc/systemd/system/kamino-docker-egress.service ${pkgs.iproute2}/bin/ip
        '';
        home.activation.setKaminoPublicDns = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} public-dns /run/systemd/network /etc/systemd/network
        '';
        home.activation.setKaminoSshdKeyOnly = config.lib.dag.entryAfter [ "writeBoundary" ] ''
          export PATH=/usr/bin:/usr/sbin:/bin:/sbin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} sshd-key-only /etc/ssh/sshd_config.d/10-kamino-key-only.conf
        '';
        home.activation.prepareKaminoServiceDirectories =
          config.lib.dag.entryBetween [ "installTailscaleService" ] [ "writeBoundary" ]
            ''
              $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} prepare
            '';
        home.activation.configureKaminoTailscale =
          config.lib.dag.entryAfter [ "installTailscaleService" "startKaminoUserManager" ]
            ''
              $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} tailscale ${lib.escapeShellArg name} ${pkgs.tailscale}/bin/tailscale ${lib.escapeShellArgs tailscaleUpArgs}
            '';

        # T3 Connect is provisioned per worker after the npm globals install
        # puts `t3` on PATH. Activation links only hosts that already hold a
        # credential; the first authorization is a manual operator step. The
        # `t3` shim runs under `#!/usr/bin/env node` and its native binary
        # links libatomic, neither of which the unattended updater provides.
        # `connect link` also needs the cloudflared relay client on PATH, or it
        # prompts to download one and exits without a TTY.
        home.activation.provisionKaminoT3Connect =
          config.lib.dag.entryAfter [ "installNpmGlobals" "startKaminoUserManager" ]
            ''
              export PATH=${config.home.homeDirectory}/.bun/bin:${pkgs.nodejs}/bin:${pkgs.cloudflared}/bin:$PATH
              export XDG_RUNTIME_DIR=/run/user/0
              $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} t3-connect ${config.home.homeDirectory}/.bun/bin/t3 ${t3ConnectMode} ${pkgs.stdenv.cc.cc.lib}/lib
            '';

        # Home Manager links the unit into default.target.wants but does not
        # start a pre-existing unit whose definition did not change, and a
        # fresh host can come up with herdr-server enabled yet dead, leaving
        # `herdr agent list` with `server_not_running`. Start it explicitly
        # like the T3 phase does so a worker always answers after activation.
        # CI boxes still need the phase for its enabled-timer starts.
        home.activation.startKaminoHerdrServer = config.lib.dag.entryAfter [ "startKaminoUserManager" ] ''
          export XDG_RUNTIME_DIR=/run/user/0
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} start-herdr ${config.systemd.user.systemctlPath} ${herdrMode} ${../../home-manager/services/disk-cleanup/start-enabled-user-timers.sh}
        '';

        # The profile path survives bash upgrades and garbage collection, unlike
        # a store path, so root's passwd entry stays valid.
        home.activation.setKaminoRootLoginShell = config.lib.dag.entryAfter [ "installPackages" ] ''
          export PATH=/usr/bin:$PATH
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate.sh} login-shell ${config.home.profileDirectory}/bin/bash /etc/shells
        '';

        systemd.user.services.herdr-server = lib.mkIf (!isCiBox) {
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
              "HOME=/root"
              "XDG_RUNTIME_DIR=/run/user/0"
              "SHELL=${config.home.profileDirectory}/bin/bash"
              "PATH=/root/.nix-profile/bin:/etc/profiles/per-user/root/bin:/nix/var/nix/profiles/default/bin:/usr/local/bin:/usr/bin:/bin"
            ];
            EnvironmentFile = [ "-${config.home.homeDirectory}/dotfiles/.env" ];
          };
          Install.WantedBy = [ "default.target" ];
        };

        # cliproxy egress for the credential this host's IP is pinned to.
        systemd.user.services.kamino-tailnet-socks = lib.mkIf isEgressHost {
          Unit.Description = "SOCKS5 egress for cliproxy on the tailnet";
          Service = {
            ExecStart = "${pkgs.bash}/bin/bash ${tailnetSocks}";
            # Also covers boot before tailscaled has an address.
            Restart = "always";
            RestartSec = "5s";
            UMask = "0077";
            NoNewPrivileges = true;
            MemoryMax = "128M";
            TasksMax = 64;
          };
          Install.WantedBy = [ "default.target" ];
        };

        # Determinate Nix manages /etc/nix/nix.conf, so Home Manager's nix.gc is
        # disabled above. Prune stale rollout gcroots and collect old store paths
        # daily at idle priority so worker disks stay below admission limits.
        systemd.user.services.kamino-nix-gc = {
          Unit = {
            Description = "Prune stale rollout gcroots and garbage-collect old Nix store paths";
            X-SwitchMethod = "keep-old";
          };
          Service = {
            Type = "oneshot";
            Nice = 19;
            IOSchedulingClass = "idle";
            Environment = [
              "HOME=/root"
              "PATH=${
                pkgs.lib.makeBinPath [
                  pkgs.coreutils
                  pkgs.findutils
                ]
              }:/nix/var/nix/profiles/default/bin:/usr/bin:/bin"
            ];
            ExecStart = "${pkgs.bash}/bin/bash ${./nix-gc.sh}";
          };
        };

        systemd.user.timers.kamino-nix-gc = {
          Unit = {
            Description = "Daily Kamino Nix garbage collection";
            X-SwitchMethod = "keep-old";
          };
          Timer = {
            OnCalendar = "daily";
            RandomizedDelaySec = "1h";
            Persistent = true;
            Unit = "kamino-nix-gc.service";
          };
          Install.WantedBy = [ "timers.target" ];
        };
      }
    )
  ];
}
