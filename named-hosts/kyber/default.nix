# Kyber - Ubuntu Linux server configuration
{
  inputs,
  username ? "ubuntu",
  system ? "x86_64-linux",
}:
let
  inherit (inputs) home-manager agenix;
  overlays = import ../../overlays { inherit inputs; };
  nixpkgsConfig = import ../../lib/nixpkgs-config.nix {
    nixpkgsLib = inputs.nixpkgs.lib;
  };
  pkgs = import inputs.nixpkgs {
    inherit system overlays;
    config = nixpkgsConfig;
  };
  baseHost = import ../../lib/host.nix;
  tailscaleUpArgs = [
    "--reset"
    "--operator=${username}"
    "--ssh=false"
    "--accept-dns=true"
    "--advertise-exit-node"
  ];
  sshAuthorizedKeys = import ../ssh-authorized-keys.nix;
  authorizedKeysFile = pkgs.writeText "kyber-authorized-keys" (
    pkgs.lib.concatStringsSep "\n" sshAuthorizedKeys.kyber + "\n"
  );
in
home-manager.lib.homeManagerConfiguration {
  inherit pkgs;
  extraSpecialArgs = {
    inherit username pkgs;
    isRunner = false;
    inputs = inputs // {
      host = baseHost // {
        isAndor = false;
        isKyber = true;
        isK3sServer = false;
        k3s = null;
        nodeName = "kyber";
      };
    };
  };
  modules = [
    agenix.homeManagerModules.default
    ../../home-manager/default.nix
    (
      { config, lib, ... }:
      {
        home = {
          inherit username;
          homeDirectory = lib.mkForce "/home/${username}";
          activation.backupExistingFiles = lib.mkForce {
            before = [ "checkLinkTargets" ];
            after = [ ];
            data = ''
              ${pkgs.bash}/bin/bash ${./activate-backup-files.sh} "$newGenPath/home-files"
            '';
          };
        };

        home.file.".local/bin/find".source = "${import ./find.nix { inherit pkgs; }}/bin/find";

        # The user manager is the distro systemd. Nix systemctl (260+) reaches
        # it only through the manager's private socket and reports the session
        # as not running when that socket is unreachable, which makes
        # reloadSystemd skip sd-switch. The host client matches the manager and
        # falls back to the user D-Bus.
        systemd.user.systemctlPath = "/usr/bin/systemctl";

        # Pause trace scans and uploads while storage contention is unresolved.
        services.traces-agent-uploads.enable = false;

        # Agenix configuration
        age.identityPaths = [ "/home/${username}/.ssh/id_ed25519" ];
        age.secrets = builtins.mapAttrs (
          name: value:
          {
            inherit (value) file;
          }
          // (
            if name == "keys/id_github.age" then
              {
                # Deploy GitHub SSH key to ~/.ssh/ with correct permissions
                path = "/home/${username}/.ssh/id_ed25519_github";
                mode = "0600";
              }
            else
              { }
          )
        ) (import ./secrets.nix);

        # Ensure SSH directory exists before agenix tries to deploy secrets
        home.activation.ensureSshDirectory = lib.hm.dag.entryBefore [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/ensure-directory.sh}" "700" "${config.home.homeDirectory}/.ssh"
        '';

        home.activation.authorizeFleetSsh = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/authorize-ssh-keys.sh}" ${authorizedKeysFile} "${config.home.homeDirectory}/.ssh" ${pkgs.openssh}/bin/ssh-keygen
        '';

        # Ensure agenix config directory exists
        home.activation.ensureAgenixDirectory = lib.hm.dag.entryBefore [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/ensure-directory.sh}" "700" "${config.home.homeDirectory}/.config/agenix"
        '';

        # Manually deploy agenix secrets during activation
        # This ensures secrets are deployed even if the agenix activation hook doesn't run properly
        # Source ciphertext is galactica/keys/id_ed25519.age (secrets.nix keys/id_github.age)
        home.activation.deployAgenixSecrets = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../home-manager/activation/deploy-agenix-secret.sh}" \
            "${config.home.homeDirectory}/.ssh/id_ed25519_github" \
            "${builtins.toString ../galactica/keys/id_ed25519.age}" \
            "${config.home.homeDirectory}/.ssh/id_ed25519" \
            "${pkgs.rage}/bin/rage"
        '';

        # Declarative OpenSSH hardening (password/root off; pubkey-only)
        home.activation.hardenSshd = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate-sshd.sh}"
        '';

        # Fish reads feature flags before config.fish. Store the compatibility
        # flag universally so SSH prompts do not wait for terminal query replies.
        home.activation.disableFishTerminalQueries = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./activate-fish-ssh-compat.sh} ${pkgs.fish}/bin/fish
        '';

        programs.home-manager.enable = true;

        # Kyber hosts coordinators, so Herdr and its panes stay outside the
        # host health circuit breaker's freeze domain. Review daemons retain
        # their separate, disposable workload slice.
        home.file.".config/systemd/user/orchestration.slice".source = ./orchestration.slice;
        home.file.".config/systemd/user/herdr.slice".source = ./herdr.slice;
        home.file.".config/systemd/user/roborev.service.d/10-orchestration.conf".source =
          ./orchestration-service.conf;
        systemd.user.services.herdr-server = {
          Unit = {
            Description = "Herdr headless server (coding-agent multiplexer)";
            After = [ "install-npm-globals.service" ];
            # Pane shells and agents live in this unit's cgroup, so restarting it
            # on switch kills every lane. A new herdr binary applies on the next
            # natural server restart instead.
            X-SwitchMethod = "keep-old";
          };
          Service = {
            Type = "simple";
            ExecStart = "${pkgs.llm-agents.herdr}/bin/herdr server";
            Restart = "on-failure";
            RestartSec = "30s";
            Slice = "herdr.slice";
            LimitNOFILE = 65536;
            Environment = [
              "HERDR_ENV=1"
              "SHELL=${config.home.profileDirectory}/bin/bash"
            ];
          };
          Install.WantedBy = [ "default.target" ];
        };

        # GPG agent configuration
        services.gpg-agent = {
          enable = true;
          enableSshSupport = false;
          pinentry.package = pkgs.pinentry-tty;
          defaultCacheTtl = 94608000; # 3 years
          maxCacheTtl = 94608000; # 3 years
        };

        # GPG_TTY is set in fish shell init instead of sessionVariables
        # because it needs to be evaluated dynamically per shell session
        programs.fish.interactiveShellInit = lib.mkAfter ''
          set -gx GPG_TTY (tty)
        '';

        # Enable XDG directories
        xdg.enable = true;

        # IP forwarding for Tailscale exit node
        home.activation.enableIpForwarding = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate-ip-forwarding.sh}"
        '';

        home.activation.enableTcpBbr = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate-tcp-bbr.sh}"
        '';

        home.activation.hardenNetwork = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate-net-hardening.sh}"
        '';

        # Cap dirty page writeback (64 MiB background / 256 MiB ceiling) to
        # prevent multi-gigabyte flush bursts on QLC storage.
        home.activation.configureDirtyFlush = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate-dirty-flush.sh}"
        '';

        # Keep Home Manager services responsive when a disconnected SSH/Herdr
        # session leaves CPU- or I/O-heavy validation processes behind.
        home.activation.prioritizeManagedUserServices = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate-user-service-priority.sh}"
        '';

        # Tailscale configuration
        # Using system-level service only (via installSystemService)
        # User services are disabled by leaving serviceConfig empty
        modules.tailscale = {
          enable = true;
          installSystemService = true;
          manageServeRoutes = true;
          # Auth key will be provided via agenix secret
          # authKeyFile = config.age.secrets."keys/tailscale-auth.age".path;
          # Exit node kept; explicitly disable Tailscale SSH so long-lived Codex
          # tunnels use OpenSSH over Tailscale instead of the Tailscale SSH proxy.
          extraUpArgs = tailscaleUpArgs;
        };
      }
    )
  ];
}
