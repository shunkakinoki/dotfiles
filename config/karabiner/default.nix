{
  config,
  ...
}:
{
  # Karabiner-Elements requires ~/.config/karabiner/karabiner.json to be a
  # writable regular file (it refuses to save when symlinked into the read-only
  # Nix store). Install a writable copy during activation instead of using
  # home.file.
  home.activation.karabinerConfig = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    karabiner_dir="${config.home.homeDirectory}/.config/karabiner"
    karabiner_target="$karabiner_dir/karabiner.json"
    mkdir -p "$karabiner_dir"
    chmod 700 "$karabiner_dir"
    if [ -L "$karabiner_target" ]; then
      rm -f "$karabiner_target"
    fi
    install -m 0600 "${./karabiner.json}" "$karabiner_target"
  '';
}
