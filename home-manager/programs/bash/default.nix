{
  config,
  pkgs,
  ...
}:
{
  home.packages = with pkgs; [
    bash-language-server
  ];

  home.file.".bash_env".source = ./bash_env.sh;

  home.sessionVariables = {
    BASH_ENV = "$HOME/.bash_env";
  };

  programs.bash = {
    enable = true;
    enableCompletion = true;

    historySize = -1;
    historyFileSize = -1;
    historyControl = [
      "ignoredups"
      "ignorespace"
    ];
    historyIgnore = [
      "ls"
      "cd"
      "exit"
      "*API_KEY=*"
      "*SECRET=*"
      "*TOKEN=*"
      "*PASSWORD=*"
      "*doppler secrets*"
      "*sk-or-v1-*"
      "*sk-ant-*"
      "*dp.st.*"
      "*dp.pt.*"
      "*dp.ct.*"
      "*dp.sa.*"
      "*Authorization: Bearer*"
    ];

    sessionVariables = {
      FOUNDRY_DISABLE_NIGHTLY_WARNING = "1";

      # Go configuration
      GOPATH = "$HOME/go";

      # FNM (Fast Node Manager) configuration
      FNM_DIR =
        if pkgs.stdenv.hostPlatform.isDarwin then
          "$HOME/Library/Application Support/fnm"
        else
          "$HOME/.local/share/fnm";
      FNM_COREPACK_ENABLED = "false";
      FNM_ARCH = if pkgs.stdenv.hostPlatform.isAarch64 then "arm64" else "x64";
      FNM_RESOLVE_ENGINES = "false";
      FNM_LOGLEVEL = "info";
      FNM_NODE_DIST_MIRROR = "https://nodejs.org/dist";
      FNM_VERSION_FILE_STRATEGY = "local";
    };

    shellAliases = {
      copy = "clipboard-copy";
      g = "git";
      paste = "clipboard-paste";
      rm = if pkgs.stdenv.hostPlatform.isDarwin then "trash" else "gomi";
    };

    bashrcExtra = ''
      # Non-login shells (e.g. `ssh host cmd`) read only .bashrc, never .profile, so load
      # session variables here first; .env and the PATH exports below keep login-shell precedence.
      . "${config.home.sessionVariablesPackage}/etc/profile.d/hm-session-vars.sh"

      # Allow aliases defined in the managed bashrc to expand in non-interactive shells.
      shopt -s expand_aliases

      gco() {
        if command -v fish >/dev/null 2>&1; then
          fish -c '_gco_function $argv' -- "$@"
        else
          echo "gco: fish is required to run _gco_function" >&2
          return 127
        fi
      }

      if [ -f "$HOME/.config/shell/load-env-file.sh" ]; then
          . "$HOME/.config/shell/load-env-file.sh"
          _hm_load_env_file
      fi

      # Set XDG_RUNTIME_DIR on Linux for consistent socket paths (e.g., zellij)
      if [ "${pkgs.stdenv.hostPlatform.uname.system}" = "Linux" ]; then
          export XDG_RUNTIME_DIR="/run/user/$UID"

          # OpenSSL for cargo builds (rust crates like openssl-sys)
          export PKG_CONFIG_PATH="${pkgs.openssl.dev}/lib/pkgconfig''${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
          export OPENSSL_DIR="${pkgs.openssl.dev}"
          export OPENSSL_LIB_DIR="${pkgs.openssl.out}/lib"
          export OPENSSL_INCLUDE_DIR="${pkgs.openssl.dev}/include"

          # ICU for CGo builds (e.g. go-icu-regex)
          export PKG_CONFIG_PATH="${pkgs.icu.dev}/lib/pkgconfig''${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
          export CGO_CFLAGS="-I${pkgs.icu.dev}/include''${CGO_CFLAGS:+ $CGO_CFLAGS}"
          export CGO_CXXFLAGS="-I${pkgs.icu.dev}/include''${CGO_CXXFLAGS:+ $CGO_CXXFLAGS}"
          export CGO_LDFLAGS="-L${pkgs.icu.out}/lib''${CGO_LDFLAGS:+ $CGO_LDFLAGS}"
      fi

      # Go configuration
      export GOPATH="$HOME/go"

      # `brew shellenv` written out: it forks on every startup to print constants.
      if [ -f /opt/homebrew/bin/brew ]; then
          export HOMEBREW_PREFIX="/opt/homebrew"
          export HOMEBREW_CELLAR="/opt/homebrew/Cellar"
          export HOMEBREW_REPOSITORY="/opt/homebrew"
          export PATH="/opt/homebrew/bin:/opt/homebrew/sbin''${PATH+:$PATH}"
          [ -z "''${MANPATH-}" ] || export MANPATH=":''${MANPATH#:}"
          export INFOPATH="/opt/homebrew/share/info:''${INFOPATH:-}"
      fi

      # Last line = highest priority (each export prepends, so last ends up at front of PATH)
      export PATH="$PATH:$HOME/go/bin"
      export PATH="/nix/var/nix/profiles/default/bin:$PATH"
      export PATH="$HOME/.nix-profile/bin:$PATH"
      export PATH="$HOME/.local/bin:$PATH"
      export PATH="$HOME/.cargo/bin:$PATH"
      export PATH="$HOME/.local/scripts:$PATH"
      export PATH="/opt/homebrew/opt/postgresql@18/bin:$PATH"
      export PATH="/opt/homebrew/bin:$PATH"
      export PATH="$HOME/.bun/install/global/node_modules/.bin:$PATH"
      # Last prepend wins: T3 only offers in-app provider updates when the CLI
      # resolves through ~/.bun/bin, not through the global node_modules/.bin.
      export PATH="$HOME/.bun/bin:$PATH"

      # `wt config shell init` costs ~10ms; its output only changes with the binary.
      # The cache carries the binary's mtime, so comparing them needs no `stat` fork.
      if _wt_bin="$(type -P wt)"; then
        _wt_cache="$HOME/.cache/bash/wt-init.bash"
        if [ ! -s "$_wt_cache" ] || [ "$_wt_bin" -nt "$_wt_cache" ] || [ "$_wt_bin" -ot "$_wt_cache" ]; then
          mkdir -p "$HOME/.cache/bash"
          if wt config shell init bash >"$_wt_cache.$$" && touch -r "$_wt_bin" "$_wt_cache.$$"; then
            mv -f "$_wt_cache.$$" "$_wt_cache"
          else
            rm -f "$_wt_cache.$$"
          fi
        fi
        [ -s "$_wt_cache" ] && . "$_wt_cache"
      fi
      unset _wt_bin _wt_cache
    '';

    profileExtra = ''
      # Local binaries should be present even before login shells source .bashrc.
      export PATH="$HOME/.bun/bin:$HOME/.bun/install/global/node_modules/.bin:$HOME/.cargo/bin:$HOME/.local/bin:$PATH"

      # Nix
      if [ -e ~/.nix-profile/etc/profile.d/nix.sh ]; then
        . ~/.nix-profile/etc/profile.d/nix.sh
      fi

      # Nix daemon
      if [ -e '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
        . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
      fi

      # OpenSSL for cargo builds on Linux (available in login shells)
      if [ "${pkgs.stdenv.hostPlatform.uname.system}" = "Linux" ]; then
          export XDG_RUNTIME_DIR="/run/user/''${UID:-$(id -u)}"
          export PKG_CONFIG_PATH="${pkgs.openssl.dev}/lib/pkgconfig''${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
          export OPENSSL_DIR="${pkgs.openssl.dev}"
          export OPENSSL_LIB_DIR="${pkgs.openssl.out}/lib"
          export OPENSSL_INCLUDE_DIR="${pkgs.openssl.dev}/include"

          # ICU for CGo builds (e.g. go-icu-regex)
          export PKG_CONFIG_PATH="${pkgs.icu.dev}/lib/pkgconfig''${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
          export CGO_CFLAGS="-I${pkgs.icu.dev}/include''${CGO_CFLAGS:+ $CGO_CFLAGS}"
          export CGO_CXXFLAGS="-I${pkgs.icu.dev}/include''${CGO_CXXFLAGS:+ $CGO_CXXFLAGS}"
          export CGO_LDFLAGS="-L${pkgs.icu.out}/lib''${CGO_LDFLAGS:+ $CGO_LDFLAGS}"
      fi
    '';
  };
}
