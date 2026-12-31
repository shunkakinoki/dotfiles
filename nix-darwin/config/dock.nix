{ username }:
{
  system.defaults.dock = {
    autohide = true;
    autohide-delay = 0.0;
    expose-animation-duration = 0.1;
    expose-group-apps = true;
    launchanim = false;
    mineffect = "scale";
    mru-spaces = false;
    orientation = "bottom";
    persistent-apps = [
      "/System/Applications/Reminders.app"
      "/System/Applications/Notes.app"
      "/System/Applications/Mail.app"
      "/Applications/ChatGPT.app"
      "/Applications/Claude.app"
      "/Applications/Grok Build.app"
      "/Applications/Grok Bot.app"
      "/Applications/Muse.app"
      "/Applications/Antigravity.app"
      "/Applications/Conductor.app"
      "/Applications/OpenCode.app"
      "/Applications/OpenFactor.app"
      "/Applications/T3 Code (Nightly).app"
      "/Applications/OpenClaw.app"
      "/Applications/Hermes.app"
      "/Applications/Beekeeper Studio.app"
      "/Applications/Google Chrome.app"
      "/Applications/Docker.app"
      "/Applications/Docker.app/Contents/MacOS/Docker Desktop.app"
      "/Applications/LM Studio.app"
      "/Applications/Screen Studio.app"
      "/Applications/Paper.app"
      "/Applications/Notion.app"
      "/Applications/iTerm.app"
      "/Applications/Ghostty.app"
      "/Applications/Rex.app"
      "/Applications/Linear.app"
      "/Applications/Tailscale.app"
      "/Applications/Visual Studio Code.app"
      "/Applications/Visual Studio Code - Insiders.app"
      "/Applications/Xcode.app"
      "/Applications/Zed.app"
      "/System/Applications/Messages.app"
      "/Applications/Telegram Desktop.app"
      "/Applications/WhatsApp.app"
      "/Applications/Beeper Desktop.app"
      "/Applications/Slack.app"
      "/Applications/Discord.app"
      "/System/Applications/Music.app"
      "/System/Applications/Podcasts.app"
      "/System/Applications/iPhone Mirroring.app"
      "/System/Applications/System Settings.app"
    ];
    persistent-others = [
      {
        folder = {
          path = "/Users/${username}/Downloads";
          arrangement = "date-added";
          displayas = "stack";
          showas = "fan";
        };
      }
    ];
    show-process-indicators = true;
    show-recents = true;
    showhidden = true;
    tilesize = 42;
  };
}
