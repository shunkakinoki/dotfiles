{
  config,
  pkgs,
  ...
}:
{
  launchd.agents.brew-upgrader = pkgs.lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./upgrade.sh}"
      ];
      RunAtLoad = true;
      StartInterval = 10800;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/brew-upgrader.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/brew-upgrader.error.log";
    };
  };
}
