{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  inherit (inputs) host;

  # OAuth refresh tokens rotate on every refresh, so a copy refreshed on one
  # host invalidates the copies on every other host. beskar is the sole
  # CLIProxyAPI custody host and mirrors its OAuth auth files under its prefix.
  objectstoreEnabled = pkgs.stdenv.hostPlatform.isLinux && host.isBeskar;
  objectstorePrefix = if host.isBeskar then "beskar/" else "";
  ingressEnabled = pkgs.stdenv.hostPlatform.isLinux && config.services.cliproxyapi-ingress.enable;
  cliproxyUrl = import ../../../config/shared/cliproxy-base-url.nix;
  boundlessAccountCap = cliproxyUrl.boundlessAccountConcurrencyCap;
  boundlessGateCfg = config.services.cliproxyapi.boundlessGate;
  boundlessGateEnabled = pkgs.stdenv.hostPlatform.isLinux && boundlessGateCfg.enable;
  boundlessGatePrimaryUrl = boundlessGateCfg.primaryUrl;
  boundlessGateIsRelay = boundlessGatePrimaryUrl != null && boundlessGatePrimaryUrl != "";
  surplusGateCfg = config.services.cliproxyapi.surplusGate;
  surplusGateEnabled = pkgs.stdenv.hostPlatform.isLinux && surplusGateCfg.enable;
  failoverProxyEnabled = cliproxyUrl.usesLocalFailoverProxy host;
  failoverUpstreamList = lib.concatStringsSep " " (cliproxyUrl.failoverUpstreams host);
  failoverCaddyfile = pkgs.writeText "cliproxyapi-failover.Caddyfile" ''
    {
    	admin off
    	auto_https off
    }

    ${cliproxyUrl.localFailoverUrl} {
    	bind 127.0.0.1
    	reverse_proxy ${failoverUpstreamList} {
    		lb_policy first
    		lb_retries 3
    		lb_try_duration 5s
    		lb_try_interval 250ms
    		fail_duration 15s
    		max_fails 1
    		health_uri /healthz
    		health_interval 5s
    		health_timeout 2s
    		header_up Host {upstream_hostport}
    		flush_interval -1
    		transport http {
    			dial_timeout 3s
    			response_header_timeout 600s
    			read_timeout 0
    			write_timeout 0
    		}
    	}
    }
  '';

  commonScript = pkgs.replaceVars ./scripts/common.sh {
    aws = "${pkgs.awscli2}/bin/aws";
    sqlite3 = "${pkgs.sqlite}/bin/sqlite3";
    tar = "${pkgs.gnutar}/bin/tar";
    pigz = "${pkgs.pigz}/bin/pigz";
    objectstore_enabled = lib.boolToString objectstoreEnabled;
    objectstore_prefix = objectstorePrefix;
  };

  hydrateScript = pkgs.replaceVars ./scripts/hydrate.sh {
    common = commonScript;
  };

  backupScript = pkgs.replaceVars ./scripts/backup.sh {
    common = commonScript;
  };

  backupCheckScript = pkgs.replaceVars ./scripts/backup-check.sh {
    common = commonScript;
  };

  ingressScript = pkgs.replaceVars ./scripts/ingress.sh {
    awk = "${pkgs.gawk}/bin/awk";
    caddy = "${pkgs.caddy}/bin/caddy";
    ip = "${pkgs.iproute2}/bin/ip";
  };

  startScript = pkgs.replaceVars ./scripts/start.sh {
    sed = "${pkgs.gnused}/bin/sed";
    awk = "${pkgs.gawk}/bin/awk";
    aws = "${pkgs.awscli2}/bin/aws";
    jq = "${pkgs.jq}/bin/jq";
    flock = "${pkgs.flock}/bin/flock";
    common = commonScript;
  };

  # Claude ids to serve before models.json makes them a client default, so a new
  # model can be tested through the proxy first.
  previewClaudeModels = [ ];

  # start.sh adds these to the proxy's model catalog when the official one lacks
  # them, so a models.json bump needs no proxy upgrade.
  claudeModels = pkgs.writeText "cliproxyapi-claude-models.json" (
    builtins.toJSON (
      lib.unique (
        lib.filter (lib.hasPrefix "claude-") (lib.attrValues (lib.importJSON ../../../models.json))
        ++ previewClaudeModels
      )
    )
  );

  # Smart wrapper that handles both NixOS and non-NixOS Linux
  # On NixOS: docker group is properly inherited, or use /run/wrappers/bin/sg
  # On non-NixOS: systemd user session may lack docker group, use /usr/bin/sg
  dockerStartScript = pkgs.writeShellScript "cliproxyapi-docker-start" (
    builtins.readFile (
      pkgs.replaceVars ./scripts/docker-start.sh {
        inherit (pkgs) bash;
        start_script = startScript;
        inherit (pkgs) docker;
      }
    )
  );

  wrapperScript = pkgs.replaceVars ./scripts/wrapper.sh {
    common = commonScript;
  };

  cliWrapper = pkgs.writeShellScriptBin "cliproxyapi" (builtins.readFile wrapperScript);

  kaminoMapping = ../../../kamino-tunnels.json;

  # kamino-tunnel.sh listens for kamino<N> on 1080+N and ignores entries whose
  # port disagrees, so reject those at evaluation time instead.
  kaminoIndices = lib.unique (
    map (
      entry:
      let
        match = builtins.match "kamino([1-9][0-9]*)" entry.host;
        index = lib.toInt (builtins.head match);
      in
      if match == null then
        throw "kamino-tunnels.json: host must be kamino<N>, got ${entry.host}"
      else if entry.port != 1080 + index then
        throw "kamino-tunnels.json: ${entry.host} must use port ${toString (1080 + index)}"
      else
        index
    ) (lib.importJSON kaminoMapping)
  );

  # Custody hosts read quota for their own auth files locally; other hosts read
  # beskar's over the tailnet with the CLIProxyAPI management password. The public hostname
  # routes /v0/management to CPA Manager Plus, which takes a different key.
  quotaScript = pkgs.replaceVars ./scripts/quota.sh {
    jq = "${pkgs.jq}/bin/jq";
    curl = "${pkgs.curl}/bin/curl";
    mapping = "${kaminoMapping}";
    management_url =
      if objectstoreEnabled then
        "http://127.0.0.1:8317/v0/management"
      else
        "https://beskar.tail950b36.ts.net:8317/v0/management";
  };

  quotaCli = pkgs.writeShellScriptBin "cliproxy-quota" (builtins.readFile quotaScript);

  # Only hosts that hold OAuth auth files and run the kamino tunnels can move a
  # credential's egress, so the rotation never runs anywhere else.
  egressScript = pkgs.replaceVars ./scripts/egress.sh {
    jq = "${pkgs.jq}/bin/jq";
    curl = "${pkgs.curl}/bin/curl";
    flock = "${pkgs.flock}/bin/flock";
    ssh = "${pkgs.openssh}/bin/ssh";
    mapping = "${kaminoMapping}";
    management_url =
      if objectstoreEnabled then
        "http://127.0.0.1:8317/v0/management"
      else
        "https://beskar.tail950b36.ts.net:8317/v0/management";
  };

  egressCli = pkgs.writeShellScriptBin "cliproxy-egress" (builtins.readFile egressScript);

  syncSurplusModelsScript = pkgs.replaceVars ./scripts/sync-surplus-models.sh {
    jq = "${pkgs.jq}/bin/jq";
    curl = "${pkgs.curl}/bin/curl";
    grep = "${pkgs.gnugrep}/bin/grep";
    awk = "${pkgs.gawk}/bin/awk";
    sed = "${pkgs.gnused}/bin/sed";
    mktemp = "${pkgs.coreutils}/bin/mktemp";
    mkdir = "${pkgs.coreutils}/bin/mkdir";
    dirname = "${pkgs.coreutils}/bin/dirname";
    cat = "${pkgs.coreutils}/bin/cat";
    mv = "${pkgs.coreutils}/bin/mv";
    rm = "${pkgs.coreutils}/bin/rm";
    sleep = "${pkgs.coreutils}/bin/sleep";
    management_url = "http://127.0.0.1:8317/v0/management";
  };

  syncSurplusModelsCli = pkgs.writeShellScriptBin "cliproxy-sync-surplus-models" (
    builtins.readFile syncSurplusModelsScript
  );

  syncProxySecretsScript = pkgs.replaceVars ./scripts/sync-proxy-secrets.sh {
    doppler = "${pkgs.doppler}/bin/doppler";
    grep = "${pkgs.gnugrep}/bin/grep";
    cmp = "${pkgs.diffutils}/bin/cmp";
    chmod = "${pkgs.coreutils}/bin/chmod";
    mkdir = "${pkgs.coreutils}/bin/mkdir";
    mv = "${pkgs.coreutils}/bin/mv";
    mktemp = "${pkgs.coreutils}/bin/mktemp";
    rm = "${pkgs.coreutils}/bin/rm";
    sed = "${pkgs.gnused}/bin/sed";
    tr = "${pkgs.coreutils}/bin/tr";
    head = "${pkgs.coreutils}/bin/head";
    flock =
      if pkgs.stdenv.hostPlatform.isLinux then
        "${pkgs.util-linux}/bin/flock"
      else
        "${pkgs.flock}/bin/flock";
  };

  kaminoTunnelScript = pkgs.replaceVars ./scripts/kamino-tunnel.sh {
    jq = "${pkgs.jq}/bin/jq";
    flock = "${pkgs.flock}/bin/flock";
    ssh = "${pkgs.openssh}/bin/ssh";
  };

  kaminoTunnel =
    index:
    lib.mkIf objectstoreEnabled {
      Unit = {
        Description = "Kamino SOCKS tunnel ${toString index}";
        After = [ "network-online.target" ];
        X-SwitchMethod = "restart";
        X-Restart-Triggers = [ "${kaminoMapping}" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${pkgs.bash}/bin/bash ${kaminoTunnelScript} ${toString index}";
        Restart = "on-failure";
        RestartSec = "5s";
        UMask = "0077";
        NoNewPrivileges = true;
        LimitCORE = 0;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        MemoryDenyWriteExecute = true;
        RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
        MemoryMax = "128M";
        TasksMax = 32;
      };
      Install.WantedBy = [ "default.target" ];
    };
in
{
  options.services.cliproxyapi-ingress.enable = lib.mkEnableOption "legacy Caddy public HTTPS ingress for CLIProxyAPI";

  options.services.cliproxyapi.boundlessGate = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux;
      description = "Run the local boundless-gate concurrency proxy daemon on this host.";
    };
    primaryUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default =
        if cliproxyUrl.isBoundlessGateHost host then null else cliproxyUrl.boundlessGateCentralUrl;
      description = "Optional central boundless-gate URL to relay to before falling back to local AIMD gating.";
    };
    upstreamUrl = lib.mkOption {
      type = lib.types.str;
      default =
        if config.services.cliproxyapi.boundlessGate.enable then
          cliproxyUrl.boundlessGateLocalUrl
        else
          cliproxyUrl.boundlessGateCentralUrl;
      description = "Boundless gate upstream base URL passed to CLIProxyAPI via BOUNDLESS_GATE_UPSTREAM_URL.";
    };
  };

  options.services.cliproxyapi.surplusGate = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux;
      description = "Run the local surplus-gate 503 capacity failover proxy daemon on this host.";
    };
    upstreamUrl = lib.mkOption {
      type = lib.types.str;
      default =
        if config.services.cliproxyapi.surplusGate.enable then cliproxyUrl.surplusGateLocalUrl else "";
      description = "Surplus gate upstream base URL passed to CLIProxyAPI via SURPLUS_GATE_UPSTREAM_URL.";
    };
  };

  # One SOCKS tunnel per kamino node named in kamino-tunnels.json. Nix rejects
  # a literal systemd.user.services next to the generated set, hence the import.
  imports = [
    {
      systemd.user.services = lib.listToAttrs (
        map (index: lib.nameValuePair "kamino-tunnel-${toString index}" (kaminoTunnel index)) kaminoIndices
      );
    }
  ];

  config = {
    # Hydrate auth cache after home-manager switch
    home.activation.hydrateCliproxyAuths = lib.mkIf objectstoreEnabled (
      config.lib.dag.entryAfter [ "writeBoundary" ] ''
        ${pkgs.bash}/bin/bash ${hydrateScript} || true
      ''
    );

    home.packages = [
      quotaCli
      syncSurplusModelsCli
    ]
    ++ lib.optional objectstoreEnabled egressCli
    ++ lib.optional pkgs.stdenv.hostPlatform.isDarwin cliWrapper;

    # Main service
    launchd.agents.cliproxyapi = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      enable = true;
      config = {
        ProgramArguments = [
          "${pkgs.bash}/bin/bash"
          "${startScript}"
        ];
        EnvironmentVariables = {
          PATH = "${
            lib.makeBinPath [
              pkgs.gnused
              pkgs.coreutils
              pkgs.awscli2
            ]
          }:/opt/homebrew/bin:/usr/local/bin:/usr/bin";
        };
        KeepAlive = true;
        RunAtLoad = true;
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/cliproxyapi.log";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/cliproxyapi.error.log";
      };
    };

    launchd.agents.cliproxyapi-failover-proxy =
      lib.mkIf (pkgs.stdenv.hostPlatform.isDarwin && failoverProxyEnabled)
        {
          enable = true;
          config = {
            ProgramArguments = [
              "${pkgs.caddy}/bin/caddy"
              "run"
              "--config"
              "${failoverCaddyfile}"
              "--adapter"
              "caddyfile"
            ];
            KeepAlive = true;
            RunAtLoad = true;
            StandardOutPath = "${config.home.homeDirectory}/Library/Logs/cliproxyapi-failover-proxy.log";
            StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/cliproxyapi-failover-proxy.error.log";
          };
        };

    # Adaptive concurrency gate for Boundless upstream requests.
    # On the central gate host, enforces the shared 24-slot fleet concurrency
    # pool directly against the upstream API. On worker hosts, runs in
    # relay-with-fallback mode: forwards to the central gate while healthy and
    # automatically fails over to a conservative local AIMD pool (min=2,
    # init=4, max=8) if the central gate is unreachable or returns 502/503/504,
    # eliminating any single-host proxy failure point. Always binds loopback.
    systemd.user.services.boundless-gate = lib.mkIf boundlessGateEnabled {
      Unit = {
        Description = "Boundless adaptive concurrency gate proxy";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${pkgs.nodejs}/bin/node ${./scripts/boundless-gate.mjs}";
        Environment = [
          "BOUNDLESS_GATE_HOST=127.0.0.1"
          "BOUNDLESS_GATE_PORT=8319"
        ]
        ++ lib.optionals boundlessGateIsRelay [
          "BOUNDLESS_GATE_PRIMARY_URL=${boundlessGatePrimaryUrl}"
          "BOUNDLESS_GATE_PRIMARY_CONNECT_TIMEOUT_MS=3000"
          "BOUNDLESS_GATE_PRIMARY_BREAKER_MS=15000"
          "BOUNDLESS_MIN_CONCURRENT=2"
          "BOUNDLESS_INITIAL_CONCURRENT=4"
          "BOUNDLESS_MAX_CONCURRENT=8"
          "BOUNDLESS_MAX_INTERACTIVE_CONCURRENT=2"
          "BOUNDLESS_MAX_STARTS_PER_SECOND=4"
        ]
        ++ lib.optionals (!boundlessGateIsRelay) [
          "BOUNDLESS_MIN_CONCURRENT=12"
          "BOUNDLESS_INITIAL_CONCURRENT=${toString boundlessAccountCap}"
          "BOUNDLESS_MAX_CONCURRENT=${toString boundlessAccountCap}"
          "BOUNDLESS_MAX_INTERACTIVE_CONCURRENT=6"
          "BOUNDLESS_MAX_STARTS_PER_SECOND=12"
        ]
        ++ [
          "BOUNDLESS_QUEUE_TIMEOUT_MS=10000"
          "BOUNDLESS_MAX_QUEUE=24"
          "BOUNDLESS_AIMD_MAX_INCREASE_AFTER=40"
          "BOUNDLESS_AIMD_DECREASE_FACTOR=0.96"
        ];
        Restart = "always";
        RestartSec = 2;
        LimitNOFILE = 65536;
        UMask = "0077";
        NoNewPrivileges = true;
        LimitCORE = 0;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6";
      };
      Install.WantedBy = [ "default.target" ];
    };

    # Local in-proxy Surplus 503 capacity failover daemon. Intercepts pre-stream
    # 503 capacity/supply refusals and fails over to another healthy model within
    # the same strict trust tier (trusted vs untrusted) using the host's live
    # CLIProxyAPI config pool. Always binds loopback.
    systemd.user.services.surplus-gate = lib.mkIf surplusGateEnabled {
      Unit = {
        Description = "Surplus 503 capacity failover proxy";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${pkgs.nodejs}/bin/node ${./scripts/surplus-gate.mjs}";
        Environment = [
          "SURPLUS_GATE_HOST=127.0.0.1"
          "SURPLUS_GATE_PORT=8320"
          "SURPLUS_GATE_MAX_FALLBACKS=5"
          "SURPLUS_GATE_COOLDOWN_MS=30000"
          "SURPLUS_GATE_MAX_COOLDOWN_MS=300000"
        ];
        Restart = "always";
        RestartSec = 2;
        LimitNOFILE = 65536;
        UMask = "0077";
        NoNewPrivileges = true;
        LimitCORE = 0;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6";
      };
      Install.WantedBy = [ "default.target" ];
    };

    # Linux systemd
    systemd.user.services.cliproxyapi = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit = {
        Description = "CLI Proxy API server";
        After = [
          "network.target"
          "docker.service"
        ]
        ++ lib.optional boundlessGateEnabled "boundless-gate.service"
        ++ lib.optional surplusGateEnabled "surplus-gate.service";
        Wants = [
          "docker.service"
        ]
        ++ lib.optional boundlessGateEnabled "boundless-gate.service"
        ++ lib.optional surplusGateEnabled "surplus-gate.service";
        # Config and auth changes hot-reload in the running server. Changes to
        # the start script or image apply on the next explicit restart.
        X-SwitchMethod = "reload";
        X-Reload-Triggers = [
          "${config.home.file.".cli-proxy-api/config.template.yaml".source}"
          "${claudeModels}"
          "${config.home.file.".config/cliproxyapi/boundless-gate-upstream-url".source}"
          "${config.home.file.".config/cliproxyapi/surplus-gate-upstream-url".source}"
        ]
        ++ lib.optional objectstoreEnabled "${kaminoMapping}";
      };
      Service = {
        Type = "simple";
        # All hosts default to loopback (127.0.0.1) in start.sh; beskar serves
        # tailnet clients via Tailscale Serve and public clients via cloudflared.
        Environment = [
          "PATH=${
            lib.makeBinPath [
              pkgs.gnused
              pkgs.bash
              pkgs.coreutils
              pkgs.awscli2
              pkgs.docker
              pkgs.curl
              pkgs.gnugrep
              pkgs.shadow
            ]
          }:/usr/bin:/usr/sbin"
          "BOUNDLESS_GATE_UPSTREAM_URL=${boundlessGateCfg.upstreamUrl}"
          "SURPLUS_GATE_UPSTREAM_URL=${surplusGateCfg.upstreamUrl}"
        ];
        ExecStart = "${dockerStartScript}";
        ExecReload = "${pkgs.bash}/bin/bash ${startScript} render";
        # Give the start wrapper's TERM trap time to flush usage + docker stop
        # the container cleanly before systemd escalates to SIGKILL.
        TimeoutStopSec = 45;
        Restart = "always";
        RestartSec = 3;
        UMask = "0077";
        LimitCORE = 0;
      };
      Install.WantedBy = [ "default.target" ];
    };

    # Local loopback failover proxy for non-beskar tailnet hosts: prefers beskar
    # over Tailscale (no Cloudflare 100s 524 cap) and fails over to the public
    # endpoint in under 5s if beskar is unreachable.
    systemd.user.services.cliproxyapi-failover-proxy =
      lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && failoverProxyEnabled)
        {
          Unit = {
            Description = "Local CLIProxyAPI failover proxy (tailnet primary, public fallback)";
            After = [ "network-online.target" ];
            Wants = [ "network-online.target" ];
            X-SwitchMethod = "restart";
            X-Restart-Triggers = [ "${failoverCaddyfile}" ];
          };
          Service = {
            Type = "simple";
            ExecStart = "${pkgs.caddy}/bin/caddy run --config ${failoverCaddyfile} --adapter caddyfile";
            Restart = "always";
            RestartSec = "1s";
            UMask = "0077";
            NoNewPrivileges = true;
            LimitCORE = 0;
            LockPersonality = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            MemoryDenyWriteExecute = true;
            RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
            MemoryMax = "256M";
            TasksMax = 128;
          };
          Install.WantedBy = [ "default.target" ];
        };

    # Public HTTPS ingress for cliproxy.shunkakinoki.com (opt-in legacy Caddy).
    systemd.user.services.cliproxyapi-ingress = lib.mkIf ingressEnabled {
      Unit = {
        Description = "CLI Proxy API public HTTPS ingress (Caddy)";
        After = [
          "network-online.target"
          "cliproxyapi.service"
        ];
        Wants = [
          "network-online.target"
          "cliproxyapi.service"
        ];
        X-SwitchMethod = "restart";
        X-Restart-Triggers = [ "${ingressScript}" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${pkgs.bash}/bin/bash ${ingressScript}";
        Restart = "always";
        RestartSec = 5;
        UMask = "0077";
        NoNewPrivileges = true;
        LimitCORE = 0;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        MemoryDenyWriteExecute = true;
        RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
        MemoryMax = "512M";
        TasksMax = 256;
      };
      Install.WantedBy = [ "default.target" ];
    };

    # The rendered config is derived from config.template.yaml, ~/dotfiles/.env,
    # the synced proxy-secrets overlay, and the host-local removed-models list,
    # so re-render and hot-reload whenever any of them changes. Watching
    # config.template.yaml directly guarantees that a template update still
    # re-renders config.yaml even if activation or sd-switch skips
    # X-Reload-Triggers.
    home.file.".config/cliproxyapi/boundless-gate-upstream-url" =
      lib.mkIf pkgs.stdenv.hostPlatform.isLinux
        {
          text = "${boundlessGateCfg.upstreamUrl}\n";
        };

    home.file.".config/cliproxyapi/surplus-gate-upstream-url" =
      lib.mkIf pkgs.stdenv.hostPlatform.isLinux
        {
          text = "${surplusGateCfg.upstreamUrl}\n";
        };

    systemd.user.paths.cliproxyapi-env-reload = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit.Description = "Watch CLIProxyAPI render inputs (config.template.yaml, .env, proxy-secrets.env, removed-models)";
      Path = {
        PathChanged = [
          "%h/.cli-proxy-api/config.template.yaml"
          "%h/.config/cliproxyapi/boundless-gate-upstream-url"
          "%h/.config/cliproxyapi/surplus-gate-upstream-url"
          "%h/dotfiles/.env"
          "%h/.config/cliproxyapi/proxy-secrets.env"
          "%h/.config/cliproxyapi/removed-models"
        ];
        Unit = "cliproxyapi-env-reload.service";
      };
      Install.WantedBy = [ "paths.target" ];
    };

    # try-reload-or-restart only acts on a running unit, and cliproxyapi defines
    # ExecReload, so this re-renders config.yaml and the server hot-reloads it
    # without dropping in-flight requests. It needs the host's own systemctl,
    # which falls back to the session bus when the manager's private socket
    # refuses connections. The Nix build exits instead, and new keys never load.
    systemd.user.services.cliproxyapi-env-reload = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit = {
        Description = "Re-render and hot-reload CLIProxyAPI after a render input changes";
        X-SwitchMethod = "keep-old";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${config.systemd.user.systemctlPath} --user try-reload-or-restart cliproxyapi.service";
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

    # A catalog that start.sh extended is a snapshot, so re-render it to follow
    # the official one and to drop it once upstream lists every models.json id.
    systemd.user.timers.cliproxyapi-model-catalog = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit.Description = "Refresh the CLIProxyAPI model catalog";
      Timer = {
        OnCalendar = "*-*-* 00/6:20:00";
        RandomizedDelaySec = "10min";
        Unit = "cliproxyapi-env-reload.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    systemd.user.paths.cliproxyapi-backup-auth = lib.mkIf objectstoreEnabled {
      Unit.Description = "Watch auth directories for changes";
      Path = {
        PathChanged = [
          "%h/.cli-proxy-api/objectstore/auths"
        ];
        Unit = "cliproxyapi-backup-auth.service";
      };
      Install.WantedBy = [ "paths.target" ];
    };

    # CLIProxyAPI rewrites auth files on every token refresh, so the path unit
    # fires many times an hour. It gets the auth-only entrypoint and a PATH
    # without sqlite/tar so the analytics snapshot cannot ride along.
    # Token refreshes arrive in bursts, and the default start limit then stops
    # both this service and its path unit until someone resets them, which
    # silently leaves S3 behind.
    systemd.user.services.cliproxyapi-backup-auth = lib.mkIf objectstoreEnabled {
      Unit.Description = "CLIProxyAPI auth backup";
      Unit.X-SwitchMethod = "keep-old";
      Unit.StartLimitIntervalSec = 0;
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash ${backupScript} auth";
        Environment = "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.awscli2
            pkgs.coreutils
            pkgs.docker
          ]
        }";
        UMask = "0077";
      };
    };

    systemd.user.services.cliproxyapi-backup = lib.mkIf objectstoreEnabled {
      Unit.Description = "CLIProxyAPI auth and CPA Manager Plus analytics backup";
      Unit.X-SwitchMethod = "keep-old";
      Service = {
        Type = "oneshot";
        # The analytics snapshot pauses cpa-manager-plus while it reads the
        # database once into a compressed archive. Throttling it to 5 MB/s made
        # the hourly run outlive its own interval, which pinned the WAL
        # permanently and left an 84 GB -wal on kyber's root disk (2026-10-19).
        IOAccounting = true;
        IOWeight = 10;
        # A hung snapshot holds the unit in "activating", which stops the hourly
        # timer without ever failing, so the drift check cannot see it.
        TimeoutStartSec = "2h";
        ExecStart = "${pkgs.bash}/bin/bash ${backupScript} full";
        # kyber's /tmp is a 32 GB tmpfs shared with everything else, too small
        # for the archive, so stage on the root disk.
        Environment = [
          "PATH=${
            lib.makeBinPath [
              pkgs.bash
              pkgs.awscli2
              pkgs.coreutils
              pkgs.gnutar
              pkgs.gzip
              pkgs.sqlite
              pkgs.docker
            ]
          }:/usr/bin:/usr/sbin"
          "CLIPROXY_BACKUP_STAGING_DIR=%h/.local/state/cliproxyapi-backup"
        ];
        UMask = "0077";
      };
    };

    systemd.user.timers.cliproxyapi-backup = lib.mkIf objectstoreEnabled {
      Unit.Description = "Daily CLIProxyAPI and CPA Manager Plus backup";
      Timer = {
        OnBootSec = "5min";
        # Daily, not hourly: the analytics snapshot reads the whole database and
        # pauses the manager while it does, so it belongs in a quiet window
        # rather than 24 times a day.
        OnCalendar = "*-*-* 04:00:00 UTC";
        Persistent = true;
        Unit = "cliproxyapi-backup.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # A saturated Codex region is regional, so the fix is moving the account's
    # egress, not waiting: probe each tunnel and rebind the credentials whose
    # region refuses work. Short interval, cheap probe, sticky moves.
    systemd.user.services.cliproxyapi-egress = lib.mkIf objectstoreEnabled {
      Unit.Description = "Keep Codex credentials on egress nodes with capacity";
      Unit.X-SwitchMethod = "keep-old";
      Unit.StartLimitIntervalSec = 0;
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash ${egressScript} rotate";
        Environment = "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.gnused
          ]
        }:/usr/bin";
        UMask = "0077";
      };
    };

    systemd.user.timers.cliproxyapi-egress = lib.mkIf objectstoreEnabled {
      Unit.Description = "Rotate Codex egress away from saturated regions";
      Timer = {
        OnBootSec = "3min";
        # The client's own cooldown lasts minutes, so the timer has to be shorter
        # than that or a refusal comes and goes between two probes.
        OnUnitActiveSec = "2min";
        Unit = "cliproxyapi-egress.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # The upstream benches an account for its own Retry-After, about five
    # minutes, and a full rotation pass takes longer than that. Clearing on the
    # first probe that answers needs its own short timer or a turn that the model
    # would have served still fails for the whole deadline.
    systemd.user.services.cliproxyapi-egress-sweep = lib.mkIf objectstoreEnabled {
      Unit.Description = "Clear Codex cooldowns that a serving model has outlived";
      Unit.X-SwitchMethod = "keep-old";
      Unit.StartLimitIntervalSec = 0;
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash ${egressScript} sweep";
        Environment = "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.gnused
          ]
        }:/usr/bin";
        UMask = "0077";
      };
    };

    systemd.user.timers.cliproxyapi-egress-sweep = lib.mkIf objectstoreEnabled {
      Unit.Description = "Clear stale Codex cooldowns while the model is served";
      Timer = {
        OnBootSec = "90s";
        OnUnitActiveSec = "20s";
        Unit = "cliproxyapi-egress-sweep.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # The path unit can miss events, so push the auth cache on a clock as well.
    systemd.user.timers.cliproxyapi-backup-auth = lib.mkIf objectstoreEnabled {
      Unit.Description = "Periodically back up CLIProxyAPI auth files";
      Timer = {
        OnBootSec = "2min";
        OnUnitActiveSec = "15min";
        Unit = "cliproxyapi-backup-auth.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # systemctl comes from the host: a newer Nix client cannot reach kyber's
    # older user manager, and its failed queries read as "unit not failed".
    systemd.user.services.cliproxyapi-backup-check = lib.mkIf objectstoreEnabled {
      Unit.Description = "Alert when the CLIProxyAPI S3 auth backup is stale";
      Unit.X-SwitchMethod = "keep-old";
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash ${backupCheckScript}";
        Environment = "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.awscli2
            pkgs.coreutils
            pkgs.findutils
            pkgs.curl
          ]
        }:/usr/bin";
        UMask = "0077";
      };
    };

    systemd.user.timers.cliproxyapi-backup-check = lib.mkIf objectstoreEnabled {
      Unit.Description = "Hourly CLIProxyAPI S3 auth backup drift check";
      Timer = {
        OnBootSec = "20min";
        OnCalendar = "*:30";
        Persistent = true;
        Unit = "cliproxyapi-backup-check.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    systemd.user.services.cliproxyapi-sync-surplus-models = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit = {
        Description = "Sync eligible Surplus coding models into CLIProxyAPI, pi, and opencode";
        After = [
          "network-online.target"
          "cliproxyapi.service"
        ];
        X-SwitchMethod = "keep-old";
        StartLimitIntervalSec = 0;
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash ${syncSurplusModelsScript}";
        Environment = "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.gawk
            pkgs.gnugrep
            pkgs.gnused
          ]
        }";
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

    systemd.user.timers.cliproxyapi-sync-surplus-models = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit.Description = "Periodically sync eligible Surplus coding models into CLIProxyAPI, pi, and opencode";
      Timer = {
        OnBootSec = "3min";
        OnUnitActiveSec = "2min";
        Persistent = true;
        Unit = "cliproxyapi-sync-surplus-models.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    systemd.user.services.cliproxyapi-proxy-secrets-sync = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit = {
        Description = "Sync proxy API keys from Doppler (dotfiles/prd) into ~/.config/cliproxyapi/proxy-secrets.env";
        Wants = [ "network-online.target" ];
        After = [ "network-online.target" ];
        X-SwitchMethod = "keep-old";
      };
      Service = {
        Type = "oneshot";
        Nice = 19;
        IOSchedulingClass = "best-effort";
        CPUQuota = "25%";
        TimeoutStartSec = "90s";
        UMask = "0077";
        NoNewPrivileges = true;
        LimitCORE = 0;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
        ExecStart = "${pkgs.bash}/bin/bash ${syncProxySecretsScript}";
      };
    };

    systemd.user.timers.cliproxyapi-proxy-secrets-sync = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit = {
        Description = "Periodic sync of proxy API keys from Doppler (dotfiles/prd)";
        X-SwitchMethod = "keep-old";
      };
      Timer = {
        OnBootSec = "2m";
        OnUnitActiveSec = "15m";
        RandomizedDelaySec = "60s";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };

    xdg.configFile."cliproxyapi/claude-models.json".source = claudeModels;

    # The tunnels only run on kyber, so other hosts must not route keys to them.
    xdg.configFile."cliproxyapi/kamino-tunnels.json" = lib.mkIf objectstoreEnabled {
      source = kaminoMapping;
    };
  };
}
