{
  config,
  inputs,
  pkgs,
  ...
}:
let
  inherit (pkgs) lib;
  findPackage =
    if inputs.host.isKyber then
      import ../../../named-hosts/kyber/find.nix { inherit pkgs; }
    else
      pkgs.findutils;
  serveRoutes = import ../../modules/tailscale/routes.nix;
  # Kamino workers are publish-only and pair with the T3 server over its
  # tailnet URL. Managed relay tunnels are account-quota limited and are not
  # required when Tailscale Serve is available.
  kaminoT3ServeRoute = {
    name = "t3";
    httpsPort = 443;
    localPort = 3773;
    manager = "t3-service";
  };
  hostServeRoutes =
    serveRoutes.${inputs.host.nodeName}
      or (lib.optional (inputs.host.isKamino or false) kaminoT3ServeRoute);
  t3ServeRoutes = lib.filter (
    route: route.name == "t3" && route.manager == "t3-service"
  ) hostServeRoutes;
  t3ServeRoute = if lib.length t3ServeRoutes == 1 then lib.head t3ServeRoutes else null;
  t3Enabled = pkgs.stdenv.hostPlatform.isLinux && !(inputs.host.t3ConnectDisabled or false);
  # Compile and load native addons with one libc/Node toolchain. Keep the
  # caller's remaining PATH available to provider CLIs in the server. The npm
  # `t3` shim unpacks its native release archive with `tar`.
  toolchain = lib.makeBinPath [
    pkgs.bash
    pkgs.coreutils
    findPackage
    pkgs.gawk
    pkgs.gcc
    pkgs.gnugrep
    pkgs.gnumake
    pkgs.gnused
    pkgs.gnutar
    pkgs.gzip
    pkgs.nodejs
    pkgs.python3
    pkgs.util-linux
    pkgs.which
  ];
  # The T3 binary links libatomic from the Nix GCC runtime and node-pty links
  # libstdc++/libgcc. NixOS has no FHS /usr/lib, so its runtime also exposes the
  # desktop library set. Other distros ship those libraries, and a Nix-built copy
  # links a newer glibc than the system, so system binaries and the agents T3
  # spawns abort with "GLIBC_ABI_GNU2_TLS not found". Match the shell policy in
  # home-manager/programs/{bash,zsh,fish} and expose only the GCC runtime there.
  nixosLibraryPath = lib.makeLibraryPath (
    lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.alsa-lib ]
    ++ [
      pkgs.glib.out
      pkgs.libsecret
      pkgs.nspr
      pkgs.nss
      pkgs.stdenv.cc.cc.lib
      pkgs.zlib
    ]
  );
  systemLibraryPath = lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib ];
  # A systemd `Environment=` value cannot branch on the target, and the host
  # flags are unreliable for generic Linux profiles, so select at runtime. The
  # launcher and the connect oneshot consult this before starting the runtime.
  selectLibraryPath = pkgs.writeShellScript "t3-select-library-path" (
    "export T3_NIXOS_LIBRARY_PATH=${lib.escapeShellArg nixosLibraryPath}\n"
    + "export T3_SYSTEM_LIBRARY_PATH=${lib.escapeShellArg systemLibraryPath}\n"
    + builtins.readFile ./select-library-path.sh
  );
  prepareRuntime = pkgs.writeShellScript "t3-prepare-runtime" (
    "export PATH=${toolchain}:${dirOf config.systemd.user.systemctlPath}:$PATH\n"
    + "export T3_PTY_PROBE=${./pty-probe.cjs}\n"
    + builtins.readFile ./prepare-runtime.sh
  );
  runtimeNpm = pkgs.writeShellScriptBin "npm" (
    "export T3_REAL_NPM=${pkgs.nodejs}/bin/npm\n"
    + "export T3_PREPARE_RUNTIME=${prepareRuntime}\n"
    + builtins.readFile ./runtime-npm.sh
  );
  setLibraryPath = ''export LD_LIBRARY_PATH="$(${selectLibraryPath})"'' + "\n";
  # systemd starts T3 without a login shell, so provider CLIs (OpenCode's
  # `{env:CLIPROXY_API_KEY}`) would otherwise run without the .env secrets.
  launcher = pkgs.writeShellScript "t3-launch-service" (
    "export PATH=${runtimeNpm}/bin:${toolchain}:$PATH\n"
    + setLibraryPath
    + "export T3_PREPARE_RUNTIME=${prepareRuntime}\n"
    + "export HM_PRINT_ENV_FILE=${../../modules/dotenv/print-env-file.sh}\n"
    + ". ${../../modules/dotenv/load-env-file.sh}\n"
    + "_hm_load_env_file\n"
    + builtins.readFile ./launch-service.sh
  );
  runtimeCli = pkgs.writeShellScript "t3-cli" (
    "export PATH=${toolchain}:${dirOf config.systemd.user.systemctlPath}:$PATH\n"
    + setLibraryPath
    + "export T3_SYSTEMD_RUN=${dirOf config.systemd.user.systemctlPath}/systemd-run\n"
    + "export T3_SYSTEMCTL=${config.systemd.user.systemctlPath}\n"
    + "export T3_CHECK_SERVICE=${./check-service.cjs}\n"
    + builtins.readFile ./cli.sh
  );
  # macOS hosts run the desktop app, which needs neither the Linux library path
  # nor systemd delegation.
  darwinCli = pkgs.writeShellScript "t3-cli" (
    "export PATH=${lib.makeBinPath [ pkgs.nodejs ]}:$PATH\n" + builtins.readFile ./cli.sh
  );
  setupBrowser = pkgs.writeShellScript "t3-setup-browser" (
    "export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.bash
      ]
    }:/run/wrappers/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH\n"
    + "export T3_BROWSER_CLI=${runtimeCli}\n"
    + builtins.readFile ./setup-browser.sh
  );
  cliFunction = ''
    export PATH="$HOME/.config/t3/bin:$PATH"
    t3() { "$HOME/.config/t3/bin/t3" "$@"; }
  '';
  ensureService = pkgs.writeShellScript "t3-ensure-service" (
    "export PATH=${toolchain}:${dirOf config.systemd.user.systemctlPath}:$PATH\n"
    + "export T3_SERVICE_CLI=${runtimeCli}\n"
    + "export T3_SYSTEMCTL=${config.systemd.user.systemctlPath}\n"
    + "export T3_CHECK_SERVICE=${./check-service.cjs}\n"
    + builtins.readFile ./ensure-service.sh
  );
  ensureServeScript = pkgs.replaceVars ../../activation/ensure-tailscale-serve.sh {
    awk = "${pkgs.gawk}/bin/awk";
  };
  connectService = pkgs.writeShellScript "t3-connect-service" (
    setLibraryPath + builtins.readFile ./connect.sh
  );
  shellInstallerPath = ''
    if [ "''${T3_BOOT_SERVICE_UNIT:-}" = t3code.service ]; then
      export PATH=${runtimeNpm}/bin:$PATH
    fi
  '';
