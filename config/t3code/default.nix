{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  activateSettings = ./activate-settings.sh;
  activateClientSettings = ./activate-client-settings.sh;
  stateDir = "${config.home.homeDirectory}/.t3/userdata";
  cliproxy = import ../shared/cliproxy-base-url.nix;
  cliproxyBaseUrl = cliproxy.baseUrl inputs.host;
  # T3 owns t3code.service on Linux; Darwin has no unit to reload. The Nix
  # systemctl cannot reach the user bus of every host's older systemd.
  systemctlBin = lib.optionalString pkgs.stdenv.hostPlatform.isLinux config.systemd.user.systemctlPath;
  t3Enabled = pkgs.stdenv.hostPlatform.isLinux && !(inputs.host.t3ConnectDisabled or false);
  applySettings = systemctl: ''
    ${pkgs.bash}/bin/bash "${activateSettings}" \
      "${./server-settings.json}" \
      "${pkgs.jq}/bin/jq" \
      "${config.home.homeDirectory}/dotfiles/.env" \
      "${stateDir}" \
      "${systemctl}" \
      "${./grok.sh}" \
      "${cliproxyBaseUrl}"'';
in
{
  # T3 Code owns ~/.t3/userdata/settings.json and rewrites it as provider state
  # changes, so merge the managed CLIProxy instances instead of replacing the
  # file. The CLIProxy credential is injected at activation time from the shared
  # dotenv (see activate-settings.sh); the template only carries a placeholder.
  home.activation.t3codeSettings = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${activateSettings}" \
      "${./server-settings.json}" \
      "${pkgs.jq}/bin/jq" \
      "${config.home.homeDirectory}/dotfiles/.env" \
      "${stateDir}" \
      "${systemctlBin}" \
      "${./grok.sh}" \
      "${cliproxyBaseUrl}"
  '';

  # A switch writes nothing while T3 runs; this applies what it held back. A unit
  # start lacks the activation's PATH, hence coreutils. The dash lets T3 start
  # even when this fails; without the timeout, a hang would use up the unit's
  # start timeout and T3 would stay down.
  xdg.configFile."systemd/user/t3code.service.d/managed-settings.conf" = lib.mkIf t3Enabled {
    text = ''
      [Service]
      ExecStartPre=-${pkgs.coreutils}/bin/timeout 30 ${pkgs.coreutils}/bin/env PATH=${pkgs.coreutils}/bin ${applySettings ""}
    '';
  };

  # Favorites and model visibility are device-local; T3 rewrites this file too.
  home.activation.t3codeClientSettings = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${activateClientSettings}" \
      "${./client-settings.json}" \
      "${pkgs.jq}/bin/jq" \
      "${stateDir}"
  '';
}
