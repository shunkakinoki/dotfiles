{
  config,
  inputs,
  lib,
  pkgs,
  isRunner ? false,
  ...
}:
let
  inherit (pkgs.stdenv.hostPlatform) isLinux;
  host = inputs.host or { };
  isHeadlessServer =
    (host.isKyber or false)
    || (host.isBeskar or false)
    || (host.isKamino or false)
    || (host.isAndor or false)
    || (host.isPod or false);
  isPersonalWorkstation =
    !isHeadlessServer && ((host.isGalactica or false) || (host.isMatic or false));
  identityKey =
    if config.home.username == "root" then
      "/etc/ssh/ssh_host_ed25519_key"
    else
      "${config.home.homeDirectory}/.ssh/id_ed25519";
in
{
  programs.gpg = {
    enable = true;
    settings.default-key = "shunkakinoki@gmail.com";
  };

  # Import the personal GPG signing key only on personal workstations (galactica, matic).
  # Servers and worker fleets must never hold the personal signing identity.
  home.activation.importGpgKey = lib.mkIf (!isRunner && isPersonalWorkstation) (
    config.lib.dag.entryAfter [ "linkGeneration" ] ''
      $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../activation/import-gpg-key.sh}" \
        "${config.home.homeDirectory}/dotfiles/named-hosts/galactica/keys/gpg.age" \
        "${identityKey}" \
        "${pkgs.rage}/bin/rage" \
        "${pkgs.gnupg}/bin/gpg" \
        "C2E97FCFF482925D"
    ''
  );

  services.gpg-agent = lib.mkIf isLinux {
    enable = true;
    defaultCacheTtl = lib.mkDefault 2147483647;
    maxCacheTtl = lib.mkDefault 2147483647;
    pinentry.package = lib.mkDefault pkgs.pinentry-curses;
    enableSshSupport = false;
    # fish's shellInit already sets GPG_TTY without spawning `tty`.
    enableFishIntegration = false;
  };

}
