{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  # Fleet hosts only upload their own records; pulling every other host's
  # multi-GB thread store filled matic's disk past the lane admission floor.
  uploadOnly = inputs.host.isKyber || inputs.host.isMatic;
  # Headless Kamino workers and Beskar run automated agent and cron shells
  # continuously; recording every command and thread there grows multi-GB local
  # SQLite DBs.
  enabled = uploadOnly || !(inputs.host.isKamino || inputs.host.isBeskar);
  # Threads (agent session capture/resume) shipped in 18.24; sync.mode =
  # "upload" shipped in 18.26 (atuinsh/atuin#4850). Older builds ignore or
  # reject the key and keep full two-way sync.
  minVersion = "18.26.0";
  loginSecret = ../../../named-hosts/atuin/login.age;
  hookClient = pkgs.writeShellScriptBin "atuin" (
    lib.replaceStrings
      [ "@atuin@" "@timeout@" ]
      [ "${pkgs.atuin}/bin/atuin" "${pkgs.coreutils}/bin/timeout" ]
      (builtins.readFile ./hook-client.sh)
  );
  boundedAtuin = pkgs.symlinkJoin {
    name = "atuin-${pkgs.atuin.version}";
    paths = [
      hookClient
      pkgs.atuin
    ];
    passthru.version = pkgs.atuin.version;
    meta = pkgs.atuin.meta;
  };
  pruneForeign = pkgs.writeShellApplication {
    name = "atuin-prune-foreign";
    runtimeInputs = with pkgs; [
      atuin
      sqlite
      procps
      gawk
      gnused
      coreutils
    ];
    text = builtins.readFile ./prune-foreign.sh;
  };
  # `atuin init` output depends on the build and settings (threads add key
  # bindings), so render it once with the generated config instead of spawning
  # atuin through its wrapper in every shell.
  init =
    shell:
    pkgs.runCommand "atuin-init-${shell}"
      {
        nativeBuildInputs = [ pkgs.writableTmpDirAsHomeHook ];
        ATUIN_CONFIG_DIR = "atuin-config";
      }
      ''
        export ATUIN_CONFIG_DIR="$TMPDIR/$ATUIN_CONFIG_DIR"
        mkdir -p "$ATUIN_CONFIG_DIR"
        ln -s ${
          (pkgs.formats.toml { }).generate "atuin-init-config.toml" config.programs.atuin.settings
        } "$ATUIN_CONFIG_DIR/config.toml"
        ${lib.getExe config.programs.atuin.package} init ${shell} ${lib.escapeShellArgs config.programs.atuin.flags} >$out
      '';
in
lib.mkIf enabled {
  assertions = [
    {
      assertion = lib.versionAtLeast pkgs.atuin.version minVersion;
      message = "atuin ${pkgs.atuin.version} < ${minVersion}: threads capture and sync.mode=upload need a newer nixpkgs.";
    }
  ];

  home.activation.atuinLogin = lib.mkIf (builtins.pathExists loginSecret) (
    lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${../../activation/atuin-login.sh}" \
        "${loginSecret}" \
        "${config.home.homeDirectory}/.ssh/id_ed25519" \
        "${pkgs.rage}/bin/rage" \
        "${pkgs.atuin}/bin/atuin" \
        "${pkgs.coreutils}/bin/timeout" \
        "${pkgs.openssh}/bin/ssh-keygen" \
        "shunkakinoki" \
        "${config.home.homeDirectory}/.local/share/atuin"
    ''
  );

  # Same guards as Home Manager's integration.
  programs.bash.initExtra = ''
    if [[ :$SHELLOPTS: =~ :(vi|emacs): ]]; then
      source "${pkgs.bash-preexec}/share/bash/bash-preexec.sh"
      source ${init "bash"}
    fi
  '';

  programs.zsh.initContent = ''
    if [[ $options[zle] = on ]]; then
      source ${init "zsh"}
    fi
  '';

  programs.atuin = {
    enable = true;
    package = boundedAtuin;
    enableBashIntegration = false;
    # Home Manager already prerenders the fish integration.
    enableFishIntegration = true;
    enableZshIntegration = false;
    # Threads are captured by the daemon, which also takes over syncing.
    daemon.enable = true;
    settings = {
      auto_sync = !uploadOnly;
      sync_frequency = "3m";
      sync_address = "https://api.atuin.sh";
      search_mode = "fuzzy";
      filter_mode = "global";
      secrets_filter = true;
      history_filter = [
        "sk-or-v1-[0-9a-fA-F]{16,}"
        "dp\\.(st|pt|ct|sa|audit|cli)\\."
        "(^|[[:space:]])doppler[[:space:]].*secrets"
        "(API_KEY|TOKEN|SECRET|PASSWORD)=[^[:space:]]+"
        "Authorization:[[:space:]]*Bearer[[:space:]]+[^[:space:]]+"
      ];
      # Applying multi-million-record thread syncs runs queries for 15s+ on a
      # large history.db; the 2s default aborts sync with "pool timed out".
      local_timeout = 120;
      sync = {
        records = true;
        mode = lib.mkIf uploadOnly "upload";
      };
      threads = {
        # With tens of thousands of OpenCode sessions, capture that stalls on its
        # sidecar pool (atuinsh/atuin#4917) leaves a half-read query open on
        # OpenCode's database, so its write-ahead log can never be checkpointed.
        capture = !inputs.host.isKyber;
        capture_tools = true;
      };
    };
  };

  systemd.user.services.atuin-push = lib.mkIf uploadOnly {
    Unit = {
      Description = "Push this host's atuin records (one-way)";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.atuin}/bin/atuin store push";
    };
  };

  systemd.user.timers.atuin-push = lib.mkIf uploadOnly {
    Unit.Description = "Periodic one-way atuin push";
    # A wall-clock schedule re-arms after the user manager restarts;
    # OnUnitActiveSec has no last run to count from and stays `elapsed`.
    Timer = {
      OnBootSec = "2min";
      OnCalendar = "*:0/3";
      Persistent = true;
      Unit = "atuin-push.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };

  systemd.user.services.atuin-prune-foreign = lib.mkIf uploadOnly {
    Unit.Description = "Drop other hosts' records from the local atuin store";
    Service = {
      Type = "oneshot";
      ExecStart = "${pruneForeign}/bin/atuin-prune-foreign";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  };

  systemd.user.timers.atuin-prune-foreign = lib.mkIf uploadOnly {
    Unit.Description = "Daily atuin foreign-record prune";
    Timer = {
      OnBootSec = "15min";
      OnCalendar = "daily";
      RandomizedDelaySec = "1h";
      Persistent = true;
      Unit = "atuin-prune-foreign.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
