{
  config,
  pkgs,
  lib,
  inputs,
  username,
  isRunner ? false,
  ...
}:
let
  hmConfig = import ../config { inherit inputs; };
  modules = import ./modules;
  nix = import ./nix;
  packages = import ./packages { inherit pkgs inputs isRunner; };
  hostIdentityPath = lib.makeBinPath [
    pkgs.inetutils
    pkgs.coreutils
    pkgs.tailscale
    pkgs.jq
  ];
  programs = import ./programs {
    inherit config lib pkgs;
    sources = { };
  };
  services = import ./services {
    inherit
      config
      lib
      pkgs
      inputs
      ;
  };
  isHeadlessFleetHost =
    (inputs.host.isBeskar or false)
    || (inputs.host.isKyber or false)
    || (inputs.host.isKamino or false)
    || (inputs.host.isMatic or false)
    || (inputs.host.isAndor or false)
    || (inputs.host.isGalactica or false)
    || (inputs.host.isViper or false);
in
{
  imports =
    hmConfig
    ++ modules
    ++ nix
    ++ programs
    ++ services
    ++ [
      inputs.agenix.homeManagerModules.default
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      inputs.rex.homeManagerModules.default
      { services.rex.enable = true; }
    ]
    ++ lib.optionals (pkgs.stdenv.hostPlatform.isLinux && inputs.host.isDesktop) [
      inputs.handy.homeManagerModules.default
      {
        services.handy = {
          enable = true;
          package = inputs.handy.packages.${pkgs.stdenv.hostPlatform.system}.handy;
        };
      }
    ];

  home.username = username;
  home.homeDirectory = lib.mkIf pkgs.stdenv.hostPlatform.isLinux "/home/${username}";
  home.packages = packages;
  home.stateVersion = "24.11";

  home.activation.verifyHostIdentity =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && inputs.host.nodeName != "unknown")
      (
        config.lib.dag.entryBefore [ "backupExistingFiles" "checkLinkTargets" "writeBoundary" ] ''
          export PATH=${hostIdentityPath}:$PATH
          ${pkgs.bash}/bin/bash ${./activation/check-host-identity.sh} ${lib.escapeShellArg inputs.host.nodeName}
        ''
      );

  home.activation.restorePreviousGeneration = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    config.lib.dag.entryBefore [ "writeBoundary" ] (
      builtins.readFile ./activation/restore-previous-generation.sh
    )
  );

  home.activation.maskPoweroffTargets =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && isHeadlessFleetHost)
      (
        config.lib.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activation/mask-poweroff-targets.sh}
        ''
      );

  # Agents launched by the user manager (T3 Code, Herdr, OpenClaw) never source
  # a login shell, so give them the same session environment. environment.d
  # cannot run command substitutions, so those shell-only values stay behind.
  # Empty values render as bare `NAME=` lines, which environment.d rejects.
  systemd.user.sessionVariables = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    lib.filterAttrs (
      _: value: toString value != "" && !(lib.hasInfix "$(" (toString value))
    ) config.home.sessionVariables
  );

  # Suppress home-manager manual options.json generation warning.
  manual.manpages.enable = false;

  accounts.email.accounts = {
    Gmail = {
      primary = true;
      flavor = "gmail.com";
      realName = "Shun Kakinoki";
      address = "shunkakinoki@gmail.com";
    };
  };
}
