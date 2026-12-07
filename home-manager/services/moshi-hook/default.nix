{
  config,
  pkgs,
  ...
}:
let
  inherit (pkgs) lib;
  moshiHookBin =
    if pkgs.stdenv.hostPlatform.isDarwin then
      config.lib.file.mkOutOfStoreSymlink "/opt/homebrew/bin/moshi-hook"
    else
      "${pkgs.moshi-hook}/bin/moshi-hook";
in
{
  # Pi/OpenCode/OMP plugins spawn this exact path; PATH is not consulted.
  home.file.".local/bin/moshi-hook" = {
    source = moshiHookBin;
  };

  systemd.user.services.moshi-hook = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Moshi Hook daemon";
      After = [ "network.target" ];
    };
    Service = {
      Type = "simple";
      ExecStart = "${pkgs.moshi-hook}/bin/moshi-hook serve";
      Restart = "always";
      RestartSec = 5;
      NoNewPrivileges = true;
      UMask = "0077";
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };
}
