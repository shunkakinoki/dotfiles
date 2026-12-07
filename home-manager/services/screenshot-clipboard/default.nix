{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (inputs) host;
  isHeadlessServer =
    (host.isKyber or false)
    || (host.isBeskar or false)
    || (host.isKamino or false)
    || (host.isAndor or false)
    || (host.isPod or false);
  logDir = "${config.home.homeDirectory}/Library/Logs";
  # clipboard-copy-image goes through osascript, which reloads the AppleScript
  # runtime and takes about a second on the first copy after the agent idles.
  # A native NSPasteboard write stays in the low milliseconds.
  pasteboardPng = pkgs.runCommandCC "pasteboard-png" { } ''
    mkdir -p $out/bin
    $CC -fobjc-arc -O2 -framework AppKit ${./pasteboard-png.m} -o $out/bin/pasteboard-png
  '';
in
{
  # Verify the watcher after Home Manager installs its plist, including switches
  # that leave a registered but stopped job unchanged.
  home.activation.screenshotClipboard = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
    lib.hm.dag.entryAfter [ "setupLaunchAgents" ] ''
      $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./ensure-loaded.sh}
    ''
  );

  # A long-lived fswatch (FSEvents) stream on ~/Desktop silently stops
  # delivering events after a while, and launchd WatchPaths is throttled to
  # seconds and drops triggers. A kqueue vnode watch on the directory itself
  # fires within milliseconds and does not go through FSEvents.
  launchd.agents.screenshot-clipboard = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.python3}/bin/python3"
        "${./kqueue-watch.py}"
        "${pkgs.bash}/bin/bash"
        "${./copy-latest.sh}"
      ];
      EnvironmentVariables = {
        PATH = "/usr/bin:/bin";
        CLIPBOARD_COPY_IMAGE = "${pasteboardPng}/bin/pasteboard-png";
      };
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 10;
      ProcessType = "Interactive";
      StandardOutPath = "${logDir}/screenshot-clipboard.log";
      StandardErrorPath = "${logDir}/screenshot-clipboard.error.log";
    };
  };

  systemd.user.services.screenshot-clipboard =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && !isHeadlessServer)
      {
        Unit = {
          Description = "Auto-copy screenshots to clipboard";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          Type = "simple";
          Environment = "PATH=${
            lib.makeBinPath [
              pkgs.bash
              pkgs.coreutils
              pkgs.fswatch
              pkgs.wl-clipboard
              pkgs.xclip
            ]
          }";
          ExecStart = "${pkgs.bash}/bin/bash ${./watch.sh}";
          Restart = "on-failure";
          RestartSec = 30;
          NoNewPrivileges = true;
          UMask = "0077";
        };
        Install = {
          WantedBy = [ "graphical-session.target" ];
        };
      };
}
