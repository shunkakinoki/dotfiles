{
  lib,
  pkgs,
  ...
}:
let
  inherit (pkgs.stdenv.hostPlatform) isLinux;
in
{
  # Configure keychain for Linux systems
  # macOS uses built-in keychain via UseKeychain SSH option
  programs.bash.profileExtra = lib.mkIf isLinux (
    lib.mkAfter ''
      if [[ $- == *i* ]] && command -v keychain >/dev/null 2>&1; then
        _kc_keys=()
        if [ -f "$HOME/.ssh/id_ed25519" ]; then
          _kc_keys+=("$HOME/.ssh/id_ed25519")
        fi
        _kc_host="''${HOSTNAME:-$(hostname 2>/dev/null || true)}"
        _kc_host="''${_kc_host%%.*}"
        _kc_sh="$HOME/.keychain/''${_kc_host}-sh"
        _kc_sock=""
        if [ -f "$_kc_sh" ]; then
          _kc_sock=$(sed -n 's/^SSH_AUTH_SOCK=\([^;]*\);.*/\1/p' "$_kc_sh" | head -n1)
        fi
        if [ -n "$_kc_sock" ] && [ -S "$_kc_sock" ] && SSH_AUTH_SOCK="$_kc_sock" ssh-add -l >/dev/null 2>&1; then
          export SSH_AUTH_SOCK="$_kc_sock"
          SSH_AGENT_PID=$(sed -n 's/^SSH_AGENT_PID=\([0-9]*\);.*/\1/p' "$_kc_sh" | head -n1)
          export SSH_AGENT_PID
        elif [ "''${#_kc_keys[@]}" -gt 0 ]; then
          eval "$(SHELL=bash keychain --eval --quiet --confirm "''${_kc_keys[@]}" 2>/dev/null || true)"
        fi
        unset _kc_keys _kc_host _kc_sh _kc_sock
      fi
    ''
  );

  programs.fish.loginShellInit = lib.mkIf isLinux (
    lib.mkAfter ''
      # Initialize keychain for SSH key management
      # This automatically starts ssh-agent and loads SSH keys
      if command -v keychain > /dev/null
        # Load keys that exist
        set -l keys

        # Always try to load the default key
        if test -f ~/.ssh/id_ed25519
          set -a keys ~/.ssh/id_ed25519
        end

        # keychain takes ~150ms even when its agent is already up with keys
        # loaded, so reuse the agent it recorded while that agent still answers.
        set -l kc_sh ~/.keychain/$hostname-sh
        set -l kc_sock
        test -f $kc_sh; and set kc_sock (string replace -rf '^SSH_AUTH_SOCK=([^;]+);.*' '$1' <$kc_sh)
        if test -S "$kc_sock"; and SSH_AUTH_SOCK=$kc_sock ssh-add -l >/dev/null 2>&1
          set -eU SSH_AUTH_SOCK SSH_AGENT_PID 2>/dev/null
          set -gx SSH_AUTH_SOCK $kc_sock
          set -gx SSH_AGENT_PID (string replace -rf '^SSH_AGENT_PID=([0-9]+);.*' '$1' <$kc_sh)
        else if test (count $keys) -gt 0
          # Use --quiet to suppress most output, --eval to set environment variables
          # --confirm will skip keys that need a passphrase in non-interactive contexts
          # keychain picks its output syntax from $SHELL, which keeps the parent's
          # value (often bash) when fish is started from another shell or a service.
          # keychain 3.0.4 emits universal (-U) variables, which outlive the agent and
          # leave later shells with a stale socket, so scope them to this session.
          set -eU SSH_AUTH_SOCK SSH_AGENT_PID 2>/dev/null
          eval (env SHELL=fish keychain --eval --quiet --confirm $keys 2>/dev/null | string replace -a -- " -U " " -g "; or true)
        end
      end
    ''
  );
}
