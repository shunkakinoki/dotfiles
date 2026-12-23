{
  config,
  inputs,
  pkgs,
  ...
}:
let
  inherit (pkgs) lib;
  canonicalHost =
    if inputs.host.isKyber then
      "kyber"
    else if inputs.host.isBeskar then
      "beskar"
    else if inputs.host.isMatic then
      "matic"
    else if inputs.host.isKamino then
      inputs.host.nodeName
    else
      null;
in
{
  launchd.agents.dotfiles-updater = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./update.sh}"
      ];
      # launchd starts agents with a bare PATH. install.sh needs the Nix daemon's
      # client and the system make, curl, and sudo; without them it tries to
      # reinstall Nix and fails. AUTOMATED_UPDATE keeps an unattended run from
      # rewriting flake.lock, as on Linux.
      EnvironmentVariables = {
        PATH = "${
          lib.makeBinPath [
            pkgs.git
            pkgs.gnupg
            pkgs.bash
            pkgs.bun
            pkgs.coreutils
            pkgs.jq
            pkgs.rsync
          ]
        }:/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";
        AUTOMATED_UPDATE = "true";
        DOTFILES_TRUSTED_SIGNERS_KEYRING = "${./trusted-signers.asc}";
      };
      StartInterval = 10800;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/dotfiles-updater.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/dotfiles-updater.error.log";
    };
  };

  # Runs in the activate shell, before writeBoundary moves the profile to the
  # new generation.
  home.activation.adoptPreviousGeneration = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    config.lib.dag.entryBefore [ "writeBoundary" ] (builtins.readFile ./adopt-previous-generation.sh)
  );

  systemd.user.services.dotfiles-updater = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Dotfiles auto-updater service";
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      # systemctl comes from the host: a Nix systemd newer than the host's user
      # manager (Ubuntu on kyber) gets "Connection refused" on the user bus.
      Environment = [
        "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.bun
            pkgs.coreutils
            pkgs.curl
            pkgs.docker
            pkgs.gawk
            pkgs.git
            pkgs.gnugrep
            pkgs.gnumake
            pkgs.gnupg
            pkgs.gnused
            pkgs.jq
            pkgs.nix
            pkgs.rsync
            pkgs.sudo
            pkgs.which
          ]
        }:/run/current-system/sw/bin:/usr/bin:/bin"
        "AUTOMATED_UPDATE=true"
        "DOTFILES_TRUSTED_SIGNERS_KEYRING=${./trusted-signers.asc}"
      ]
      ++ lib.optional (canonicalHost != null) "HOST=${canonicalHost}";
      Nice = 19;
      IOSchedulingPriority = 7;
      LimitCORE = 0;
      # A oneshot unit has no start timeout by default, so a hung install would
      # hold the unit activating and the timer could never start another run.
      TimeoutStartSec = "2h";
      # %t matches the XDG_RUNTIME_DIR lock that `make switch` holds; skip this run instead of racing it.
      ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/dotfiles-switch.lock ${./update.sh}";
    }
    // lib.optionalAttrs inputs.host.isKamino {
      # Executor lanes share app.slice with this unit. Give foreground work the
      # CPU share during contention while allowing activation to use idle cores.
      CPUWeight = 20;
    };
  };

  systemd.user.timers.dotfiles-updater = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Timer for dotfiles auto-updater";
      # Keep the updater timer active across switches so a mid-switch failure
      # can never leave automatic updates stopped.
      X-SwitchMethod = "keep-old";
    };
    Timer = {
      OnCalendar = "*-*-* 00/3:00:00";
      Persistent = true;
      # Hosts share one binary cache and one origin; spread their fetches.
      RandomizedDelaySec = "5m";
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
