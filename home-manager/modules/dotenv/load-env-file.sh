# shellcheck shell=sh
# Sourced by bash and zsh; the fish counterpart lives in
# home-manager/programs/fish/functions/_hm_load_env_file.fish. Both only apply
# what print-env-file.sh emits.

# Running the printer costs ~15ms per shell, and agents spawn many `bash -c`.
# Its output is cached in a per-user runtime dir (tmpfs on Linux, never /tmp)
# and reused while the key line matches and the cache is newer than every input.
# The fish loader reads and writes the same cache format.
_hm_env_cache_valid() {
  [ -f "$1" ] || return 1
  IFS= read -r _hm_cached_key <"$1" || return 1
  [ "$_hm_cached_key" = "$2" ] || return 1
  for _hm_src in "$_hm_printer" "${DOTFILES_ENV_FILE:-}" "$HOME/dotfiles/.env" "$HOME/.env" \
    "$HOME/.config/agenix/agents-prd.env" "$HOME/.config/agenix/traces.env"; do
    [ -f "$_hm_src" ] || continue
    [ "$1" -nt "$_hm_src" ] || return 1
  done
  return 0
}

_hm_load_env_file() {
  _hm_printer="${HM_PRINT_ENV_FILE:-$HOME/.config/shell/print-env-file.sh}"

  if [ ! -f "$_hm_printer" ]; then
    unset _hm_printer
    return 0
  fi

  _hm_cache_dir="${XDG_RUNTIME_DIR:-${TMPDIR:-}}"
  _hm_cache=""
  if [ -n "$_hm_cache_dir" ] && [ -d "$_hm_cache_dir" ] && [ -w "$_hm_cache_dir" ]; then
    _hm_cache="${_hm_cache_dir%/}/hm-dotenv.cache"
  fi

  # The printer is a Nix store symlink whose mtime never changes, so bump the
  # version (here and in the fish loader) whenever its output rules change.
  # Existence of each candidate is part of the key: deleting a file leaves
  # nothing newer than the cache, so only the key can notice it.
  _hm_key="#hm-dotenv-v2 $_hm_printer|${DOTFILES_ENV_FILE:-}|"
  for _hm_src in "$HOME/dotfiles/.env" "$HOME/.env" \
    "$HOME/.config/agenix/agents-prd.env" "$HOME/.config/agenix/traces.env"; do
    [ -f "$_hm_src" ] && _hm_key="$_hm_key$_hm_src:"
  done

  if [ -n "$_hm_cache" ] && ! _hm_env_cache_valid "$_hm_cache" "$_hm_key"; then
    _hm_tmp="$(mktemp "$_hm_cache.XXXXXX" 2>/dev/null)" || _hm_tmp=""
    if [ -n "$_hm_tmp" ]; then
      { printf '%s\n' "$_hm_key" && sh "$_hm_printer"; } >"$_hm_tmp"
      mv -f "$_hm_tmp" "$_hm_cache" || rm -f "$_hm_tmp"
    fi
  fi

  if [ -n "$_hm_cache" ] && _hm_env_cache_valid "$_hm_cache" "$_hm_key"; then
    _hm_output="$(tail -n +2 "$_hm_cache")"
  else
    _hm_output="$(sh "$_hm_printer")"
  fi

  while IFS= read -r _hm_assignment; do
    case "$_hm_assignment" in
    *=*) ;;
    *) continue ;;
    esac

    _hm_key="${_hm_assignment%%=*}"
    _hm_value="${_hm_assignment#*=}"
    export "${_hm_key}=${_hm_value}"
  done <<EOF
$_hm_output
EOF

  unset _hm_printer _hm_assignment _hm_key _hm_value _hm_cache_dir _hm_cache \
    _hm_tmp _hm_output _hm_cached_key _hm_src
  return 0
}
