{
  pkgs,
  lib,
  inputs,
  system,
}:
let
  isDarwin = lib.hasSuffix "darwin" system;
  tailscaleServeRoutes = import ../home-manager/modules/tailscale/routes.nix;
  publicKeys = import ../named-hosts/pubkeys.nix;
  sshAuthorizedKeys = import ../named-hosts/ssh-authorized-keys.nix;
  managedKnownHosts = import ../home-manager/programs/ssh/known-hosts.nix;
  coordinatorPublicKeys = [
    publicKeys.beskar
    publicKeys.galactica
    publicKeys.kyber
    publicKeys.matic
  ];
  kaminoFleetPublicKeys = [
    publicKeys.kamino1
    publicKeys.kamino2
    publicKeys.kamino3
    publicKeys.kamino4
    publicKeys.kamino5
    publicKeys.kamino6
    publicKeys.kamino7
  ];
  fleetPublicKeys = coordinatorPublicKeys ++ kaminoFleetPublicKeys;
  ciWorkerPublicKeys = [
    publicKeys.kamino8
    publicKeys.kamino9
    publicKeys.kamino10
  ];
  allPublicKeys = fleetPublicKeys ++ ciWorkerPublicKeys;
  allPeerKeysOf = host: builtins.filter (key: key != publicKeys.${host}) allPublicKeys;

  hasNoHardIoCaps =
    unit:
    !(lib.any (name: unit ? ${name}) [
      "IOReadBandwidthMax"
      "IOWriteBandwidthMax"
      "IOReadIOPSMax"
      "IOWriteIOPSMax"
    ]);

  # Helper: reconstruct a darwin configuration from hosts/darwin
  mkDarwinConfig =
    args:
    let
      darwin-modules = import ../hosts/darwin ({ inherit inputs; } // args);
    in
    inputs.nix-darwin.lib.darwinSystem {
      system = "aarch64-darwin";
      inherit (darwin-modules) specialArgs modules;
    };

  # Helper: create an eval check derivation
  # Forces evaluation of `expr` via builtins.seq before producing a trivial derivation
  mkEvalCheck =
    name: expr:
    builtins.seq expr (
      pkgs.runCommand "eval-${name}" { } ''
        echo "${name} evaluates successfully"
        touch $out
      ''
    );

  checkGeminiSettingsPlatform =
    let
      stubConfig = {
        lib.dag.entryAfter = _: data: data;
      };
      linuxGemini = import ../config/gemini {
        config = stubConfig;
        inherit pkgs;
      };
      darwinGemini = import ../config/gemini {
        config = stubConfig;
        pkgs = pkgs // {
          stdenv = pkgs.stdenv // {
            hostPlatform = pkgs.stdenv.hostPlatform // {
              isDarwin = true;
            };
          };
        };
      };
    in
    pkgs.runCommand "check-gemini-settings-platform"
      {
        nativeBuildInputs = [ pkgs.jq ];
      }
      ''
        linux_path=$(printf '%s\n' ${lib.escapeShellArg linuxGemini.home.activation.geminiSettings} | awk '{print $NF}' | tr -d '"')
        darwin_path=$(printf '%s\n' ${lib.escapeShellArg darwinGemini.home.activation.geminiSettings} | awk '{print $NF}' | tr -d '"')
        jq -e '(.mcpServers | has("XcodeBuildMCP") | not) and (.mcpServers | has("Context7"))' "$linux_path" >/dev/null
        jq -e '.mcpServers | has("XcodeBuildMCP") and has("Context7")' "$darwin_path" >/dev/null
        touch "$out"
      '';

  # --- Darwin configurations (aarch64-darwin only) ---
  darwinChecks = lib.optionalAttrs isDarwin {
    eval-darwin-default =
      mkEvalCheck "darwin-default"
        (mkDarwinConfig { username = "shunkakinoki"; }).system;

    eval-darwin-runner =
      mkEvalCheck "darwin-runner"
        (mkDarwinConfig {
          isRunner = true;
          username = "runner";
        }).system;

    eval-darwin-galactica =
      let
        galactica = import ../named-hosts/galactica {
          inputs = inputs // {
            host = inputs.host // {
              isGalactica = true;
            };
          };
          username = "shunkakinoki";
        };
        activation = galactica.config.system.activationScripts.tailscaleDns.text;
        hm = galactica.config.home-manager.users.shunkakinoki;
        packageNames = map lib.getName hm.home.packages;
      in
      assert hm.home.activation ? importGpgKey;
      assert hm.programs.git.iniContent.commit.gpgSign;
      assert !galactica.config.home-manager.users.shunkakinoki.nix.enable;
      assert !galactica.config.home-manager.users.shunkakinoki.nix.gc.automatic;
      assert galactica.config.networking.applicationFirewall.enable;
      assert galactica.config.networking.applicationFirewall.enableStealthMode;
      assert galactica.config.homebrew.onActivation.cleanup == "uninstall";
      assert hm.launchd.agents.dotenv-gui-environment.config.RunAtLoad;
      assert !(hm.home.activation ? exportGuiDotenv);
      assert lib.elem "herdr" packageNames;
      assert lib.elem "openclaw/tap/crabbox" (map (brew: brew.name) galactica.config.homebrew.brews);
      assert !(lib.elem "herdr" (map (brew: brew.name) galactica.config.homebrew.brews));
      assert !(lib.elem "crabbox" (map (brew: brew.name) galactica.config.homebrew.brews));
      assert !(lib.elem "crabbox" (map (cask: cask.name) galactica.config.homebrew.casks));
      # Homebrew activation runs with upgrade+autoUpdate, so a brew-managed opencode
      # silently jumps to whatever upstream ships; 1.18.30 crashed on every prompt.
      # opencode ships as the @opencode/cli bun global, pinned in package.json.
      assert !(lib.elem "opencode" (map (brew: brew.name) galactica.config.homebrew.brews));
      assert lib.hasInfix "--accept-dns=true" activation;
      assert lib.hasInfix "--accept-routes=true" activation;
      assert lib.hasInfix "--ssh=false" activation;
      assert hm.home.sessionVariables.CLIPROXY_BASE_URL == "http://127.0.0.1:8318";
      assert hm.launchd.agents.cliproxyapi-failover-proxy.enable;
      assert !(hm.home.activation ? maskPoweroffTargets);
      assert lib.hasInfix "http://127.0.0.1:8318/v1" (
        builtins.readFile hm.home.file.".pi/agent/models.json".source
      );
      assert
        galactica.config.age.identityPaths == [
          "/etc/ssh/ssh_host_ed25519_key"
          "/Users/shunkakinoki/.ssh/id_ed25519"
        ];
      assert
        galactica.config.users.users.shunkakinoki.openssh.authorizedKeys.keys == allPeerKeysOf "galactica";
      assert sshAuthorizedKeys.galactica == allPeerKeysOf "galactica";
      assert lib.hasSuffix "/bin/bash" galactica.config.launchd.user.envVariables.SHELL;
      assert lib.hasSuffix "/bin/bash" hm.launchd.agents.herdr-server.config.EnvironmentVariables.SHELL;
      mkEvalCheck "darwin-galactica" galactica.system;
  };

  # --- NixOS configurations (x86_64-linux only) ---
  nixosChecks = lib.optionalAttrs (system == "x86_64-linux") {
    eval-nixos-default =
      let
        nixosDefault = import ../hosts/nixos {
          inherit inputs;
          username = "shunkakinoki";
        };
      in
      assert nixosDefault.config.fileSystems."/".device == "/dev/disk/by-label/root";
      assert nixosDefault.config.fileSystems."/boot".device == "/dev/disk/by-partlabel/EFI";
      assert lib.elem "nvme" nixosDefault.config.boot.initrd.availableKernelModules;
      assert builtins.length nixosDefault.config.swapDevices == 1;
      assert (builtins.head nixosDefault.config.swapDevices).device == "/dev/disk/by-label/swap";
      assert nixosDefault.config.users.defaultUserShell.pname == "bash-interactive";
      assert nixosDefault.config.users.users.shunkakinoki.shell.pname == "bash-interactive";
      assert nixosDefault.config.users.users.root.shell.pname == "bash-interactive";
      mkEvalCheck "nixos-default" nixosDefault.config.system.build.toplevel;

    eval-nixos-runner =
      let
        nixosRunner = import ../hosts/nixos {
          inherit inputs;
          isRunner = true;
          username = "runner";
        };
      in
      assert nixosRunner.config.fileSystems."/".device == "/dev/sda1";
      assert nixosRunner.config.services.journald.settings.Journal.Storage == "volatile";
      mkEvalCheck "nixos-runner" nixosRunner.config.system.build.toplevel;

    eval-nixos-matic =
      let
        matic = import ../named-hosts/matic {
          inherit inputs;
          username = "shunkakinoki";
        };
        cfg = matic.config;
        hm = cfg.home-manager.users.shunkakinoki;
        herdr = hm.systemd.user.services.herdr-server;
      in
      assert hm.home.activation ? importGpgKey;
      assert hm.programs.git.iniContent.commit.gpgSign;
      assert
        cfg.services.tailscale.extraSetFlags == [
          "--hostname=matic"
          "--accept-dns=true"
          "--accept-routes=false"
          "--operator=shunkakinoki"
          "--ssh=false"
        ];
      assert lib.hasInfix "tailscale set" cfg.system.activationScripts.tailscalePreferences.text;
      assert cfg.systemd.slices.user.sliceConfig.MemoryMax == "80%";
      # A capped task can hold the ext4 journal lock while its requests are held
      # back, which stalls every writer on `/` while the SSD is idle.
      assert lib.all hasNoHardIoCaps (
        map (unit: unit.serviceConfig) (
          lib.attrValues cfg.systemd.services ++ lib.attrValues cfg.systemd.user.services
        )
        ++ map (unit: unit.sliceConfig) (
          lib.attrValues cfg.systemd.slices ++ lib.attrValues cfg.systemd.user.slices
        )
        ++ map (unit: unit.Service or { }) (lib.attrValues hm.systemd.user.services)
        ++ map (unit: unit.Slice or { }) (lib.attrValues hm.systemd.user.slices)
      );
      # An abrupt stop is only explainable if earlier boots stay in the journal.
      assert !cfg.systemd.sockets.systemd-journald-audit.enable;
      assert cfg.services.journald.settings.Journal.Storage == "persistent";
      assert lib.all (
        rule: !lib.hasInfix "execve" rule || lib.hasInfix "-F euid=0" rule
      ) cfg.security.audit.rules;
      assert lib.elem "multi-user.target" cfg.systemd.services.power-recorder.wantedBy;
      assert !cfg.systemd.services.power-recorder-report.restartIfChanged;
      # Captures must land in RAM, where the recorder looks for them.
      assert
        cfg.systemd.services.power-recorder-stalls.serviceConfig.RuntimeDirectory == "power-recorder";
      assert lib.elem "multi-user.target" cfg.systemd.services.power-recorder-stalls.wantedBy;
      # Hibernate and hybrid sleep need disk swap.
      assert cfg.swapDevices == [ ];
      # Unflushed refs come back empty after a power cut and block every fetch.
      assert lib.elem "reference" (lib.splitString "," hm.programs.git.settings.core.fsync);
      assert cfg.services.logind.settings.Login.HandleLidSwitch == "suspend";
      assert cfg.services.logind.settings.Login.HandleLidSwitchExternalPower == "ignore";
      assert cfg.services.logind.settings.Login.HandleLidSwitchDocked == "ignore";
      assert cfg.services.logind.settings.Login.HandleHibernateKey == "ignore";
      assert cfg.services.logind.settings.Login.IdleAction == "ignore";
      assert !cfg.systemd.targets.hibernate.enable;
      assert !cfg.systemd.targets.hybrid-sleep.enable;
      assert !cfg.systemd.targets.suspend-then-hibernate.enable;
      assert cfg.boot.kernel.sysctl."vm.dirty_background_bytes" == 67108864;
      assert cfg.boot.kernel.sysctl."vm.dirty_bytes" == 268435456;
      assert lib.elem "multi-user.target" cfg.systemd.services.nvme-hctm.wantedBy;
      assert cfg.services.upower.criticalPowerAction == "PowerOff";
      assert cfg.services.auto-cpufreq.settings.charger.scaling_max_freq == 3500000;
      assert cfg.nix.gc.automatic;
      assert cfg.nix.gc.options == "--delete-older-than 7d";
      assert cfg.virtualisation.docker.daemon.settings.ip == "127.0.0.1";
      assert
        cfg.virtualisation.docker.daemon.settings.default-network-opts.bridge."com.docker.network.bridge.host_binding_ipv4"
        == "127.0.0.1";
      assert cfg.services.openssh.enable;
      assert !cfg.services.openssh.openFirewall;
      assert cfg.services.openssh.settings.PasswordAuthentication == false;
      assert cfg.services.openssh.settings.KbdInteractiveAuthentication == false;
      assert cfg.services.openssh.settings.PermitEmptyPasswords == false;
      assert cfg.services.openssh.settings.PermitRootLogin == "no";
      assert cfg.services.openssh.settings.MaxAuthTries == 3;
      assert cfg.services.openssh.settings.X11Forwarding == false;
      assert cfg.services.openssh.settings.AllowAgentForwarding == false;
      assert cfg.users.users.shunkakinoki.openssh.authorizedKeys.keys == allPeerKeysOf "matic";
      assert sshAuthorizedKeys.matic == allPeerKeysOf "matic";
      assert hm.home.activation ? importGpgKey;
      assert !(hm.systemd.user.services ? roborev);
      assert hm.home.file.".bun/bin/bun".force;
      assert lib.hasSuffix "-bun-1.5.0/bin/bun" (toString hm.home.file.".bun/bin/bun".source);
      # Executor seats need the server back after an unattended reboot.
      assert cfg.users.users.shunkakinoki.linger;
      assert herdr.Install.WantedBy == [ "default.target" ];
      assert herdr.Unit.X-SwitchMethod == "keep-old";
      assert lib.elem "agenix.service" herdr.Unit.After;
      assert lib.elem "agenix.service" herdr.Unit.Wants;
      assert lib.hasInfix "-start.sh " (builtins.head (lib.toList herdr.Service.ExecStart));
      assert lib.hasSuffix "/bin/herdr" (builtins.head (lib.toList herdr.Service.ExecStart));
      assert lib.hasInfix "exec \"$1\" server" (
        builtins.readFile ../home-manager/services/herdr/start.sh
      );
      assert herdr.Service.Restart == "on-failure";
      assert herdr.Service.LimitNOFILE == 65536;
      assert
        herdr.Service.EnvironmentFile == [
          "-/home/shunkakinoki/dotfiles/.env"
          "-/home/shunkakinoki/.config/agenix/agents-prd.env"
          "-/home/shunkakinoki/.config/agenix/traces.env"
        ];
      assert hm.age.secrets."agents-prd.env".mode == "0400";
      assert hm.age.secrets."traces.env".mode == "0400";
      assert lib.hasSuffix "/traces.env.age" (toString hm.age.secrets."traces.env".file);
      assert hm.systemd.user.services ? screenshot-clipboard;
      assert hm.systemd.user.services ? code-syncer;
      assert hm.systemd.user.services ? neverssl-keepalive;
      assert hm.systemd.user.services ? make-updater;
      assert hm.age.identityPaths == [ "/home/shunkakinoki/.ssh/id_ed25519" ];
      assert lib.elem "HERDR_ENV=1" herdr.Service.Environment;
      assert lib.any (
        e: lib.hasPrefix "SHELL=" e && lib.hasSuffix "/bin/bash" e
      ) herdr.Service.Environment;
      assert cfg.users.defaultUserShell.pname == "bash-interactive";
      assert cfg.users.users.shunkakinoki.shell.pname == "bash-interactive";
      assert cfg.users.users.root.shell.pname == "bash-interactive";
      assert
        tailscaleServeRoutes.matic == [
          {
            name = "t3";
            httpsPort = 443;
            localPort = 3773;
            manager = "activation";
          }
        ];
      assert lib.hasInfix " 443 3773" hm.home.activation.tailscaleServeRoutes.data;
      assert !hm.programs.atuin.settings.auto_sync;
      assert hm.programs.atuin.settings.sync.mode == "upload";
      assert hm.programs.atuin.settings.threads.capture;
      assert hm.systemd.user.timers ? atuin-push;
      assert hm.systemd.user.timers ? atuin-prune-foreign;
      assert !(hm.home.sessionVariables ? CLIPROXY_BASE_URL);
      assert !(hm.systemd.user.sessionVariables ? CLIPROXY_BASE_URL);
      assert lib.hasInfix "https://cliproxy.shunkakinoki.com/v1" (
        builtins.readFile hm.home.file.".pi/agent/models.json".source
      );
      assert lib.hasInfix "https://cliproxy.shunkakinoki.com/v1" (
        builtins.readFile hm.home.file.".config/opencode/opencode.jsonc".source
      );
      mkEvalCheck "nixos-matic" cfg.system.build.toplevel;

    eval-nixos-viper =
      let
        viper = import ../named-hosts/viper {
          inherit inputs;
          username = "shunkakinoki";
        };
      in
      assert viper.config.users.defaultUserShell.pname == "bash-interactive";
      assert viper.config.users.users.shunkakinoki.shell.pname == "bash-interactive";
      assert viper.config.users.users.root.shell.pname == "bash-interactive";
      mkEvalCheck "nixos-viper" viper.config.system.build.toplevel;

    eval-nixos-viper-iso =
      mkEvalCheck "nixos-viper-iso"
        (import ../named-hosts/viper/iso.nix {
          inherit inputs;
          username = "shunkakinoki";
        }).config.system.build.isoImage;
  };

  # --- Home-manager configurations (filtered by matching system) ---
  homeConfigs = {
    "ubuntu-x86_64" = {
      username = "ubuntu";
      system = "x86_64-linux";
    };
    "root-x86_64" = {
      username = "root";
      system = "x86_64-linux";
    };
    "root-aarch64" = {
      username = "root";
      system = "aarch64-linux";
    };
    "runner-x86_64" = {
      isRunner = true;
      username = "runner";
      system = "x86_64-linux";
    };
    "runner-aarch64" = {
      isRunner = true;
      username = "runner";
      system = "aarch64-linux";
    };
  };

  filteredHomeConfigs = lib.filterAttrs (_: args: args.system == system) homeConfigs;

  homeChecks =
    lib.mapAttrs' (
      name: args:
      lib.nameValuePair "eval-home-${name}" (
        mkEvalCheck "home-${name}" (import ../hosts/linux ({ inherit inputs; } // args)).activationPackage
      )
    ) filteredHomeConfigs
    // lib.optionalAttrs (lib.hasSuffix "linux" system) {
      eval-home-linux-rust-linker =
        let
          linux = import ../hosts/linux {
            inherit inputs;
            username = "ubuntu";
            inherit system;
          };
          cfg = linux.config;
          packageNames = map lib.getName cfg.home.packages;
          cargoActivation = cfg.home.activation.installCargoGlobals.data;
          cargoServicePath = builtins.head cfg.systemd.user.services.install-cargo-globals.Service.Environment;
          updaterPath = builtins.head cfg.systemd.user.services.make-updater.Service.Environment;
        in
        assert lib.elem "lld" packageNames;
        assert lib.hasInfix "lld-" cargoActivation;
        assert lib.hasInfix "lld-" cargoServicePath;
        assert lib.hasInfix (builtins.unsafeDiscardStringContext "${pkgs.nix}/bin") cargoServicePath;
        assert lib.hasInfix "lld-" updaterPath;
        assert !(cfg.systemd.user.services ? herdr-server);
        assert cfg.home.activation ? ensureT3Service;
        assert lib.elem "T3_ENSURE_SERVICE=1" cfg.systemd.user.services.t3-connect.Service.Environment;
        assert lib.hasInfix "$HOME/.config/t3/bin/t3" cfg.programs.fish.functions.t3;
        assert !(cfg.xdg.configFile ? "systemd/user/herdr-server.service");
        assert cfg.home.file ? ".config/tokscale/custom-pricing.json";
        assert lib.hasSuffix "/config/tokscale/custom-pricing.json" (
          toString cfg.home.file.".config/tokscale/custom-pricing.json".source
        );
        assert
          !(lib.hasInfix "T3CODE_TAILSCALE_SERVE"
            cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text
          );
        assert !(cfg.home.activation ? tailscaleServeRoutes);
        assert lib.hasInfix "Environment=T3CODE_HOST=127.0.0.1"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "TimeoutStartSec=330"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "Environment=T3_SERVICE_READY_TIMEOUT_MS=300000"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "Environment=TMPDIR=%h/.t3/tmp"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert
          !(lib.hasInfix "T3CODE_SERVER_BROWSER_SANDBOX=0"
            cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text
          );
        assert lib.hasInfix "sweep-tmp.sh" (
          toString cfg.systemd.user.services.t3-tmp-sweep.Service.ExecStart
        );
        assert cfg.systemd.user.timers.t3-tmp-sweep.Install.WantedBy == [ "timers.target" ];
        mkEvalCheck "home-linux-rust-linker" linux.activationPackage;
      check-gemini-settings-platform = checkGeminiSettingsPlatform;
    }
    // lib.optionalAttrs (system == "x86_64-linux") {
      eval-home-kamino =
        let
          kamino = import ../named-hosts/kamino { inherit inputs; };
          cfg = kamino.config;
          sessionVarsSource = builtins.unsafeDiscardStringContext ". \"${cfg.home.sessionVariablesPackage}/etc/profile.d/hm-session-vars.sh\"";
          bashrcBefore = marker: builtins.head (lib.splitString marker cfg.home.file.".bashrc".source.text);
        in
        assert cfg.home.username == "root";
        assert cfg.home.homeDirectory == "/root";
        assert !cfg.nix.enable;
        assert cfg.programs.gpg.settings.default-key == cfg.programs.git.signing.key;
        assert !(cfg.home.activation ? importGpgKey);
        assert !cfg.programs.git.iniContent.commit.gpgSign;
        assert !cfg.nix.gc.automatic;
        assert !(cfg.xdg.configFile ? "nix/nix.conf");
        assert !cfg.programs.fish.generateCompletions;
        assert !cfg.programs.man.generateCaches;
        assert !cfg.programs.atuin.enable;
        assert !(cfg.home.activation ? atuinLogin);
        assert !(cfg.systemd.user.timers ? atuin-push);
        assert !(cfg.systemd.user.timers ? atuin-prune-foreign);
        assert cfg.home.activation ? setKaminoJournaldLimits;
        assert lib.hasInfix "journald-limits /etc/systemd/journald.conf.d/10-kamino-limits.conf"
          cfg.home.activation.setKaminoJournaldLimits.data;
        assert lib.hasInfix "docker-egress /etc/systemd/system/kamino-docker-egress.service"
          cfg.home.activation.setKaminoDockerEgress.data;
        assert cfg.systemd.user.services ? kamino-nix-gc;
        assert cfg.systemd.user.services.kamino-nix-gc.Unit.X-SwitchMethod == "keep-old";
        assert cfg.systemd.user.services.kamino-nix-gc.Service.IOSchedulingClass == "idle";
        assert cfg.systemd.user.timers ? kamino-nix-gc;
        assert cfg.systemd.user.timers.kamino-nix-gc.Timer.OnCalendar == "daily";
        assert lib.hasInfix "/bin/ssh-keygen" cfg.home.activation.authorizeKaminoSsh.data;
        assert lib.hasInfix "authorize-ssh-keys.sh" cfg.home.activation.authorizeKaminoSsh.data;
        assert builtins.all
          (name: lib.hasInfix "${name}.tail950b36.ts.net ${publicKeys.${name}}" managedKnownHosts)
          [
            "kamino1"
            "kamino2"
            "kamino3"
            "kamino4"
            "kamino5"
            "kamino6"
            "kamino7"
            "kamino8"
            "kamino9"
            "kamino10"
          ];
        assert sshAuthorizedKeys.kamino == fleetPublicKeys ++ ciWorkerPublicKeys;
        assert
          cfg.programs.ssh.settings.beskar.data.IdentityFile == [
            "/etc/ssh/ssh_host_ed25519_key"
          ];
        assert cfg.programs.ssh.settings.beskar.data.IdentitiesOnly == "yes";
        assert cfg.programs.ssh.settings.galactica.data.HostName == "galactica.tail950b36.ts.net";
        assert cfg.programs.ssh.settings.galactica.data.User == "shunkakinoki";
        assert
          cfg.programs.ssh.settings.galactica.data.IdentityFile == [
            "/etc/ssh/ssh_host_ed25519_key"
          ];
        assert cfg.programs.ssh.settings.galactica.data.IdentitiesOnly == "yes";
        assert cfg.home.sessionVariables.CLIPROXY_BASE_URL == "http://127.0.0.1:8318";
        assert cfg.systemd.user.sessionVariables.CLIPROXY_BASE_URL == "http://127.0.0.1:8318";
        assert
          cfg.home.sessionVariables.CLIPROXY_ENDPOINTS
          == "https://beskar.tail950b36.ts.net:8317,https://kyber.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino2.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert
          cfg.home.sessionVariables.CLIPROXY_UNTRUSTED_ENDPOINTS
          == "https://beskar.tail950b36.ts.net:8317,https://kyber.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino2.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert cfg.systemd.user.services ? boundless-gate;
        assert lib.elem "BOUNDLESS_GATE_PRIMARY_URL=https://beskar.tail950b36.ts.net:8319/v1"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MIN_CONCURRENT=2"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_INITIAL_CONCURRENT=4"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MAX_CONCURRENT=8"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.hasInfix "http://127.0.0.1:8318/v1" (
          builtins.readFile cfg.home.file.".pi/agent/models.json".source
        );
        assert lib.hasInfix "http://127.0.0.1:8318/v1" (
          builtins.readFile cfg.home.file.".config/opencode/opencode.jsonc".source
        );
        assert lib.hasInfix ''"http://127.0.0.1:8318"'' cfg.home.activation.t3codeSettings.data;
        # An empty systemctl argument means "do not ask whether T3 runs", which only
        # the unit's own start may do.
        assert !(lib.hasInfix "\"\" \\\n" cfg.home.activation.t3codeSettings.data);
        assert
          let
            dropIn = cfg.xdg.configFile."systemd/user/t3code.service.d/managed-settings.conf".text;
          in
          lib.hasInfix "ExecStartPre=-/" dropIn
          && lib.hasInfix "/bin/timeout 30 /" dropIn
          && lib.hasInfix "/bin/env PATH=/" dropIn
          && lib.hasInfix "\"\" \\\n" dropIn
          && lib.hasInfix "\"http://127.0.0.1:8318\"" dropIn;
        assert
          cfg.programs.ssh.settings.kyber.data.IdentityFile == [
            "/etc/ssh/ssh_host_ed25519_key"
          ];
        assert cfg.programs.ssh.settings.kyber.data.IdentitiesOnly == "yes";
        assert
          cfg.programs.ssh.settings.matic.data.IdentityFile == [
            "/etc/ssh/ssh_host_ed25519_key"
          ];
        assert cfg.programs.ssh.settings.matic.data.IdentitiesOnly == "yes";
        assert !(cfg.home.activation ? hardenSshd);
        assert cfg.home.activation ? setKaminoSshdKeyOnly;
        assert cfg.home.activation ? setupFirewall;
        assert cfg.home.activation ? setKaminoNetHardening;
        assert cfg.systemd.user.services ? wan-firewall;
        assert lib.hasInfix "key: /etc/ssh/ssh_host_ed25519_key"
          cfg.xdg.configFile."crabbox/config.yaml".text;
        assert !(cfg.home.activation ? setupK3s);
        assert !(cfg.systemd.user.services ? openclaw-gateway);
        assert !(cfg.systemd.user.services ? roborev);
        assert !(cfg.systemd.user.services ? ci-box-warm);
        assert cfg.modules.tailscale.installSystemService;
        assert cfg.modules.tailscale.extraUpArgs == [ ];
        assert cfg.xdg.configFile."kamino/name".text == "kamino\n";
        assert lib.hasInfix "Environment=T3CODE_TAILSCALE_SERVE=true"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "Environment=T3CODE_TAILSCALE_SERVE_PORT=443"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "Environment=T3CODE_HOST=127.0.0.1"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "Environment=T3CODE_SERVER_BROWSER_SANDBOX=0"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        # Ubuntu ships the desktop libraries; a Nix-built copy would break every
        # agent the service spawns with GLIBC_ABI_GNU2_TLS, so the unit must not
        # pin LD_LIBRARY_PATH and the launcher selects at runtime.
        assert
          !(lib.hasInfix "Environment=LD_LIBRARY_PATH"
            cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text
          );
        assert cfg.programs.ssh.settings.kamino.data.User == "root";
        assert cfg.programs.ssh.settings.kamino.data.HostName == "kamino.tail950b36.ts.net";
        assert cfg.programs.ssh.settings.kamino1.data.HostName == "kamino1.tail950b36.ts.net";
        assert cfg.programs.ssh.settings.kamino2.data.User == "root";
        assert cfg.programs.ssh.settings.kamino10.data.HostName == "kamino10.tail950b36.ts.net";
        assert
          cfg.programs.ssh.settings.kamino6.data.IdentityFile == [
            "/etc/ssh/ssh_host_ed25519_key"
          ];
        assert cfg.programs.ssh.settings.kamino6.data.IdentitiesOnly == "yes";
        assert
          cfg.programs.ssh.settings.kamino-ci-boxes.data.header
          == "Host kamino8 kamino8.tail950b36.ts.net kamino9 kamino9.tail950b36.ts.net kamino10 kamino10.tail950b36.ts.net kamino11 kamino11.tail950b36.ts.net kamino12 kamino12.tail950b36.ts.net kamino13 kamino13.tail950b36.ts.net kamino14 kamino14.tail950b36.ts.net kamino15 kamino15.tail950b36.ts.net";
        assert
          cfg.programs.ssh.settings.kamino-ci-boxes.data.IdentityFile == [
            "/etc/ssh/ssh_host_ed25519_key"
          ];
        assert cfg.systemd.user.services.herdr-server.Install.WantedBy == [ "default.target" ];
        assert cfg.systemd.user.services.herdr-server.Unit.X-SwitchMethod == "keep-old";
        assert !(lib.elem "agenix.service" (cfg.systemd.user.services.herdr-server.Unit.After or [ ]));
        assert !(lib.elem "agenix.service" (cfg.systemd.user.services.herdr-server.Unit.Wants or [ ]));
        assert cfg.systemd.user.services.herdr-server.Service.LimitNOFILE == 65536;
        assert cfg.systemd.user.services.herdr-server.Service.EnvironmentFile == [ "-/root/dotfiles/.env" ];
        assert lib.any (
          e: lib.hasPrefix "SHELL=" e && lib.hasSuffix "/bin/bash" e
        ) cfg.systemd.user.services.herdr-server.Service.Environment;
        assert lib.hasInfix "Environment=SHELL=/root/.nix-profile/bin/bash"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert !(cfg.age.secrets ? "agents-prd.env");
        assert lib.hasInfix sessionVarsSource (bashrcBefore "[[ $- == *i* ]] || return");
        assert lib.hasInfix sessionVarsSource (bashrcBefore "load-env-file.sh");
        assert lib.hasInfix sessionVarsSource (bashrcBefore "export PATH=");
        assert !(cfg.systemd.user.services ? roborev);
        assert lib.hasInfix "export UV_GLOBALS_GPU=0" cfg.home.activation.installUvGlobals.data;
        assert lib.elem "UV_GLOBALS_GPU=0" cfg.systemd.user.services.install-uv-globals.Service.Environment;
        mkEvalCheck "home-kamino" kamino.activationPackage;
      eval-home-pod =
        let
          pod = import ../named-hosts/pod { inherit inputs; };
          cfg = pod.config;
        in
        assert lib.hasInfix "export UV_GLOBALS_GPU=1" cfg.home.activation.installUvGlobals.data;
        assert lib.elem "UV_GLOBALS_GPU=1" cfg.systemd.user.services.install-uv-globals.Service.Environment;
        assert !(cfg.home.sessionVariables ? CLIPROXY_BASE_URL);
        assert lib.hasInfix "https://cliproxy.shunkakinoki.com/v1" (
          builtins.readFile cfg.home.file.".pi/agent/models.json".source
        );
        assert lib.hasInfix "/usr/local/cuda/bin" cfg.programs.bash.bashrcExtra;
        assert lib.hasInfix "LD_LIBRARY_PATH=" cfg.programs.bash.bashrcExtra;
        mkEvalCheck "home-pod" pod.activationPackage;
      eval-home-kamino2-identity =
        let
          kamino = import ../named-hosts/kamino {
            inherit inputs;
            name = "kamino2";
          };
          cfg = kamino.config;
          envFile = "/root/.config/agenix/agents-prd.env";
          workerNames = [
            "kamino1"
            "kamino2"
            "kamino3"
            "kamino4"
            "kamino5"
            "kamino6"
          ];
          workerSecretMatches = builtins.map (
            workerName:
            let
              worker = import ../named-hosts/kamino {
                inherit inputs;
                name = workerName;
              };
            in
            lib.hasSuffix "/named-hosts/agents-prd/keys/${workerName}.age" (
              toString worker.config.age.secrets."agents-prd.env".file
            )
          ) workerNames;
        in
        assert builtins.all (matches: matches) workerSecretMatches;
        assert cfg.age.identityPaths == [ "/etc/ssh/ssh_host_ed25519_key" ];
        assert cfg.age.secrets."agents-prd.env".path == envFile;
        assert cfg.age.secrets."agents-prd.env".mode == "0400";
        assert lib.hasSuffix "/named-hosts/agents-prd/keys/kamino2.age" (
          toString cfg.age.secrets."agents-prd.env".file
        );
        assert
          cfg.systemd.user.services.herdr-server.Service.EnvironmentFile == [
            "-/root/dotfiles/.env"
            "-${envFile}"
            "-/root/.config/agenix/traces.env"
          ];
        assert cfg.age.secrets."traces.env".mode == "0400";
        assert lib.hasSuffix "/traces.env.age" (toString cfg.age.secrets."traces.env".file);
        assert !(cfg.systemd.user.services ? kamino7-test-postgres);
        assert !(cfg.systemd.user.timers ? kamino7-test-postgres-reap);
        assert cfg.systemd.user.services ? boundless-gate;
        assert lib.elem "BOUNDLESS_GATE_PRIMARY_URL=https://beskar.tail950b36.ts.net:8319/v1"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MIN_CONCURRENT=2"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_INITIAL_CONCURRENT=4"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MAX_CONCURRENT=8"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "boundless-gate.service" cfg.systemd.user.services.cliproxyapi.Unit.After;
        assert lib.elem "boundless-gate.service" cfg.systemd.user.services.cliproxyapi.Unit.Wants;
        assert lib.elem "BOUNDLESS_GATE_UPSTREAM_URL=http://127.0.0.1:8319/v1"
          cfg.systemd.user.services.cliproxyapi.Service.Environment;
        assert lib.length tailscaleServeRoutes.kamino2 == 2;
        assert
          map (route: route.name) tailscaleServeRoutes.kamino2 == [
            "t3"
            "cliproxyapi"
          ];
        assert lib.hasInfix " 8317 8317" cfg.home.activation.tailscaleServeRoutes.data;
        assert !(lib.hasInfix " 443 3773" cfg.home.activation.tailscaleServeRoutes.data);
        assert
          cfg.home.sessionVariables.CLIPROXY_ENDPOINTS
          == "http://127.0.0.1:8317,https://beskar.tail950b36.ts.net:8317,https://kyber.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert
          cfg.home.sessionVariables.CLIPROXY_UNTRUSTED_ENDPOINTS
          == "http://127.0.0.1:8317,https://beskar.tail950b36.ts.net:8317,https://kyber.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert
          let
            cliproxyUrl = import ../config/shared/cliproxy-base-url.nix;
            replicaNames = cliproxyUrl.kaminoProxyReplicaNames;
            replicaConfigs = map (
              name:
              (import ../named-hosts/kamino {
                inherit inputs name;
              }).config
            ) replicaNames;
            k1Upstreams = cliproxyUrl.failoverUpstreams {
              isKamino = true;
              nodeName = "kamino1";
            };
            k6Upstreams = cliproxyUrl.failoverUpstreams {
              isKamino = true;
              nodeName = "kamino6";
            };
          in
          builtins.length cliproxyUrl.proxyReplicaNames == 8
          && builtins.all (
            rcfg:
            (rcfg.systemd.user.services ? boundless-gate)
            && lib.elem "BOUNDLESS_GATE_PRIMARY_URL=https://beskar.tail950b36.ts.net:8319/v1" rcfg.systemd.user.services.boundless-gate.Service.Environment
            && lib.elem "BOUNDLESS_MIN_CONCURRENT=2" rcfg.systemd.user.services.boundless-gate.Service.Environment
            && lib.elem "BOUNDLESS_INITIAL_CONCURRENT=4" rcfg.systemd.user.services.boundless-gate.Service.Environment
            && lib.elem "BOUNDLESS_MAX_CONCURRENT=8" rcfg.systemd.user.services.boundless-gate.Service.Environment
            && lib.elem "boundless-gate.service" rcfg.systemd.user.services.cliproxyapi.Unit.After
            && lib.elem "boundless-gate.service" rcfg.systemd.user.services.cliproxyapi.Unit.Wants
            && lib.elem "BOUNDLESS_GATE_UPSTREAM_URL=http://127.0.0.1:8319/v1" rcfg.systemd.user.services.cliproxyapi.Service.Environment
            && lib.hasInfix " 8317 8317" rcfg.home.activation.tailscaleServeRoutes.data
            && lib.hasPrefix "http://127.0.0.1:8317," rcfg.home.sessionVariables.CLIPROXY_ENDPOINTS
          ) replicaConfigs
          && builtins.all (
            name:
            lib.length tailscaleServeRoutes.${name} == 2
            &&
              map (route: route.name) tailscaleServeRoutes.${name} == [
                "t3"
                "cliproxyapi"
              ]
          ) replicaNames
          && lib.all (lib.hasPrefix "https://") k1Upstreams
          && lib.elemAt k1Upstreams 0 == "https://beskar.tail950b36.ts.net:8317"
          && lib.elemAt k1Upstreams 1 == "https://kamino1.tail950b36.ts.net:8317"
          && lib.all (lib.hasPrefix "https://") k6Upstreams
          && lib.elemAt k6Upstreams 0 == "https://beskar.tail950b36.ts.net:8317"
          && lib.elemAt k6Upstreams 1 == "https://kamino6.tail950b36.ts.net:8317"
          && lib.all (lib.hasPrefix "https://") (
            cliproxyUrl.failoverUpstreams {
              isKyber = true;
              nodeName = "kyber";
            }
          );
        mkEvalCheck "home-kamino2-identity" kamino.activationPackage;
      eval-home-kamino7 =
        let
          kamino = import ../named-hosts/kamino {
            inherit inputs;
            name = "kamino7";
          };
          cfg = kamino.config;
          roborev = cfg.systemd.user.services.roborev;
        in
        assert roborev.Unit.ConditionFileIsExecutable == "/root/.local/bin/roborev";
        assert !(roborev.Service ? CPUQuota);
        assert roborev.Service.MemoryHigh == "42G";
        assert roborev.Service.MemoryMax == "45G";
        assert hasNoHardIoCaps roborev.Service;
        assert roborev.Service.TasksMax == 8192;
        assert !(cfg.age.secrets ? "agents-prd.env");
        assert cfg.systemd.user.services ? kamino7-test-postgres;
        assert cfg.systemd.user.services.kamino7-test-postgres.Unit.X-SwitchMethod == "keep-old";
        assert cfg.systemd.user.services.kamino7-test-postgres.Service.Type == "oneshot";
        assert cfg.systemd.user.services.kamino7-test-postgres.Service.RemainAfterExit;
        assert cfg.systemd.user.services.kamino7-test-postgres.Service.NoNewPrivileges;
        assert cfg.systemd.user.services.kamino7-test-postgres.Service.UMask == "0077";
        assert lib.elem "-/etc/kamino7-test-postgres.env"
          cfg.systemd.user.services.kamino7-test-postgres.Service.EnvironmentFile;
        assert cfg.systemd.user.services ? kamino7-test-postgres-reap;
        assert cfg.systemd.user.services.kamino7-test-postgres-reap.Unit.X-SwitchMethod == "keep-old";
        assert cfg.systemd.user.timers ? kamino7-test-postgres-reap;
        assert cfg.systemd.user.timers.kamino7-test-postgres-reap.Timer.OnUnitActiveSec == "30min";
        assert cfg.systemd.user.services ? boundless-gate;
        assert lib.elem "BOUNDLESS_GATE_PRIMARY_URL=https://beskar.tail950b36.ts.net:8319/v1"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert !(cfg.home.activation ? tailscaleServeRoutes);
        assert
          cfg.home.sessionVariables.CLIPROXY_ENDPOINTS
          == "https://beskar.tail950b36.ts.net:8317,https://kyber.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino2.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert
          cfg.home.sessionVariables.CLIPROXY_UNTRUSTED_ENDPOINTS
          == "https://beskar.tail950b36.ts.net:8317,https://kyber.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino2.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        mkEvalCheck "home-kamino7" kamino.activationPackage;
      eval-home-kamino4-t3-publish-only =
        let
          publishOnlyNames = [
            "kamino1"
            "kamino2"
            "kamino3"
            "kamino4"
            "kamino5"
            "kamino6"
          ];
          publishOnlyConfigs = map (
            name:
            (import ../named-hosts/kamino {
              inherit inputs name;
            }).config
          ) publishOnlyNames;
          kamino = import ../named-hosts/kamino {
            inherit inputs;
            name = "kamino4";
          };
          cfg = kamino.config;
        in
        assert builtins.all (
          publishOnlyCfg:
          lib.hasInfix " publish-only " publishOnlyCfg.home.activation.provisionKaminoT3Connect.data
        ) publishOnlyConfigs;
        assert lib.hasInfix "t3-connect" cfg.home.activation.provisionKaminoT3Connect.data;
        assert lib.elem "T3_SERVE_HTTPS_PORT=443" cfg.systemd.user.services.t3-connect.Service.Environment;
        assert cfg.systemd.user.timers.t3-connect.Timer.OnCalendar == "*:0/30";
        mkEvalCheck "home-kamino4-t3-publish-only" kamino.activationPackage;
      eval-home-kamino8 =
        let
          kamino = import ../named-hosts/kamino {
            inherit inputs;
            name = "kamino8";
          };
          cfg = kamino.config;
          warmService = cfg.systemd.user.services.ci-box-warm;
          warmTimer = cfg.systemd.user.timers.ci-box-warm;
          otherWarmConfigs =
            map
              (
                name:
                (import ../named-hosts/kamino {
                  inherit inputs;
                  inherit name;
                }).config
              )
              [
                "kamino9"
                "kamino10"
                "kamino11"
                "kamino12"
                "kamino13"
                "kamino14"
                "kamino15"
              ];
        in
        assert warmService.Unit.Description == "Warm the CI box Turbo cache from origin/main";
        assert warmService.Unit.X-SwitchMethod == "restart";
        assert warmService.Service.Type == "oneshot";
        assert warmService.Service.WorkingDirectory == "/root";
        assert builtins.match ".*/bin/bash .*" (builtins.head warmService.Service.ExecStart) != null;
        assert warmService.Service.Nice == 10;
        assert warmTimer.Unit.X-SwitchMethod == "keep-old";
        assert warmTimer.Timer.OnBootSec == "5min";
        assert warmTimer.Timer.OnUnitInactiveSec == "5min";
        assert warmTimer.Timer.RandomizedDelaySec == "2min";
        assert warmTimer.Install.WantedBy == [ "timers.target" ];
        assert !(cfg.systemd.user.services ? kamino7-test-postgres);
        assert !(cfg.systemd.user.timers ? kamino7-test-postgres-reap);
        assert builtins.all (candidate: candidate.systemd.user.services ? ci-box-warm) otherWarmConfigs;
        assert builtins.all (
          candidate:
          lib.hasInfix "--ssh=false" candidate.home.activation.configureKaminoTailscale.data
          && !(lib.hasInfix "--ssh=true" candidate.home.activation.configureKaminoTailscale.data)
        ) ([ cfg ] ++ otherWarmConfigs);
        assert builtins.all (
          candidate:
          lib.hasInfix "sshd-key-only /etc/ssh/sshd_config.d/10-kamino-key-only.conf" candidate.home.activation.setKaminoSshdKeyOnly.data
        ) ([ cfg ] ++ otherWarmConfigs);
        # CI boxes run no agent services across switches.
        assert builtins.all (
          candidate:
          !(candidate.systemd.user.services ? herdr-server)
          && !(candidate.home.activation ? installHerdrIntegrations)
          && candidate.systemd.user.systemctlPath == "/usr/bin/systemctl"
          && lib.hasInfix " disabled" candidate.home.activation.startKaminoHerdrServer.data
          && lib.hasInfix "start-enabled-user-timers.sh" candidate.home.activation.startKaminoHerdrServer.data
          && lib.hasInfix " disabled " candidate.home.activation.provisionKaminoT3Connect.data
          && !(candidate.systemd.user.timers ? t3-connect)
          && !(candidate.systemd.user.services ? t3-connect)
          && !(candidate.systemd.user.services ? t3-tmp-sweep)
          && !(candidate.systemd.user.timers ? t3-tmp-sweep)
          && !(candidate.systemd.user.services ? t3code)
          && !(candidate.xdg.configFile ? "systemd/user/t3code.service.d/native-runtime.conf")
          && !(candidate.xdg.configFile ? "systemd/user/t3code.service.d/managed-settings.conf")
        ) ([ cfg ] ++ otherWarmConfigs);
        mkEvalCheck "home-kamino8" kamino.activationPackage;
      eval-home-kamino100 =
        let
          kamino = import ../named-hosts/kamino {
            inherit inputs;
            name = "kamino100";
          };
          cfg = kamino.config;
          packageNames = map lib.getName cfg.home.packages;
          activationNames = map (entry: entry.name) (cfg.lib.dag.topoSort cfg.home.activation).result;
          activationPosition =
            name:
            let
              find = index: if builtins.elemAt activationNames index == name then index else find (index + 1);
            in
            find 0;
        in
        assert cfg.home.username == "root";
        assert cfg.home.homeDirectory == "/root";
        assert cfg.xdg.configFile."kamino/name".text == "kamino100\n";
        assert !(cfg.home.activation ? importGpgKey);
        assert cfg.programs.tmux.enable;
        assert lib.elem "herdr" packageNames;
        assert lib.elem "zellij" packageNames;
        assert cfg.xdg.configFile ? "zellij/config.kdl";
        assert cfg.home.file ? ".config/herdr/config.toml";
        assert cfg.systemd.user.startServices;
        assert !(cfg.systemd.user.services ? ci-box-warm);
        assert !(cfg.systemd.user.services ? roborev);
        assert cfg.systemd.user.services.dotfiles-updater.Service.CPUWeight == 20;
        assert cfg.systemd.user.services.tokscale.Service.CPUWeight == 10;
        assert cfg.systemd.user.services.tokscale.Service.IOWeight == 10;
        assert !(cfg.systemd.user.services.tokscale.Service ? IOSchedulingClass);
        assert cfg.systemd.user.services.tokscale.Service.Nice == 19;
        assert cfg.systemd.user.services.tokscale.Service.Slice == "background.slice";
        assert cfg.systemd.user.services.opencode-history-archive.Service.IOWeight == 10;
        assert cfg.systemd.user.services.opencode-history-archive.Service.Slice == "background.slice";
        assert cfg.systemd.user.services.trace-secret-scrub.Service.IOWeight == 10;
        assert cfg.systemd.user.services.trace-secret-scrub.Service.IOSchedulingClass == "idle";
        assert cfg.systemd.user.services.trace-secret-scrub.Service.Nice == 19;
        assert cfg.systemd.user.services.trace-secret-scrub.Service.CPUQuota == "35%";
        assert cfg.systemd.user.timers.dotfiles-updater.Unit.X-SwitchMethod == "keep-old";
        assert cfg.systemd.user.timers.kamino-nix-gc.Unit.X-SwitchMethod == "keep-old";
        assert activationPosition "checkKaminoIdentity" < activationPosition "writeBoundary";
        assert activationPosition "startKaminoUserManager" < activationPosition "reloadSystemd";
        assert
          activationPosition "prepareKaminoServiceDirectories" < activationPosition "installTailscaleService";
        assert activationPosition "installTailscaleService" < activationPosition "configureKaminoTailscale";
        assert lib.elem "HOST=kamino100" cfg.systemd.user.services.dotfiles-updater.Service.Environment;
        assert cfg.programs.ssh.settings.kamino100.data.User == "root";
        assert cfg.programs.ssh.settings.kamino100.data.HostName == "kamino100.tail950b36.ts.net";
        assert lib.hasInfix "tailscale kamino100" cfg.home.activation.configureKaminoTailscale.data;
        assert lib.hasInfix "--hostname=kamino100" cfg.home.activation.configureKaminoTailscale.data;
        assert lib.hasInfix "--accept-dns=true" cfg.home.activation.configureKaminoTailscale.data;
        assert lib.hasInfix "--ssh=true" cfg.home.activation.configureKaminoTailscale.data;
        assert activationPosition "fnmSetup" < activationPosition "installNpmGlobals";
        assert activationPosition "installNpmGlobals" < activationPosition "provisionKaminoT3Connect";
        assert lib.hasInfix "t3-connect" cfg.home.activation.provisionKaminoT3Connect.data;
        # T3 Code runs under the user manager, so its agents need the shell's
        # session environment there; command substitutions cannot be expressed.
        assert cfg.systemd.user.sessionVariables.BASH_ENV == "$HOME/.bash_env";
        assert !(cfg.systemd.user.sessionVariables ? TMUX_TMPDIR);
        assert cfg.home.sessionVariables ? FZF_CTRL_R_COMMAND;
        assert !(cfg.systemd.user.sessionVariables ? FZF_CTRL_R_COMMAND);
        assert lib.hasInfix (builtins.unsafeDiscardStringContext "t3-connect ${
          cfg.xdg.configFile."t3/bin/t3".source
        } ") cfg.home.activation.provisionKaminoT3Connect.data;
        assert lib.hasInfix (builtins.unsafeDiscardStringContext "${pkgs.nodejs}/bin")
          cfg.home.activation.provisionKaminoT3Connect.data;
        assert lib.hasInfix (builtins.unsafeDiscardStringContext "${pkgs.cloudflared}/bin")
          cfg.home.activation.provisionKaminoT3Connect.data;
        assert lib.hasInfix (builtins.unsafeDiscardStringContext "${pkgs.stdenv.cc.cc.lib}/lib")
          cfg.home.activation.provisionKaminoT3Connect.data;
        # A fresh worker can come up with herdr-server enabled yet dead, so
        # activation must start it after the user manager is up.
        assert activationPosition "startKaminoUserManager" < activationPosition "startKaminoHerdrServer";
        assert cfg.systemd.user.systemctlPath == "/usr/bin/systemctl";
        assert cfg.home.activation ? installHerdrIntegrations;
        assert lib.hasInfix "start-herdr" cfg.home.activation.startKaminoHerdrServer.data;
        assert lib.hasInfix " enabled" cfg.home.activation.startKaminoHerdrServer.data;
        assert lib.hasInfix "start-enabled-user-timers.sh" cfg.home.activation.startKaminoHerdrServer.data;
        assert lib.hasInfix "enable --now herdr-server.service" (
          builtins.readFile ../named-hosts/kamino/activate.sh
        );
        assert activationPosition "installPackages" < activationPosition "setKaminoRootLoginShell";
        assert lib.hasInfix "login-shell /root/.nix-profile/bin/bash /etc/shells"
          cfg.home.activation.setKaminoRootLoginShell.data;
        # The orchestration repo requires bun >= 1.4 (`process.execve`), so the
        # fleet-wide bun must not fall back to the locked nixpkgs 1.3.13.
        assert lib.elem "bun" packageNames;
        assert
          (builtins.head (builtins.filter (p: lib.getName p == "bun") cfg.home.packages)).version == "1.5.0";
        # Fleet wakes exec `$HOME/.bun/bin/bun` by absolute path; the link must
        # be managed, pinned, and able to replace hand-made relinks.
        assert cfg.home.file.".bun/bin/bun".force;
        assert lib.hasSuffix "-bun-1.5.0/bin/bun" (toString cfg.home.file.".bun/bin/bun".source);
        assert cfg.home.file.".local/bin/bun".force;
        assert cfg.home.file.".local/bin/bun".source == cfg.home.file.".bun/bin/bun".source;
        # T3's agent PATH has no ~/.cargo/bin, and shared hooks rewrite to `rtk`.
        assert cfg.home.file.".local/bin/rtk".force;
        assert lib.hasInfix "/root/.cargo/bin/rtk" cfg.home.file.".local/bin/rtk".source.buildCommand;
        # T3 Connect provisioning must bootstrap a protocol-3 launcher; a
        # protocol-2 `service install` would downgrade it and break desktop updates.
        assert lib.hasInfix "t3@nightly service install" (
          builtins.readFile ../named-hosts/kamino/activate.sh
        );
        assert
          !(lib.hasInfix "\"$t3_bin\" service install" (builtins.readFile ../named-hosts/kamino/activate.sh));
        mkEvalCheck "home-kamino100" kamino.activationPackage;
      eval-home-andor =
        let
          andor = import ../named-hosts/andor {
            inherit inputs;
            username = "ubuntu";
            system = "x86_64-linux";
          };
        in
        assert
          andor.config.modules.tailscale.extraUpArgs == [
            "--reset"
            "--accept-dns=true"
            "--ssh"
          ];
        mkEvalCheck "home-andor" andor.activationPackage;
      eval-home-beskar =
        let
          beskar = import ../named-hosts/beskar {
            inherit inputs;
            system = "x86_64-linux";
          };
          cfg = beskar.config;
          herdr = cfg.systemd.user.services.herdr-server;
          activationNames = map (entry: entry.name) (cfg.lib.dag.topoSort cfg.home.activation).result;
          activationPosition =
            name:
            let
              find = index: if builtins.elemAt activationNames index == name then index else find (index + 1);
            in
            find 0;
        in
        assert
          cfg.modules.tailscale.extraUpArgs == [
            "--reset"
            "--operator=root"
            "--accept-dns=true"
            "--ssh=true"
          ];
        assert cfg.home.username == "root";
        assert cfg.home.homeDirectory == "/root";
        assert cfg.systemd.user.systemctlPath == "/usr/bin/systemctl";
        assert cfg.age.identityPaths == [ "/root/.ssh/id_ed25519" ];
        assert !(cfg.systemd.user.services ? screenshot-clipboard);
        assert !(cfg.systemd.user.services ? code-syncer);
        assert !(cfg.systemd.user.services ? neverssl-keepalive);
        assert !(cfg.systemd.user.services ? make-updater);
        assert cfg.age.secrets."agents-prd.env".path == "/root/.config/agenix/agents-prd.env";
        assert lib.hasInfix "check-host-identity.sh" cfg.home.activation.verifyHostIdentity.data;
        assert activationPosition "verifyHostIdentity" < activationPosition "backupExistingFiles";
        assert activationPosition "verifyHostIdentity" < activationPosition "checkLinkTargets";
        assert activationPosition "verifyHostIdentity" < activationPosition "writeBoundary";
        assert !(cfg.home.activation ? authorizeFleetRootSsh);
        assert lib.elem "HOST=beskar" cfg.systemd.user.services.dotfiles-updater.Service.Environment;
        assert !(cfg.systemd.user.services.dotfiles-updater.Service ? CPUWeight);
        assert sshAuthorizedKeys.beskar == allPeerKeysOf "beskar";
        assert cfg.systemd.user.services.herdr-server.Service.MemoryMax == "48G";
        assert cfg.systemd.user.services.herdr-server.Service.OOMPolicy == "continue";
        assert cfg.systemd.user.services.herdr-server.Service.LimitNOFILE == 65536;
        assert lib.hasInfix "MemoryHigh=48G"
          cfg.xdg.configFile."systemd/user/app-t3code.slice.d/10-memory.conf".text;
        assert lib.hasInfix "MemoryMax=56G"
          cfg.xdg.configFile."systemd/user/app-t3code.slice.d/10-memory.conf".text;
        assert lib.hasInfix "MemorySwapMax=0"
          cfg.xdg.configFile."systemd/user/app-t3code.slice.d/10-memory.conf".text;
        assert lib.hasInfix "MemoryHigh=48G"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/90-memory.conf".text;
        assert lib.hasInfix "MemoryMax=56G"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/90-memory.conf".text;
        assert lib.hasInfix "MemorySwapMax=0"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/90-memory.conf".text;
        assert lib.hasInfix "\nTasksMax=16384\n"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf".text;
        assert lib.hasInfix "MemorySwapMax=0"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf".text;
        assert lib.hasInfix "CPUWeight=50"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf".text;
        assert lib.hasInfix "IOWeight=50"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf".text;
        assert lib.hasInfix "MemoryHigh=36G"
          cfg.xdg.configFile."systemd/user/app-t3code-agents-.slice.d/10-memory.conf".text;
        assert lib.hasInfix "MemoryMax=48G"
          cfg.xdg.configFile."systemd/user/app-t3code-agents-.slice.d/10-memory.conf".text;
        assert lib.hasInfix "MemorySwapMax=0"
          cfg.xdg.configFile."systemd/user/app-t3code-agents-.slice.d/10-memory.conf".text;
        assert lib.hasInfix "MemoryHigh=70%"
          cfg.xdg.configFile."systemd/user/openclaw.slice.d/10-memory.conf".text;
        assert lib.hasInfix "MemoryMax=76%"
          cfg.xdg.configFile."systemd/user/openclaw.slice.d/10-memory.conf".text;
        assert lib.hasInfix "MemorySwapMax=0"
          cfg.xdg.configFile."systemd/user/openclaw.slice.d/10-memory.conf".text;
        assert !(cfg.home.activation ? importGpgKey);
        assert lib.hasInfix "authorize-ssh-keys.sh" cfg.home.activation.authorizeFleetSsh.data;
        assert lib.hasInfix "/root/.ssh" cfg.home.activation.authorizeFleetSsh.data;
        assert cfg.home.activation ? setupFirewall;
        assert cfg.systemd.user.services ? wan-firewall;
        assert cfg.home.activation ? hardenNetwork;
        assert lib.hasInfix "setup-docker\" --non-interactive" cfg.home.activation.setupDocker.data;
        assert herdr.Unit.X-SwitchMethod == "keep-old";
        assert lib.elem "TMPDIR=/var/tmp" herdr.Service.Environment;
        assert lib.any (
          e: lib.hasPrefix "SHELL=" e && lib.hasSuffix "/bin/bash" e
        ) herdr.Service.Environment;
        assert lib.length herdr.Service.ExecStart == 1;
        assert lib.hasInfix "-start.sh " (lib.head herdr.Service.ExecStart);
        assert lib.hasSuffix "/bin/herdr" (lib.head herdr.Service.ExecStart);
        assert herdr.Install.WantedBy == [ "default.target" ];
        assert !(cfg.systemd.user.services ? roborev);
        assert cfg.systemd.user.services ? cliproxyapi-backup-auth;
        assert cfg.systemd.user.services.cliproxyapi-backup.Service.IOAccounting;
        assert cfg.systemd.user.services.cliproxyapi-backup.Service.IOWeight == 10;
        assert !(cfg.systemd.user.services.cliproxyapi-backup.Service ? IOReadBandwidthMax);
        assert cfg.systemd.user.services ? boundless-gate;
        assert lib.elem "BOUNDLESS_GATE_HOST=127.0.0.1"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_GATE_PORT=8319"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MIN_CONCURRENT=12"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_INITIAL_CONCURRENT=24"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MAX_CONCURRENT=24"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MAX_INTERACTIVE_CONCURRENT=6"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MAX_STARTS_PER_SECOND=12"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_QUEUE_TIMEOUT_MS=10000"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MAX_QUEUE=24"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert
          !(lib.any (lib.hasPrefix "BOUNDLESS_GATE_PRIMARY_URL=") cfg.systemd.user.services.boundless-gate.Service.Environment);
        assert lib.elem "BOUNDLESS_GATE_UPSTREAM_URL=http://127.0.0.1:8319/v1"
          cfg.systemd.user.services.cliproxyapi.Service.Environment;
        assert lib.elem "boundless-gate.service" cfg.systemd.user.services.cliproxyapi.Unit.After;
        assert lib.elem "boundless-gate.service" cfg.systemd.user.services.cliproxyapi.Unit.Wants;
        assert cfg.systemd.user.services ? surplus-gate;
        assert lib.elem "SURPLUS_GATE_HOST=127.0.0.1"
          cfg.systemd.user.services.surplus-gate.Service.Environment;
        assert lib.elem "SURPLUS_GATE_PORT=8320" cfg.systemd.user.services.surplus-gate.Service.Environment;
        assert lib.elem "SURPLUS_GATE_MAX_FALLBACKS=5"
          cfg.systemd.user.services.surplus-gate.Service.Environment;
        assert lib.elem "SURPLUS_GATE_COOLDOWN_MS=30000"
          cfg.systemd.user.services.surplus-gate.Service.Environment;
        assert lib.elem "SURPLUS_GATE_MAX_COOLDOWN_MS=300000"
          cfg.systemd.user.services.surplus-gate.Service.Environment;
        assert lib.elem "SURPLUS_GATE_UPSTREAM_URL=http://127.0.0.1:8320"
          cfg.systemd.user.services.cliproxyapi.Service.Environment;
        assert lib.elem "surplus-gate.service" cfg.systemd.user.services.cliproxyapi.Unit.After;
        assert lib.elem "surplus-gate.service" cfg.systemd.user.services.cliproxyapi.Unit.Wants;
        assert !(cfg.systemd.user.services.cliproxyapi-backup.Service ? IOReadIOPSMax);
        assert !(cfg.systemd.user.services ? cliproxyapi-ingress);
        assert !(cfg.systemd.user.services ? cliproxyapi-failover-proxy);
        assert cfg.home.activation ? maskPoweroffTargets;
        assert cfg.systemd.user.services ? cloudflared-beskar-ingress;
        assert cfg.systemd.user.services ? cloudflared-beskar-ingress-2;
        assert
          cfg.systemd.user.services.cloudflared-beskar-ingress.Unit.ConditionPathExists
          == "%h/.config/cloudflared/beskar-ingress.token";
        assert cfg.systemd.user.services.cloudflared-beskar-ingress.Unit.X-SwitchMethod == "keep-old";
        assert
          cfg.systemd.user.services.cloudflared-beskar-ingress.Unit.After == [
            "network-online.target"
            "cliproxyapi.service"
          ];
        assert lib.length cfg.systemd.user.services.cloudflared-beskar-ingress.Service.ExecStart == 1;
        assert lib.hasSuffix
          "/bin/cloudflared tunnel --no-autoupdate --metrics 127.0.0.1:20241 run --token-file %h/.config/cloudflared/beskar-ingress.token"
          (lib.head cfg.systemd.user.services.cloudflared-beskar-ingress.Service.ExecStart);
        assert cfg.systemd.user.services.cloudflared-beskar-ingress.Service.Restart == "always";
        assert cfg.systemd.user.services.cloudflared-beskar-ingress.Service.RestartSec == 3;
        assert cfg.systemd.user.services.cloudflared-beskar-ingress.Service.UMask == "0077";
        assert cfg.systemd.user.services.cloudflared-beskar-ingress.Service.NoNewPrivileges;
        assert
          cfg.systemd.user.services.cloudflared-beskar-ingress.Install.WantedBy == [ "default.target" ];
        assert
          cfg.systemd.user.services.cloudflared-beskar-ingress-2.Unit.ConditionPathExists
          == "%h/.config/cloudflared/beskar-ingress.token";
        assert cfg.systemd.user.services.cloudflared-beskar-ingress-2.Unit.X-SwitchMethod == "keep-old";
        assert lib.length cfg.systemd.user.services.cloudflared-beskar-ingress-2.Service.ExecStart == 1;
        assert lib.hasSuffix
          "/bin/cloudflared tunnel --no-autoupdate --metrics 127.0.0.1:20242 run --token-file %h/.config/cloudflared/beskar-ingress.token"
          (lib.head cfg.systemd.user.services.cloudflared-beskar-ingress-2.Service.ExecStart);
        assert cfg.systemd.user.services.cloudflared-beskar-ingress-2.Service.Restart == "always";
        assert cfg.systemd.user.services.cloudflared-beskar-ingress-2.Service.RestartSec == 3;
        assert
          cfg.systemd.user.services.cloudflared-beskar-ingress-2.Install.WantedBy == [ "default.target" ];
        assert cfg.systemd.user.services.cliproxyapi.Service.UMask == "0077";
        assert cfg.systemd.user.services ? kamino-tunnel-1;
        assert cfg.systemd.user.services.kamino-tunnel-1.Service.UMask == "0077";
        assert cfg.systemd.user.services.kamino-tunnel-1.Service.NoNewPrivileges;
        assert cfg.systemd.user.services ? cpa-manager-plus;
        assert lib.elem "CPA_UPSTREAM_URL=http://127.0.0.1:8317"
          cfg.systemd.user.services.cpa-manager-plus.Service.Environment;
        assert cfg.systemd.user.services ? hermes-gateway;
        assert cfg.systemd.user.services.hermes-dashboard-proxy.Service.UMask == "0077";
        assert cfg.systemd.user.services.hermes-dashboard-proxy.Service.NoNewPrivileges;
        assert lib.any (
          e: lib.hasPrefix "SHELL=" e && lib.hasSuffix "/bin/bash" e
        ) cfg.systemd.user.services.openclaw-gateway.Service.Environment;
        assert cfg.systemd.user.services.openclaw-gateway.Service.CPUAccounting;
        assert cfg.systemd.user.services.openclaw-gateway.Service.CPUWeight == 500;
        assert cfg.systemd.user.services.openclaw-gateway.Service.IOAccounting;
        assert cfg.systemd.user.services.openclaw-gateway.Service.IOWeight == 500;
        assert cfg.systemd.user.services.openclaw-gateway.Service.MemoryAccounting;
        assert cfg.systemd.user.services.openclaw-gateway.Service.MemoryLow == "1G";
        assert !(cfg.systemd.user.services.openclaw-gateway.Service ? IOReadBandwidthMax);
        assert !(cfg.systemd.user.services.openclaw-gateway.Service ? IOWriteBandwidthMax);
        assert !(cfg.systemd.user.services.openclaw-gateway.Service ? IOReadIOPSMax);
        assert !(cfg.systemd.user.services.openclaw-gateway.Service ? IOWriteIOPSMax);
        assert cfg.systemd.user.services.openclaw-gateway.Service.TimeoutStopSec == "330s";
        assert cfg.systemd.user.services.openclaw-gateway.Service.KillMode == "mixed";
        assert lib.elem "TMPDIR=/dev/shm/openclaw-gateway"
          cfg.systemd.user.services.openclaw-gateway.Service.Environment;
        assert lib.elem "e /dev/shm/openclaw-gateway/openclaw-plugin-build-* - - - 1h"
          cfg.systemd.user.tmpfiles.rules;
        assert lib.hasInfix "OnCalendar=hourly"
          cfg.xdg.configFile."systemd/user/systemd-tmpfiles-clean.timer.d/hourly.conf".text;
        assert cfg.systemd.user.services.openclaw-state-maintenance.Service.TimeoutStartSec == "30m";
        assert cfg.systemd.user.services.openclaw-state-maintenance.Service.IOAccounting;
        assert !(cfg.systemd.user.services.openclaw-state-maintenance.Service ? IOReadBandwidthMax);
        assert !(cfg.systemd.user.services.openclaw-state-maintenance.Service ? IOWriteBandwidthMax);
        assert !(cfg.systemd.user.services.openclaw-state-maintenance.Service ? IOReadIOPSMax);
        assert !(cfg.systemd.user.services.openclaw-state-maintenance.Service ? IOWriteIOPSMax);
        assert !(cfg.systemd.user.services ? openclaw-k3s-proxy);
        assert lib.length tailscaleServeRoutes.beskar == 5;
        assert
          map (route: route.name) tailscaleServeRoutes.beskar == [
            "t3"
            "cliproxyapi"
            "boundless-gate"
            "hermes"
            "openclaw"
          ];
        assert lib.hasInfix " 8317 8317" cfg.home.activation.tailscaleServeRoutes.data;
        assert lib.hasInfix " 8319 8319" cfg.home.activation.tailscaleServeRoutes.data;
        assert lib.hasInfix " 9443 9120" cfg.home.activation.tailscaleServeRoutes.data;
        assert lib.hasInfix " 18789 18789" cfg.home.activation.tailscaleServeRoutes.data;
        assert !(lib.hasInfix " 443 3773" cfg.home.activation.tailscaleServeRoutes.data);
        assert lib.hasInfix "Environment=T3CODE_TAILSCALE_SERVE=true"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "Environment=T3CODE_TAILSCALE_SERVE_PORT=443"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "Environment=T3CODE_SERVER_BROWSER_SANDBOX=0"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert cfg.home.sessionVariables.CLIPROXY_BASE_URL == "http://127.0.0.1:8317";
        assert cfg.systemd.user.sessionVariables.CLIPROXY_BASE_URL == "http://127.0.0.1:8317";
        assert
          cfg.home.sessionVariables.CLIPROXY_ENDPOINTS
          == "http://127.0.0.1:8317,https://kyber.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino2.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert
          cfg.home.sessionVariables.CLIPROXY_UNTRUSTED_ENDPOINTS
          == "http://127.0.0.1:8317,https://kyber.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino2.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert lib.hasInfix "http://127.0.0.1:8317/v1" (
          builtins.readFile cfg.home.file.".pi/agent/models.json".source
        );
        assert lib.hasInfix "http://127.0.0.1:8317/v1" (
          builtins.readFile cfg.home.file.".config/opencode/opencode.jsonc".source
        );
        assert lib.hasInfix ''"http://127.0.0.1:8317"'' cfg.home.activation.t3codeSettings.data;
        # An empty systemctl argument means "do not ask whether T3 runs", which only
        # the unit's own start may do.
        assert !(lib.hasInfix "\"\" \\\n" cfg.home.activation.t3codeSettings.data);
        assert
          let
            dropIn = cfg.xdg.configFile."systemd/user/t3code.service.d/managed-settings.conf".text;
          in
          lib.hasInfix "ExecStartPre=-/" dropIn
          && lib.hasInfix "/bin/timeout 30 /" dropIn
          && lib.hasInfix "/bin/env PATH=/" dropIn
          && lib.hasInfix "\"\" \\\n" dropIn
          && lib.hasInfix "\"http://127.0.0.1:8317\"" dropIn;
        mkEvalCheck "home-beskar" beskar.activationPackage;
      eval-home-kyber =
        let
          kyber = import ../named-hosts/kyber {
            inherit inputs;
            username = "ubuntu";
            system = "x86_64-linux";
          };
          cfg = kyber.config;
          activationNames = map (entry: entry.name) (cfg.lib.dag.topoSort cfg.home.activation).result;
          activationPosition =
            name:
            let
              find = index: if builtins.elemAt activationNames index == name then index else find (index + 1);
            in
            find 0;
        in
        assert
          kyber.config.modules.tailscale.extraUpArgs == [
            "--reset"
            "--operator=ubuntu"
            "--ssh=false"
            "--accept-dns=true"
            "--advertise-exit-node"
          ];
        assert cfg.systemd.user.systemctlPath == "/usr/bin/systemctl";
        assert cfg.programs.git.settings.checkout.workers == 2;
        assert cfg.nix.gc.automatic;
        assert cfg.nix.gc.dates == [ "daily" ];
        assert cfg.nix.gc.options == "--delete-older-than 2d";
        assert lib.hasInfix ''SYSTEMCTL_BIN="/usr/bin/systemctl"''
          cfg.home.activation.installNpmGlobals.data;
        assert lib.elem "T3_SYSTEMCTL=/usr/bin/systemctl"
          cfg.systemd.user.services.t3-connect.Service.Environment;
        assert cfg.home.sessionVariables.CLIPROXY_BASE_URL == "http://127.0.0.1:8318";
        assert cfg.systemd.user.sessionVariables.CLIPROXY_BASE_URL == "http://127.0.0.1:8318";
        assert
          cfg.home.sessionVariables.CLIPROXY_ENDPOINTS
          == "http://127.0.0.1:8317,https://beskar.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino2.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert
          cfg.home.sessionVariables.CLIPROXY_UNTRUSTED_ENDPOINTS
          == "http://127.0.0.1:8317,https://beskar.tail950b36.ts.net:8317,https://kamino1.tail950b36.ts.net:8317,https://kamino2.tail950b36.ts.net:8317,https://kamino3.tail950b36.ts.net:8317,https://kamino4.tail950b36.ts.net:8317,https://kamino5.tail950b36.ts.net:8317,https://kamino6.tail950b36.ts.net:8317";
        assert cfg.systemd.user.services ? boundless-gate;
        assert lib.elem "BOUNDLESS_GATE_PRIMARY_URL=https://beskar.tail950b36.ts.net:8319/v1"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MIN_CONCURRENT=2"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_INITIAL_CONCURRENT=4"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "BOUNDLESS_MAX_CONCURRENT=8"
          cfg.systemd.user.services.boundless-gate.Service.Environment;
        assert lib.elem "boundless-gate.service" cfg.systemd.user.services.cliproxyapi.Unit.After;
        assert lib.elem "boundless-gate.service" cfg.systemd.user.services.cliproxyapi.Unit.Wants;
        assert lib.elem "BOUNDLESS_GATE_UPSTREAM_URL=http://127.0.0.1:8319/v1"
          cfg.systemd.user.services.cliproxyapi.Service.Environment;
        assert !(cfg.systemd.user.services ? cpa-manager-plus);
        assert !(cfg.systemd.user.services ? hermes-gateway);
        assert lib.hasInfix "http://127.0.0.1:8318/v1" (
          builtins.readFile cfg.home.file.".pi/agent/models.json".source
        );
        assert lib.hasInfix "http://127.0.0.1:8318/v1" (
          builtins.readFile cfg.home.file.".config/opencode/opencode.jsonc".source
        );
        assert
          cfg.home.file.".config/k3s/home-ubuntu-.local-share-atuin.mount".source
          == ../config/k3s/home-ubuntu-.local-share-atuin.mount;
        assert
          cfg.home.file.".config/systemd/user/atuin-daemon.service.d/20-storage.conf".source
          == ../config/k3s/atuin-storage.conf;
        assert cfg.home.file.".config/k3s/atuin-storage-guard.sh".executable;
        assert !cfg.programs.atuin.settings.auto_sync;
        assert cfg.programs.atuin.settings.sync.mode == "upload";
        assert !cfg.programs.atuin.settings.threads.capture;
        assert cfg.systemd.user.timers.atuin-push.Timer.OnCalendar == "*:0/3";
        assert cfg.systemd.user.timers ? atuin-prune-foreign;
        assert activationPosition "linkGeneration" < activationPosition "authorizeFleetSsh";
        assert lib.hasInfix "/bin/ssh-keygen" cfg.home.activation.authorizeFleetSsh.data;
        assert lib.hasInfix "authorize-ssh-keys.sh" cfg.home.activation.authorizeFleetSsh.data;
        assert sshAuthorizedKeys.kyber == allPeerKeysOf "kyber";
        assert cfg.systemd.user.services.herdr-server.Service.Slice == "herdr.slice";
        assert cfg.systemd.user.services.herdr-server.Service.LimitNOFILE == 65536;
        assert lib.elem "agenix.service" cfg.systemd.user.services.herdr-server.Unit.After;
        assert lib.elem "agenix.service" cfg.systemd.user.services.herdr-server.Unit.Wants;
        assert cfg.age.secrets."agents-prd.env".path == "/home/ubuntu/.config/agenix/agents-prd.env";
        assert lib.elem "-/home/ubuntu/.config/agenix/agents-prd.env"
          cfg.systemd.user.services.herdr-server.Service.EnvironmentFile;
        assert lib.any (
          e: lib.hasPrefix "SHELL=" e && lib.hasSuffix "/bin/bash" e
        ) cfg.systemd.user.services.herdr-server.Service.Environment;
        assert !(cfg.systemd.user.services ? openclaw-gateway);
        assert !(cfg.systemd.user.services ? openclaw-k3s-proxy);
        assert !(cfg.systemd.user.services ? cliproxyapi-backup);
        assert !(cfg.systemd.user.services ? cliproxyapi-backup-auth);
        assert !(cfg.systemd.user.services ? kamino-tunnel-1);
        assert !(cfg.systemd.user.services ? cliproxyapi-ingress);
        assert cfg.systemd.user.services ? cliproxyapi-failover-proxy;
        assert cfg.systemd.user.services.cliproxyapi-failover-proxy.Service.Restart == "always";
        assert cfg.systemd.user.services.cliproxyapi-failover-proxy.Service.RestartSec == "1s";
        assert
          cfg.systemd.user.services.cliproxyapi-failover-proxy.Install.WantedBy == [ "default.target" ];
        assert cfg.home.activation ? setupK3s;
        assert activationPosition "linkGeneration" < activationPosition "setupK3s";
        assert !(cfg.home.file ? ".config/k3s/k3s.service");
        assert lib.hasInfix "KYBER_K3S_ENABLED=0" (
          builtins.readFile cfg.home.file.".config/k3s/kyber-host-health.service".source
        );
        assert cfg.home.activation ? maskPoweroffTargets;
        assert
          cfg.systemd.user.paths.cliproxyapi-env-reload.Path.PathChanged == [
            "%h/.cli-proxy-api/config.template.yaml"
            "%h/.config/cliproxyapi/boundless-gate-upstream-url"
            "%h/.config/cliproxyapi/surplus-gate-upstream-url"
            "%h/dotfiles/.env"
            "%h/.config/cliproxyapi/proxy-secrets.env"
            "%h/.config/cliproxyapi/removed-models"
          ];
        assert
          toString cfg.systemd.user.services.cliproxyapi-env-reload.Service.ExecStart
          == "/usr/bin/systemctl --user try-reload-or-restart cliproxyapi.service";
        assert !(lib.hasInfix "--slice=orchestration.slice" cfg.programs.fish.shellInit);
        assert lib.length tailscaleServeRoutes.kyber == 3;
        assert
          map (route: route.name) tailscaleServeRoutes.kyber == [
            "t3"
            "crabbox"
            "cliproxyapi"
          ];
        assert lib.hasInfix " 10443 18080" cfg.home.activation.tailscaleServeRoutes.data;
        assert lib.hasInfix " 8317 8317" cfg.home.activation.tailscaleServeRoutes.data;
        assert !(lib.hasInfix " 443 3773" cfg.home.activation.tailscaleServeRoutes.data);
        assert lib.hasInfix "Environment=T3CODE_TAILSCALE_SERVE=true"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "Environment=T3CODE_TAILSCALE_SERVE_PORT=443"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert lib.hasInfix "CPUWeight=1000"
          cfg.xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf".text;
        assert cfg.systemd.user.services.cliproxyapi.Service.UMask == "0077";
        assert cfg.systemd.user.services.cliproxyapi-env-reload.Service.UMask == "0077";
        assert cfg.systemd.user.services.cliproxyapi-env-reload.Service.NoNewPrivileges;
        assert cfg.systemd.user.services.cliproxyapi-proxy-secrets-sync.Service.Nice == 19;
        assert
          cfg.systemd.user.services.cliproxyapi-proxy-secrets-sync.Service.IOSchedulingClass == "best-effort";
        assert cfg.systemd.user.services.cliproxyapi-proxy-secrets-sync.Service.CPUQuota == "25%";
        assert cfg.systemd.user.services.cliproxyapi-proxy-secrets-sync.Service.TimeoutStartSec == "90s";
        assert cfg.systemd.user.services.cliproxyapi-proxy-secrets-sync.Service.UMask == "0077";
        assert cfg.systemd.user.services.cliproxyapi-proxy-secrets-sync.Service.NoNewPrivileges;
        assert cfg.systemd.user.timers.cliproxyapi-proxy-secrets-sync.Timer.OnBootSec == "2m";
        assert cfg.systemd.user.timers.cliproxyapi-proxy-secrets-sync.Timer.OnUnitActiveSec == "15m";
        assert cfg.systemd.user.timers.cliproxyapi-proxy-secrets-sync.Timer.RandomizedDelaySec == "60s";
        assert cfg.systemd.user.timers.cliproxyapi-proxy-secrets-sync.Timer.Persistent;
        assert
          cfg.systemd.user.timers.cliproxyapi-proxy-secrets-sync.Install.WantedBy == [ "timers.target" ];
        assert
          cfg.systemd.user.services.dotfiles-doppler-sync.Unit.ConditionPathExists
          == "%h/.config/doppler/dotfiles-prd.token";
        assert cfg.systemd.user.services.dotfiles-doppler-sync.Service.Nice == 19;
        assert cfg.systemd.user.services.dotfiles-doppler-sync.Service.IOSchedulingClass == "best-effort";
        assert cfg.systemd.user.services.dotfiles-doppler-sync.Service.CPUQuota == "25%";
        assert cfg.systemd.user.services.dotfiles-doppler-sync.Service.TimeoutStartSec == "90s";
        assert cfg.systemd.user.services.dotfiles-doppler-sync.Service.UMask == "0077";
        assert cfg.systemd.user.services.dotfiles-doppler-sync.Service.NoNewPrivileges;
        assert cfg.systemd.user.timers.dotfiles-doppler-sync.Timer.OnBootSec == "2m";
        assert cfg.systemd.user.timers.dotfiles-doppler-sync.Timer.OnUnitActiveSec == "15m";
        assert cfg.systemd.user.timers.dotfiles-doppler-sync.Timer.RandomizedDelaySec == "60s";
        assert cfg.systemd.user.timers.dotfiles-doppler-sync.Timer.Persistent;
        assert cfg.systemd.user.timers.dotfiles-doppler-sync.Install.WantedBy == [ "timers.target" ];
        assert cfg.systemd.user.services.opencode-history-archive.Service.UMask == "0077";
        assert cfg.systemd.user.services.opencode-history-archive.Service.NoNewPrivileges;
        assert cfg.systemd.user.services.opencode-history-archive.Service.IOSchedulingClass == "idle";
        assert !(cfg.systemd.user.services.opencode-history-archive.Service ? IOSchedulingPriority);
        assert cfg.systemd.user.services.opencode-history-archive.Service.CPUQuota == "25%";
        assert cfg.systemd.user.services.branch-archive.Service.IOSchedulingClass == "idle";
        assert !(cfg.systemd.user.services.branch-archive.Service ? IOSchedulingPriority);
        assert cfg.systemd.user.services.branch-archive.Service.CPUQuota == "25%";
        assert lib.hasInfix "\nTasksMax=16384\n"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf".text;
        assert lib.hasInfix "MemorySwapMax=0"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf".text;
        assert lib.hasInfix "CPUWeight=50"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf".text;
        assert lib.hasInfix "IOWeight=50"
          cfg.xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf".text;
        assert cfg.programs.ssh.settings."*".data.ForwardAgent == "no";
        assert cfg.programs.zsh.history.ignoreSpace;
        assert cfg.programs.atuin.settings.secrets_filter;
        assert cfg.xdg.configFile ? "fish/functions/fish_should_add_to_history.fish";
        mkEvalCheck "home-kyber" kyber.activationPackage;
    };
in
darwinChecks // nixosChecks // homeChecks
