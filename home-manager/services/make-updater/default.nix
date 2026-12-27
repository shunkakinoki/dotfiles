{
  config,
  inputs,
  pkgs,
  ...
}:
let
  inherit (pkgs) lib;
  inherit (inputs) host;
  isHeadlessServer =
    (host.isKyber or false)
    || (host.isBeskar or false)
    || (host.isKamino or false)
    || (host.isAndor or false)
    || (host.isPod or false);
in
{
  launchd.agents.make-updater = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./update.sh}"
      ];
      EnvironmentVariables = {
        PATH = "${
          lib.makeBinPath [
            pkgs.git
            pkgs.bash
            pkgs.coreutils
            pkgs.gnumake
            pkgs.jq
            pkgs.neovim
            pkgs.nix
          ]
        }:/nix/var/nix/profiles/default/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin";
      };
      StartInterval = 10800;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/make-updater.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/make-updater.error.log";
    };
  };

  systemd.user.services.make-updater =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && !isHeadlessServer)
      {
        Unit = {
          Description = "Make update service";
          X-SwitchMethod = "keep-old";
        };
        Service = {
          Type = "oneshot";
          Environment = [
            "PATH=${
              lib.makeBinPath [
                pkgs.autoconf
                pkgs.bash
                pkgs.beamPackages.elixir
                pkgs.binutils
                pkgs.cargo
                pkgs.coreutils
                pkgs.curl
                pkgs.gawk
                pkgs.gcc
                pkgs.ghq
                pkgs.git
                pkgs.gnugrep
                pkgs.gnumake
                pkgs.gnused
                pkgs.go
                pkgs.jq
                pkgs.lld
                pkgs.libtool
                pkgs.neovim
                pkgs.nix
                pkgs.openssl.dev
                pkgs.pkg-config
                pkgs.rustup
                pkgs.sudo
                pkgs.which
              ]
            }"
            "AUTOMATED_UPDATE=true"
            "RUSTUP_HOME=%h/.rustup"
            "CARGO_HOME=%h/.cargo"
            "PKG_CONFIG_PATH=${pkgs.openssl.dev}/lib/pkgconfig:${pkgs.icu.dev}/lib/pkgconfig"
            "CGO_CFLAGS=-I${pkgs.icu.dev}/include"
            "CGO_CXXFLAGS=-I${pkgs.icu.dev}/include"
            "CGO_LDFLAGS=-L${pkgs.icu.out}/lib"
          ];
          Nice = 19;
          IOSchedulingPriority = 7;
          ExecStart = "${./update.sh}";
        };
      };

  systemd.user.timers.make-updater =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && !isHeadlessServer)
      {
        Unit = {
          Description = "Timer for make update";
        };
        Timer = {
          OnCalendar = "*-*-* 1/3:30:00";
          Persistent = true;
        };
        Install = {
          WantedBy = [ "timers.target" ];
        };
      };
}
