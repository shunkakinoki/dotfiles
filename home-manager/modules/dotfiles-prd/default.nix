{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (inputs) host;
  secretFile = ../../../named-hosts/dotfiles-prd/keys + "/${host.nodeName}.age";
  enabled = pkgs.stdenv.hostPlatform.isLinux && builtins.pathExists secretFile;
  agentsPrdSecretFile = ../../../named-hosts/agents-prd/keys + "/${host.nodeName}.age";
  agentsPrdEnabled = pkgs.stdenv.hostPlatform.isLinux && builtins.pathExists agentsPrdSecretFile;
  tracesSecretFile = ../../../named-hosts/traces/keys/traces.env.age;
  tracesEnabled =
    pkgs.stdenv.hostPlatform.isLinux
    && builtins.pathExists tracesSecretFile
    && (import ../../../named-hosts/pubkeys.nix) ? ${host.nodeName};
  homeDir = config.home.homeDirectory;
  envFile = "${homeDir}/.config/agenix/dotfiles-prd.env";
  identityPath =
    if host.isKamino then "/etc/ssh/ssh_host_ed25519_key" else "${homeDir}/.ssh/id_ed25519";
  systemctlPath =
    if pkgs.stdenv.hostPlatform.isLinux then config.systemd.user.systemctlPath else "/bin/false";
  syncScript = pkgs.replaceVars ./sync.sh {
    doppler = "${pkgs.doppler}/bin/doppler";
    filter_host_env = ../../../scripts/filter-host-env.sh;
    systemctl = systemctlPath;
  };
  pushFilteredScript = pkgs.replaceVars ./push-filtered.sh {
    filter_host_env = ../../../scripts/filter-host-env.sh;
    ssh = "${pkgs.openssh}/bin/ssh";
  };
  syncPath = lib.makeBinPath (
    [
      pkgs.bash
      pkgs.coreutils
      pkgs.diffutils
      pkgs.doppler
      pkgs.gnugrep
      pkgs.gnused
      pkgs.inetutils
      pkgs.systemd
    ]
    ++ lib.optionals host.isKyber [ pkgs.openssh ]
  );
in
{
  age.identityPaths = lib.mkIf (enabled && !agentsPrdEnabled && !tracesEnabled) (
    lib.mkDefault [ identityPath ]
  );
  age.secrets."dotfiles-prd.env" = lib.mkIf enabled {
    file = secretFile;
    path = envFile;
    mode = "0400";
  };

  systemd.user.services.dotfiles-doppler-sync = lib.mkIf enabled {
    Unit = {
      Description = "Sync ~/dotfiles/.env from Doppler dotfiles/prd";
      After = [
        "agenix.service"
        "network-online.target"
      ];
      Wants = [
        "agenix.service"
        "network-online.target"
      ];
      ConditionPathExists = envFile;
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.bash}/bin/bash ${syncScript} ${lib.escapeShellArg host.nodeName}";
      Environment = "PATH=${syncPath}";
      TimeoutStartSec = "2min";
      UMask = "0077";
      NoNewPrivileges = true;
      LimitCORE = 0;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      MemoryDenyWriteExecute = true;
      RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
    }
    // lib.optionalAttrs host.isKyber {
      # Only kyber distributes host-filtered .env copies to worker hosts;
      # matic stays strictly pull-only via its own agenix token.
      ExecStartPost = "${pkgs.bash}/bin/bash ${pushFilteredScript}";
    };
  };

  systemd.user.timers.dotfiles-doppler-sync = lib.mkIf enabled {
    Unit.Description = "Periodically sync ~/dotfiles/.env from Doppler dotfiles/prd";
    Timer = {
      OnBootSec = "1min";
      OnUnitActiveSec = "5min";
      RandomizedDelaySec = "30s";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
