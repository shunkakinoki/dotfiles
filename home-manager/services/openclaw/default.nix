{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  inherit (inputs) host;
  homeDir = config.home.homeDirectory;
  k3sProxy = pkgs.writeShellApplication {
    name = "openclaw-k3s-proxy";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.iproute2
      pkgs.socat
    ];
    text = builtins.readFile ./k3s-proxy.sh;
  };
  stateMaintenance = pkgs.writeShellApplication {
    name = "openclaw-state-maintenance";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./state-maintenance.sh;
  };
  tmpCleanup = pkgs.writeShellApplication {
    name = "openclaw-gateway-tmp-cleanup";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
    ];
    text = builtins.readFile ./gateway-tmp-cleanup.sh;
  };
in
# Only enable on beskar (gateway host)
lib.mkIf host.isBeskar {
  # Ensure OpenClaw directories exist with correct permissions
  home.activation.openclawSetup = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate.sh}" "${homeDir}"
  '';

  # Systemd service for OpenClaw gateway
  systemd.user.services.openclaw-gateway = {
    Unit = {
      Description = "OpenClaw gateway";
      After = [
        "network-online.target"
        "install-npm-globals.service"
      ];
      Wants = [ "network-online.target" ];
      X-SwitchMethod = "restart";
      StartLimitIntervalSec = 300;
      StartLimitBurst = 10;
    };
    Service = {
      Type = "simple";
      ExecStartPre = "-${tmpCleanup}/bin/openclaw-gateway-tmp-cleanup";
      ExecStart = "${homeDir}/.bun/bin/openclaw gateway run --port 18789 --bind loopback";
      Restart = "always";
      RestartSec = "5s";
      # The gateway drains in-flight runs and closes its SQLite handles on
      # SIGTERM; the default 90s timeout SIGKILLs it mid-drain and the restart
      # then opens a locked agent database. Mixed mode sends SIGTERM to the
      # main process only, so it shuts down its agent children itself.
      TimeoutStopSec = "330s";
      KillMode = "mixed";
      # OpenClaw creates read-only SQLite snapshots for concurrent requests.
      # Protect the gateway's CPU, I/O, and memory floor against burst user
      # workloads without imposing per-unit bandwidth or IOPS caps that stall
      # concurrent agent children sharing this cgroup.
      CPUAccounting = true;
      CPUWeight = 500;
      IOAccounting = true;
      IOWeight = 500;
      MemoryAccounting = true;
      MemoryLow = "1G";
      EnvironmentFile = [ "-${homeDir}/dotfiles/.env" ];
      Environment = [
        "HOME=${homeDir}"
        "SHELL=${config.home.profileDirectory}/bin/bash"
        "PATH=${homeDir}/.local/bin:${homeDir}/.bun/bin:${homeDir}/.nix-profile/bin:${homeDir}/.local/share/pnpm/bin:${homeDir}/.local/share/fnm/aliases/default/bin:${homeDir}/.npm-global/bin:/usr/local/bin:/usr/bin:/bin"
        # Plugin captures exceed the user runtime tmpfs and stall under the
        # root-disk I/O cap during startup.
        "TMPDIR=/dev/shm/openclaw-gateway"
      ];
      WorkingDirectory = "${homeDir}/.openclaw";
      UMask = "0077";
      LimitCORE = 0;
      StandardOutput = "append:/tmp/openclaw/openclaw-gateway.log";
      StandardError = "append:/tmp/openclaw/openclaw-gateway.log";
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };

  # Keep the gateway loopback-only while making it reachable from k3s. The
  # proxy binds exclusively to Kyber's CNI bridge, so port 18789 is not exposed
  # on the public or Tailscale interfaces.
  systemd.user.services.openclaw-k3s-proxy = lib.mkIf host.isK3sServer {
    Unit = {
      Description = "OpenClaw k3s bridge proxy";
      After = [ "openclaw-gateway.service" ];
      Requires = [ "openclaw-gateway.service" ];
      X-SwitchMethod = "restart";
      StartLimitIntervalSec = 300;
      StartLimitBurst = 3;
    };
    Service = {
      Type = "simple";
      ExecStart = "${k3sProxy}/bin/openclaw-k3s-proxy";
      Restart = "on-failure";
      RestartSec = "30s";
      UMask = "0077";
      NoNewPrivileges = true;
      LimitCORE = 0;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      MemoryDenyWriteExecute = true;
      RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
      MemoryMax = "256M";
      TasksMax = 64;
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };

  systemd.user.services.openclaw-state-maintenance = {
    Unit = {
      Description = "Compact OpenClaw state while the gateway is already offline";
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${stateMaintenance}/bin/openclaw-state-maintenance";
      TimeoutStartSec = "30m";
      IOAccounting = true;
      EnvironmentFile = [ "-${homeDir}/dotfiles/.env" ];
      Environment = [
        "HOME=${homeDir}"
        "PATH=${homeDir}/.local/bin:${homeDir}/.bun/bin:${homeDir}/.nix-profile/bin:/usr/local/bin:/usr/bin:/bin"
        # Without these the unit's own `systemctl --user` calls cannot reach the
        # session bus, so the gateway-state read is unknown and maintenance
        # cannot establish that offline work is allowed.
        "XDG_RUNTIME_DIR=%t"
        "DBUS_SESSION_BUS_ADDRESS=unix:path=%t/bus"
      ];
      WorkingDirectory = "${homeDir}/.openclaw";
      UMask = "0077";
      NoNewPrivileges = true;
      LimitCORE = 0;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
      StandardOutput = "append:/tmp/openclaw/openclaw-state-maintenance.log";
      StandardError = "append:/tmp/openclaw/openclaw-state-maintenance.log";
    };
  };

  systemd.user.timers.openclaw-state-maintenance = {
    Unit.Description = "Periodically bound the OpenClaw shared state database";
    Timer = {
      OnCalendar = "*-*-* 09:20:00 UTC";
      Persistent = true;
      RandomizedDelaySec = "5m";
      Unit = "openclaw-state-maintenance.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };

  # The running gateway leaks its multi-GB plugin build captures into the
  # RAM-backed TMPDIR without ever disposing them, and ExecStartPre only runs on
  # restart. OpenClaw owns that lifecycle, so age the captures out instead.
  systemd.user.tmpfiles.rules = [
    "e /dev/shm/openclaw-gateway/openclaw-plugin-build-* - - - 1h"
  ];
  # The stock user clean timer runs daily; a day of leaks fills /dev/shm. A
  # wall-clock schedule is needed because OnUnitActiveSec never arms when the
  # timer starts after OnStartupSec has passed and the service has not yet run.
  xdg.configFile."systemd/user/systemd-tmpfiles-clean.timer.d/hourly.conf".text = ''
    [Timer]
    OnUnitActiveSec=
    OnCalendar=hourly
  '';
}