in
{
  assertions = lib.optional inputs.host.isKyber {
    assertion = lib.length t3ServeRoutes == 1;
    message = "Kyber must declare exactly one T3 service-owned Tailscale Serve route";
  };

  home.activation = lib.mkIf t3Enabled {
    setupT3Browser = config.lib.dag.entryAfter [ "installNpmGlobals" ] ''
      $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${setupBrowser}
    '';
    ensureT3Service = config.lib.dag.entryAfter [ "setupT3Browser" ] ''
      $DRY_RUN_CMD ${ensureService}
    '';
  };

  xdg.configFile."t3/cli.sh" = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    source = runtimeCli;
  };

  xdg.configFile."t3/bin/t3".source =
    if pkgs.stdenv.hostPlatform.isLinux then runtimeCli else darwinCli;
  programs.fish.shellInit = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    lib.mkOrder 2100 "set -gx PATH $HOME/.config/t3/bin $PATH"
  );
  programs.fish.loginShellInit = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    lib.mkOrder 2100 "set -gx PATH $HOME/.config/t3/bin $PATH"
  );

  # The service runtime can advance beyond the globally installed CLI. Always
  # use its bundled CLI so a legacy installer cannot downgrade launcher state.
  # Functions take precedence over Bun's global shims in all login shells.
  programs.fish.functions.t3 = lib.mkIf pkgs.stdenv.hostPlatform.isLinux ''
    command "$HOME/.config/t3/bin/t3" $argv
  '';
  # bashrcExtra runs before Home Manager's noninteractive return, including
  # Bash's SSH startup path, which reads .bashrc instead of BASH_ENV.
  programs.bash.bashrcExtra = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    lib.mkOrder 2100 cliFunction
  );
  programs.zsh.envExtra = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (lib.mkOrder 2100 cliFunction);

  # T3 prefers PATH read from an interactive login shell to its inherited PATH.
  # Run after fnm's shell setup so that hydration retains the scoped installer.
  programs.fish.interactiveShellInit = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    lib.mkOrder 2000 ''
      if test "$T3_BOOT_SERVICE_UNIT" = t3code.service
        set -gx PATH ${runtimeNpm}/bin $PATH
      end
      set -gx PATH $HOME/.config/t3/bin $PATH
    ''
  );
  programs.bash.profileExtra = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    lib.mkOrder 2000 (shellInstallerPath + cliFunction)
  );
  programs.zsh.initContent = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    lib.mkOrder 2000 (shellInstallerPath + cliFunction)
  );

  # T3 owns the main unit. A drop-in survives `t3 service install/update` and
  # prevents the interactive shell's fnm Node from changing the runtime ABI.
  # Agent fleets in sibling units (herdr, roborev) can saturate every core.
  # At the default weight the server's event loop then stalls for seconds,
  # relay and websocket heartbeats lapse, and clients show "reconnecting".
  xdg.configFile."systemd/user/t3code.service.d/native-runtime.conf" = lib.mkIf t3Enabled {
    text = ''
      [Service]
      CPUWeight=1000
      TimeoutStartSec=330
      ExecStart=
      ExecStart=${launcher}
      # Starting beside an unmanaged owner can only fail, and Restart=always
      # would repeat it until the start limit. A condition skips the start and
      # leaves the unit inactive; t3-connect still reports the conflict.
      ExecCondition=${pkgs.nodejs}/bin/node ${./check-service.cjs} --can-start
      # A live launcher with an unmanaged owner is not a healthy service.
      ExecStartPost=${pkgs.nodejs}/bin/node ${./check-service.cjs}
      # A managed launcher otherwise binds 0.0.0.0. The desktop SSH launcher
      # adopts only a loopback origin, so it starts a rival server that takes
      # the T3 home during the next update handoff. Tailscale Serve proxies
      # loopback, so nothing needs the wider bind.
      Environment=T3CODE_HOST=127.0.0.1
      Environment=T3_SERVICE_READY_TIMEOUT_MS=300000
      Environment=SHELL=${config.home.profileDirectory}/bin/bash
      # The server reaches its process launcher through a socket under
      # os.tmpdir(). On kamino hosts that socket vanished from /tmp while the
      # launcher kept running, and every spawn (tar, git, agents) then failed
      # with NotFound until a restart. A private directory keeps it out of
      # reach of shared /tmp cleanup.
      Environment=TMPDIR=%h/.t3/tmp
      ExecStartPre=${pkgs.coreutils}/bin/install -d -m 0700 %h/.t3/tmp
      ${lib.optionalString (config.home.username == "root") ''
        # Chromium refuses to start its sandbox as root, which blocks T3's
        # shared preview browser on root-owned Linux hosts.
        Environment=T3CODE_SERVER_BROWSER_SANDBOX=0
      ''}
      ${lib.optionalString (t3ServeRoute != null) ''
        Environment=T3CODE_TAILSCALE_SERVE=true
        Environment=T3CODE_TAILSCALE_SERVE_PORT=${toString t3ServeRoute.httpsPort}
      ''}
    '';
  };

  # Provider subprocesses inherit T3's cgroup. Bound their reads without
  # freezing the server or throttling other managed user services.
  xdg.configFile."systemd/user/t3code.service.d/read-io.conf" = lib.mkIf inputs.host.isKyber {
    text = ''
      [Service]
      IOAccounting=true
      IOReadBandwidthMax=/ 20M
      IOReadIOPSMax=/ 200
    '';
  };

  # Bound the T3 agent slice against runaway subprocesses (fork storms, swap
  # thrashing, and CPU/IO starvation of system and control services).
  # 95- sorts after runtime 50-Memory*.conf and host-specific 90-memory.conf
  # drop-ins so containment holds across all Linux T3 hosts.
  xdg.configFile."systemd/user/app-t3code-agents.slice.d/95-containment.conf" = lib.mkIf t3Enabled {
    text = ''
      [Slice]
      TasksMax=16384
      MemorySwapMax=0
      CPUWeight=50
      IOWeight=50
    '';
  };

  systemd.user.services.t3-connect = lib.mkIf t3Enabled {
    Unit = {
      Description = "Keep the T3 remote server ready to accept connections";
    };
    Service = {
      Type = "oneshot";
      Environment = [
        "PATH=${toolchain}"
        "T3_PREPARE_RUNTIME=${prepareRuntime}"
        "T3_SETUP_BROWSER=${setupBrowser}"
        "T3_SYSTEMCTL=${config.systemd.user.systemctlPath}"
        "T3_CHECK_SERVICE=${./check-service.cjs}"
        "T3_SERVICE_READY_TIMEOUT_MS=300000"
        "T3_ENSURE_SERVICE=1"
        "T3_SERVICE_CLI=${runtimeCli}"
        "XDG_RUNTIME_DIR=%t"
        "DBUS_SESSION_BUS_ADDRESS=unix:path=%t/bus"
      ]
      ++ lib.optionals (t3ServeRoute != null) [
        "T3_ENSURE_SERVE=${ensureServeScript}"
        "T3_SERVE_HTTPS_PORT=${toString t3ServeRoute.httpsPort}"
        "T3_SERVE_LOCAL_PORT=${toString t3ServeRoute.localPort}"
      ];
      Nice = 19;
      IOSchedulingPriority = 7;
      ExecStart = "${pkgs.bash}/bin/bash ${connectService}";
    };
  };

  systemd.user.timers.t3-connect = lib.mkIf t3Enabled {
    Unit = {
      Description = "Timer to keep the T3 remote server ready to accept connections";
    };
    # OnUnitActiveSec never arms when the timer starts after OnBootSec has
    # passed and the service has not yet run, leaving the timer `elapsed` for
    # good. A wall-clock schedule always re-arms.
    Timer = {
      OnBootSec = "2m";
      OnCalendar = "*:0/30";
      Persistent = true;
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };

  systemd.user.services.t3-tmp-sweep = lib.mkIf t3Enabled {
    Unit = {
      Description = "Remove stale entries from the T3 server's private TMPDIR";
    };
    Service = {
      Type = "oneshot";
      Environment = [ "PATH=${toolchain}:${pkgs.procps}/bin" ];
      Nice = 19;
      IOSchedulingPriority = 7;
      ExecStart = "${pkgs.bash}/bin/bash ${./sweep-tmp.sh}";
    };
  };

  systemd.user.timers.t3-tmp-sweep = lib.mkIf t3Enabled {
    Unit = {
      Description = "Timer to remove stale entries from the T3 server's private TMPDIR";
    };
    Timer = {
      OnBootSec = "15m";
      # A wall-clock schedule, for the same reason as t3-connect above.
      OnCalendar = "hourly";
      Persistent = true;
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
