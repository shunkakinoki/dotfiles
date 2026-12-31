{
  config,
  pkgs,
  isRunner,
  username,
}:
{
  ids.gids.nixbld = 350;

  # Set environment variables for GUI applications (VS Code, etc.)
  launchd.user.envVariables = {
    SHELL = "${pkgs.bash}/bin/bash";
    GOROOT = "/etc/go-root";
    GOPATH = "/Users/${username}/go";
    PATH = "/Users/${username}/go/bin:/etc/profiles/per-user/${username}/bin:/run/current-system/sw/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";
  };

  environment.etc."go-root".source = "${pkgs.go}/share/go";

  # Avoid nixpkgs options.json warning during docs generation.
  documentation.enable = false;

  system = {
    stateVersion = 4;
    primaryUser = username;
    defaults = {
      ".GlobalPreferences" = {
        "com.apple.sound.beep.sound" = /System/Library/Sounds/Blow.aiff;
      };
      ActivityMonitor = {
        OpenMainWindow = true;
        ShowCategory = 100;
      };
      SoftwareUpdate.AutomaticallyInstallMacOSUpdates = true;
      LaunchServices.LSQuarantine = false;
      CustomSystemPreferences = {
        "com.apple.screensaver" = {
          askForPassword = true;
          askForPasswordDelay = 0;
          idleTime = 600;
        };
      };
      CustomUserPreferences = {
        "com.apple.controlcenter" = {
          "NSStatusItem VisibleCC Bluetooth" = true;
          "NSStatusItem VisibleCC Clock" = true;
          "NSStatusItem VisibleCC WiFi" = true;
        };
        # The screenshot-clipboard agent copies files saved to ~/Desktop, so
        # captures must land on disk. The Screenshot app's Options menu writes
        # target-screenshot, which overrides target, so both are pinned.
        "com.apple.screencapture" = {
          location = "/Users/${username}/Desktop";
          target = "file";
          "target-screenshot" = "file";
        };
      };
      NSGlobalDomain = {
        AppleICUForce24HourTime = true;
        AppleInterfaceStyle = "Dark";
        AppleInterfaceStyleSwitchesAutomatically = true;
        AppleShowAllExtensions = true;
        InitialKeyRepeat = 15;
        KeyRepeat = 2;
        NSAutomaticCapitalizationEnabled = false;
        NSAutomaticPeriodSubstitutionEnabled = true;
        NSAutomaticSpellingCorrectionEnabled = false;
        NSNavPanelExpandedStateForSaveMode = true;
        NSNavPanelExpandedStateForSaveMode2 = true;
        PMPrintingExpandedStateForPrint = true;
        PMPrintingExpandedStateForPrint2 = true;
        "com.apple.keyboard.fnState" = false;
        "com.apple.sound.beep.volume" = 1.0;
        "com.apple.springing.delay" = 0.5;
        "com.apple.springing.enabled" = true;
        "com.apple.swipescrolldirection" = true;
        "com.apple.trackpad.forceClick" = true;
        "com.apple.trackpad.scaling" = 3.0;
      };
      controlcenter = {
        Bluetooth = true;
      };
      finder = {
        AppleShowAllExtensions = true;
        AppleShowAllFiles = true;
        FXEnableExtensionChangeWarning = false;
        FXPreferredViewStyle = "Nlsv";
        FXRemoveOldTrashItems = true;
        NewWindowTarget = "Recents";
        _FXShowPosixPathInTitle = true;
        CreateDesktop = false;
        QuitMenuItem = true;
        ShowExternalHardDrivesOnDesktop = true;
        ShowHardDrivesOnDesktop = false;
        ShowPathbar = true;
        ShowRemovableMediaOnDesktop = true;
        ShowStatusBar = true;
      };
      hitoolbox.AppleFnUsageType = "Do Nothing";
      iCal = {
        CalendarSidebarShown = true;
      };
      loginwindow = {
        DisableConsoleAccess = null;
        GuestEnabled = null;
        LoginwindowText = null;
        PowerOffDisabledWhileLoggedIn = null;
        RestartDisabled = null;
        RestartDisabledWhileLoggedIn = null;
        SHOWFULLNAME = null;
        ShutDownDisabled = null;
        ShutDownDisabledWhileLoggedIn = null;
        SleepDisabled = null;
        autoLoginUser = null;
      };
      magicmouse.MouseButtonMode = "OneButton";
      menuExtraClock = {
        FlashDateSeparators = false;
        Show24Hour = true;
        ShowAMPM = false;
        ShowDate = 1;
        ShowDayOfWeek = true;
        ShowSeconds = true;
      };
      screensaver = {
        askForPassword = true;
        askForPasswordDelay = 0;
      };
      trackpad = {
        ActuateDetents = true;
        Clicking = true;
        DragLock = false;
        Dragging = true;
        ForceSuppressed = false;
        TrackpadRightClick = true;
        TrackpadPinch = true;
        TrackpadRotate = true;
        TrackpadMomentumScroll = true;
        TrackpadThreeFingerDrag = false;
        TrackpadCornerSecondaryClick = 0;
        TrackpadFourFingerHorizSwipeGesture = 2;
        TrackpadFourFingerPinchGesture = 2;
        TrackpadFourFingerVertSwipeGesture = 2;
        TrackpadThreeFingerHorizSwipeGesture = 2;
        ActuationStrength = 0;
        FirstClickThreshold = 0;
        SecondClickThreshold = 0;
        TrackpadThreeFingerTapGesture = 2;
        TrackpadThreeFingerVertSwipeGesture = 2;
        TrackpadTwoFingerDoubleTapGesture = true;
        TrackpadTwoFingerFromRightEdgeSwipeGesture = 3;
      };
    };
    activationScripts.extraActivation.text = builtins.toString (
      if !isRunner && (builtins.getEnv "NIX_OFFLINE" != "1") then
        ''
          # Agent worktrees churn millions of files; Spotlight indexing them burns CPU and disk.
          # Touch .metadata_never_index in each existing directory (works without Full Disk Access)
          # and also update VolumeConfiguration.plist when TCC allows access.
          spotlight_dirs=(
            /Users/${username}/dotfiles/.worktrees
            /Users/${username}/dotfiles/.claude/worktrees
            /Users/${username}/.codex/worktrees
            /Users/${username}/.Trash
          )
          for dir in "''${spotlight_dirs[@]}"; do
            [ -d "$dir" ] || continue
            touch "$dir/.metadata_never_index" 2>/dev/null || true
          done
          spotlight_plist=/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist
          if [ -r "$spotlight_plist" ] && [ -w "$spotlight_plist" ]; then
            if ! (
              spotlight_changed=0
              /usr/libexec/PlistBuddy -c "Print :Exclusions" "$spotlight_plist" >/dev/null 2>&1 \
                || /usr/libexec/PlistBuddy -c "Add :Exclusions array" "$spotlight_plist" \
                || exit 1
              for dir in "''${spotlight_dirs[@]}"; do
                [ -d "$dir" ] || continue
                if ! /usr/libexec/PlistBuddy -c "Print :Exclusions" "$spotlight_plist" | sed 's/^ *//' | grep -qxF "$dir"; then
                  /usr/libexec/PlistBuddy -c "Add :Exclusions: string $dir" "$spotlight_plist" || exit 1
                  spotlight_changed=1
                fi
              done
              if [ "$spotlight_changed" = 1 ]; then
                killall mds 2>/dev/null || true
              fi
            ); then
              echo "⚠️ Spotlight index exclusions not applied; continuing activation" >&2
            fi
          fi

          if ! softwareupdate --all --install; then
            echo "⚠️ macOS software update failed; continuing activation" >&2
          fi
        ''
      else
        ''
          echo "Skipping activation scripts for runner";
        ''
    );
  };
}
