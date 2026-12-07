function _hm_load_env_file --description 'Load environment variables from .env'
  # Parsing lives in home-manager/modules/dotenv/print-env-file.sh so fish, bash
  # and zsh cannot disagree about what a .env line means.
  set -l printer $HM_PRINT_ENV_FILE
  if test -z "$printer"
    set printer $HOME/.config/shell/print-env-file.sh
  end

  if not test -f $printer
    return 0
  end

  # Shares load-env-file.sh's cache: spawning the printer costs ~15ms per shell.
  set -l cache_dir $XDG_RUNTIME_DIR
  test -z "$cache_dir"; and set cache_dir $TMPDIR
  set -l cache
  if test -n "$cache_dir" -a -d "$cache_dir" -a -w "$cache_dir"
    set cache (string trim -r -c / -- $cache_dir)/hm-dotenv.cache
  end

  set -l candidates $HOME/dotfiles/.env $HOME/.env \
    $HOME/.config/agenix/agents-prd.env $HOME/.config/agenix/traces.env
  set -l key "#hm-dotenv-v1 $printer|$DOTFILES_ENV_FILE|"
  for src in $candidates
    test -f $src; and set key "$key$src:"
  end

  set -l lines
  if test -n "$cache"; and test -f $cache
    set lines (string collect <$cache | string split \n)
    set -l cache_mtime (path mtime -- $cache)
    # path mtime has whole-second resolution, so an input written in the same
    # second as the cache counts as newer and forces a refresh.
    if test "$lines[1]" != "$key"
      set lines
    else
      for src in $printer $DOTFILES_ENV_FILE $candidates
        test -f $src; or continue
        if test (path mtime -- $src) -ge $cache_mtime
          set lines
          break
        end
      end
    end
  end

  if set -q lines[1]
    set -e lines[1]
  else
    set lines (sh $printer)
    if test -n "$cache"
      set -l tmp (mktemp $cache.XXXXXX 2>/dev/null)
      and begin
        printf '%s\n' $key $lines >$tmp
        and mv -f $tmp $cache
        or rm -f $tmp
      end
    end
  end

  for assignment in $lines
    set -l parts (string split -m1 '=' -- $assignment)
    if test (count $parts) -eq 2
      set -gx $parts[1] $parts[2]
    end
  end

  return 0
end
