{ username }:
{
  security = {
    # Enforce Touch ID for general sudo instead of wildcard NOPASSWD: ALL.
    # Allow passwordless execution only for the narrow unattended commands run
    # by launchd dotfiles-updater and Nix GC (no env/sh/tee/sed escapes).
    sudo.extraConfig = ''
      Defaults:${username} env_keep += "HOST HOSTNAME NIXPKGS_ALLOW_UNFREE"
      ${username} ALL=(root) NOPASSWD: /run/current-system/sw/bin/darwin-rebuild switch *, /nix/var/nix/profiles/default/bin/nix-collect-garbage *, /usr/local/bin/determinate-nixd upgrade
    '';
    pam.services.sudo_local.touchIdAuth = true;
  };
}
