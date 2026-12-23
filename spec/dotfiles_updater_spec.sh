#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'dotfiles-updater/update.sh'
SCRIPT="$PWD/home-manager/services/dotfiles-updater/update.sh"
MODULE="$PWD/home-manager/services/dotfiles-updater/default.nix"

Describe 'script properties'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End

It 'changes to ~/dotfiles directory'
When run bash -c "grep 'cd ~/dotfiles' '$SCRIPT'"
The output should include 'cd ~/dotfiles'
End
End

Describe 'service host identity'
It 'passes the canonical named host to automatic updates'
When run bash -c "grep 'HOST=\${canonicalHost}' '$MODULE'"
The output should include 'HOST=${canonicalHost}'
End

It 'derives the canonical host from named-host flags'
When run bash -c "grep -E 'inputs.host.is(Kyber|Matic)' '$MODULE'"
The output should include 'inputs.host.isKyber'
The output should include 'inputs.host.isMatic'
End
End

Describe 'switch serialization'
It 'skips the run while make switch holds the shared lock'
When run bash -c "grep 'ExecStart' '$MODULE'"
The output should include 'flock -n -E 0 %t/dotfiles-switch.lock'
End
End

Describe 'branch detection'
It 'checks current branch name'
When run bash -c "grep 'rev-parse --abbrev-ref HEAD' '$SCRIPT'"
The output should include 'rev-parse --abbrev-ref HEAD'
End

It 'reports deployment blockage when not on main'
When run bash -c "grep 'not main' '$SCRIPT'"
The output should include 'not main'
End

It 'fails instead of reporting a skipped deployment as success'
When run bash -c "grep -A 1 'not main' '$SCRIPT'"
The output should include 'exit 1'
End
End

Describe 'git operations'
It 'fetches from origin main'
When run bash -c "grep 'git fetch origin main' '$SCRIPT'"
The output should include 'git fetch origin main'
End

It 'fast-forwards to the verified remote commit'
When run bash -c "grep 'git merge --ff-only \"\$REMOTE_COMMIT\"' '$SCRIPT'"
The output should include 'git merge --ff-only "$REMOTE_COMMIT"'
End
End

Describe 'change detection'
It 'stores current commit before fetching'
When run bash -c "grep 'CURRENT_COMMIT=\$(git rev-parse HEAD)' '$SCRIPT'"
# shellcheck disable=SC2016
The output should include 'CURRENT_COMMIT=$(git rev-parse HEAD)'
End

It 'gets remote commit after fetching'
When run bash -c "grep 'REMOTE_COMMIT=\$(git rev-parse origin/main)' '$SCRIPT'"
# shellcheck disable=SC2016
The output should include 'REMOTE_COMMIT=$(git rev-parse origin/main)'
End

It 'compares the last installed commit to detect changes'
When run bash -c "grep 'INSTALLED_COMMIT.*=.*REMOTE_COMMIT' '$SCRIPT'"
The output should include 'INSTALLED_COMMIT'
The output should include 'REMOTE_COMMIT'
End

It 'skips build when no changes detected'
When run bash -c "grep 'No changes detected' '$SCRIPT'"
The output should include 'No changes detected'
End

It 'logs when changes are detected'
When run bash -c "grep 'Changes detected' '$SCRIPT'"
The output should include 'Changes detected'
End
End

Describe 'installation'
It 'installs the already selected checkout without bootstrap fetching again'
When run bash -c "grep '^make install' '$SCRIPT'"
The output should include 'make install'
End
End

Describe 'service PATH'
It 'provides grep to install.sh'
When run bash -c "grep 'pkgs.gnugrep' '$MODULE'"
The output should include 'pkgs.gnugrep'
End

It 'gives the Darwin agent the Nix daemon client and system tools'
When run bash -c "sed -n '/launchd.agents.dotfiles-updater/,/StartInterval/p' '$MODULE'"
The output should include ':/nix/var/nix/profiles/default/bin:'
The output should include ':/usr/bin:/bin:/usr/sbin:/sbin'
The output should include 'AUTOMATED_UPDATE = "true";'
The output should include 'EnvironmentVariables = {'
End
End

Describe 'failed install retry'
setup() {
  WORK=$(mktemp -d)
  export HOME="$WORK/home"
  export XDG_STATE_HOME="$WORK/state"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0
  export DOTFILES_SKIP_SIG_VERIFY_FOR_TESTS=1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  mkdir -p "$HOME" "$WORK/src" "$WORK/stub"
  # The EXIT trap starts timers; keep it off the host's systemd user manager.
  printf '#!/usr/bin/env bash\nexit 0\n' >"$WORK/stub/systemctl"
  printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 300000000 70000000 80%% /"\n' >"$WORK/stub/df"
  chmod +x "$WORK/stub/systemctl" "$WORK/stub/df"
  export PATH="$WORK/stub:$PATH"
  git -C "$WORK/src" init -q -b main
  mkdir -p "$WORK/src/home-manager/activation"
  printf '#!/usr/bin/env bash\nexit "${MOCK_HOST_GUARD_RESULT:-0}"\n' >"$WORK/src/home-manager/activation/check-host-identity.sh"
  cat >"$WORK/src/install.sh" <<'INSTALL'
#!/usr/bin/env bash
[ -f "$HOME/install-fails" ] && exit 1
touch "$HOME/installed"
INSTALL
  chmod +x "$WORK/src/install.sh"
  printf '.PHONY: install dotagents-switch-sync\ninstall:\n\t@./install.sh\ndotagents-switch-sync:\n\t@:\n' >"$WORK/src/Makefile"
  mkdir -p "$WORK/src/generated/hooks/moshi/claude"
  printf '{"command":"moshi-hook claude-hook"}\n' >"$WORK/src/generated/hooks/moshi/claude/settings.json"
  git -C "$WORK/src" add install.sh Makefile generated home-manager
  git -C "$WORK/src" commit -q -m base
  git clone -q "$WORK/src" "$HOME/dotfiles" 2>/dev/null
  git -C "$WORK/src" commit -q --allow-empty -m update
}

cleanup() {
  rm -rf "$WORK"
}

Before 'setup'
After 'cleanup'

checkout_head() { git -C "$HOME/dotfiles" rev-parse HEAD; }

It 'stops before checkout or service work when host identity is refused'
BEFORE_REFUSAL=$(git -C "$HOME/dotfiles" rev-parse HEAD)
When run env MOCK_HOST_GUARD_RESULT=55 HOST=kyber bash "$SCRIPT"
The status should eq 55
The output should eq ''
The file "$HOME/installed" should not be exist
The result of function checkout_head should eq "$BEFORE_REFUSAL"
End

It 'retries the install on the next run after install.sh fails'
touch "$HOME/install-fails"
When run bash -c "bash '$SCRIPT' >/dev/null 2>&1; rm -f '$HOME/install-fails'; bash '$SCRIPT' 2>/dev/null && test -f '$HOME/installed' && echo retried"
The output should include 'Changes detected'
The output should include 'retried'
End

It 'starts enabled timers even when the install fails'
touch "$HOME/install-fails"
mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\ncase "$*" in *list-unit-files*) echo "disk-cleanup.timer enabled enabled" ;; *start*) echo "$*" >"$HOME/started" ;; esac\n' >"$WORK/bin/systemctl"
chmod +x "$WORK/bin/systemctl"
When run bash -c "PATH='$WORK/bin':\$PATH bash '$SCRIPT' >/dev/null 2>&1; cat '$HOME/started'"
The output should eq '--user start -- disk-cleanup.timer'
End

It 'retries enabled timers on runs with no changes'
mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\ncase "$*" in *list-unit-files*) echo "disk-cleanup.timer enabled enabled" ;; *start*) echo "$*" >>"$HOME/started" ;; esac\n' >"$WORK/bin/systemctl"
chmod +x "$WORK/bin/systemctl"
When run bash -c "export PATH='$WORK/bin':\$PATH; bash '$SCRIPT' >/dev/null 2>&1; bash '$SCRIPT' 2>/dev/null; wc -l <'$HOME/started' | tr -d ' '"
The output should include 'No changes detected'
The output should end with '2'
End

It 'skips the install once the fetched commit was installed'
When run bash -c "bash '$SCRIPT' >/dev/null 2>&1 && bash '$SCRIPT' 2>/dev/null"
The output should include 'No changes detected'
End

It 'updates cliproxy images on kyber in the 18:00 UTC run even when nothing changed'
mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$WORK/bin/docker"
printf '#!/usr/bin/env bash\necho "make $*"\nexit 1\n' >"$WORK/bin/make"
printf '#!/usr/bin/env bash\necho 18\n' >"$WORK/bin/date"
chmod +x "$WORK/bin/docker" "$WORK/bin/make" "$WORK/bin/date"
When run bash -c "bash '$SCRIPT' >/dev/null 2>&1; PATH='$WORK/bin':\$PATH HOST=kyber bash '$SCRIPT'"
The output should include 'make cliproxy-update'
The output should include 'No changes detected'
The error should include 'cliproxy-update failed'
End

It 'updates cliproxy images on beskar in the 18:00 UTC run even when nothing changed'
mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$WORK/bin/docker"
printf '#!/usr/bin/env bash\necho "make $*"\nexit 1\n' >"$WORK/bin/make"
printf '#!/usr/bin/env bash\necho 18\n' >"$WORK/bin/date"
chmod +x "$WORK/bin/docker" "$WORK/bin/make" "$WORK/bin/date"
When run bash -c "bash '$SCRIPT' >/dev/null 2>&1; PATH='$WORK/bin':\$PATH HOST=beskar bash '$SCRIPT'"
The output should include 'make cliproxy-update'
The output should include 'No changes detected'
The error should include 'cliproxy-update failed'
End

It 'leaves the cliproxy container running outside the 18:00 UTC run'
mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$WORK/bin/docker"
printf '#!/usr/bin/env bash\necho "make $*"\n' >"$WORK/bin/make"
printf '#!/usr/bin/env bash\necho 15\n' >"$WORK/bin/date"
chmod +x "$WORK/bin/docker" "$WORK/bin/make" "$WORK/bin/date"
When run bash -c "bash '$SCRIPT' >/dev/null 2>&1; PATH='$WORK/bin':\$PATH HOST=kyber bash '$SCRIPT' 2>/dev/null"
The output should not include 'cliproxy-update'
The output should include 'No changes detected'
End

It 'does not advance the installed marker when dotagents sync fails'
mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\nif [ "$1" = install ]; then exec ./install.sh; fi\necho "dotagents-switch-sync failed" >&2\nexit 1\n' >"$WORK/bin/make"
chmod +x "$WORK/bin/make"
When run bash -c "PATH='$WORK/bin':\$PATH HOST=galactica bash '$SCRIPT'"
The status should be failure
The output should include 'Changes detected'
The error should include 'dotagents-switch-sync failed'
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End

It 'leaves cliproxy images alone on other hosts'
mkdir -p "$WORK/bin"
printf '#!/usr/bin/env bash\necho "make $*"\n' >"$WORK/bin/make"
chmod +x "$WORK/bin/make"
When run bash -c "PATH='$WORK/bin':\$PATH HOST=galactica bash '$SCRIPT' 2>/dev/null"
The output should not include 'cliproxy-update'
End

It 'preserves a feature branch and reports failure'
git -C "$HOME/dotfiles" switch -q -c feature
When run bash "$SCRIPT"
The status should be failure
The error should include 'not main'
The file "$HOME/installed" should not be exist
End

It 'stashes tracked edits so updates keep pulling origin/main'
printf '\nedited\n' >>"$HOME/dotfiles/install.sh"
When run bash -c "bash '$SCRIPT' 2>/dev/null && git -C '$HOME/dotfiles' stash show -p stash@{0}"
The status should be success
The output should include 'Stashing uncommitted deployment checkout changes'
The output should include 'Changes detected'
The output should include '+edited'
The contents of file "$HOME/dotfiles/install.sh" should not include 'edited'
The file "$HOME/installed" should be exist
End

It 'restores host-regenerated Moshi adapters and installs'
MOSHI="$HOME/dotfiles/generated/hooks/moshi/claude/settings.json"
printf '{"command":"/nix/store/x-moshi-hook/bin/moshi-hook claude-hook"}\n' >"$MOSHI"
git -C "$HOME/dotfiles" add "$MOSHI"
mkdir -p "$HOME/dotfiles/generated/hooks/moshi/new"
printf '{}\n' >"$HOME/dotfiles/generated/hooks/moshi/new/hooks.json"
git -C "$HOME/dotfiles" add generated/hooks/moshi/new
When run bash -c "bash '$SCRIPT' 2>/dev/null"
The status should be success
The output should include 'Restoring host-regenerated Moshi adapters'
The output should include 'Changes detected'
The contents of file "$MOSHI" should equal '{"command":"moshi-hook claude-hook"}'
The file "$HOME/dotfiles/generated/hooks/moshi/new/hooks.json" should not be exist
The file "$HOME/installed" should be exist
End

It 'stashes mixed Moshi and other tracked edits together and installs'
printf 'drift\n' >>"$HOME/dotfiles/generated/hooks/moshi/claude/settings.json"
printf '\nedited\n' >>"$HOME/dotfiles/install.sh"
When run bash -c "bash '$SCRIPT' 2>/dev/null && git -C '$HOME/dotfiles' stash show -p stash@{0}"
The status should be success
The output should not include 'Restoring host-regenerated Moshi adapters'
The output should include 'Stashing uncommitted deployment checkout changes'
The output should include '+edited'
The output should include '+drift'
The contents of file "$HOME/dotfiles/install.sh" should not include 'edited'
The file "$HOME/installed" should be exist
End

It 'stashes staged edits so updates keep pulling origin/main'
printf '\nstaged\n' >>"$HOME/dotfiles/install.sh"
git -C "$HOME/dotfiles" add install.sh
When run bash -c "bash '$SCRIPT' 2>/dev/null && git -C '$HOME/dotfiles' stash show -p stash@{0}"
The status should be success
The output should include 'Stashing uncommitted deployment checkout changes'
The output should include 'Changes detected'
The output should include '+staged'
The contents of file "$HOME/dotfiles/install.sh" should not include 'staged'
The file "$HOME/installed" should be exist
End

It 'refuses unpublished commits on main'
git -C "$HOME/dotfiles" commit -q --allow-empty -m unpublished
When run bash "$SCRIPT"
The status should be failure
The error should include 'unpublished or divergent commits'
The file "$HOME/installed" should not be exist
End

It 'does not mark a checkout changed during installation as installed'
printf '\ngit commit -q --allow-empty -m moved\n' >>"$WORK/src/install.sh"
git -C "$WORK/src" add install.sh
git -C "$WORK/src" commit -q -m change-installer
When run bash "$SCRIPT"
The status should be failure
The output should include 'Changes detected'
The error should include 'Checkout changed during installation'
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End

Describe 'automated Kamino disk headroom'
It 'defers a local activation build below the required headroom without advancing the marker'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 350000000 55000000 88%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/nix" <<'NIX'
#!/usr/bin/env bash
expected='--offline --extra-experimental-features nix-command flakes path-info --recursive --impure --no-update-lock-file .#homeConfigurations.kamino4.activationPackage'
if [[ "$*" != "$expected" ]]; then
  echo "unexpected nix arguments: $*" >&2
  exit 2
fi
exit 1
NIX
printf '#!/usr/bin/env bash\nif [ "$1" = install ]; then touch "$HOME/install-called"; fi\n' >"$WORK/stub/make"
chmod +x "$WORK/stub/df" "$WORK/stub/nix"
chmod +x "$WORK/stub/make"
cat >"$WORK/retry.sh" <<'RETRY'
#!/usr/bin/env bash
set -euo pipefail
script_path=$1
workspace=$2
export PATH="$workspace/stub:$PATH"
export AUTOMATED_UPDATE=true HOST=kamino4
bash "$script_path" >"$workspace/deferred.log" 2>&1
test ! -f "$XDG_STATE_HOME/dotfiles-updater/installed-commit"
test ! -f "$HOME/install-called"
expected_commit=$(git -C "$HOME/dotfiles" rev-parse HEAD)
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 300000000 70000000 80%% /"\n' >"$workspace/stub/df"
bash "$script_path" >"$workspace/retried.log" 2>&1
test "$(cat "$XDG_STATE_HOME/dotfiles-updater/installed-commit")" = "$expected_commit"
cat "$workspace/deferred.log" "$workspace/retried.log"
echo retried-same-commit
RETRY
chmod +x "$WORK/retry.sh"
When run bash "$WORK/retry.sh" "$SCRIPT" "$WORK"
The status should be success
The output should include 'Deferring automated Kamino install'
The output should include 'Changes detected'
The output should include 'retried-same-commit'
End

It 'defers below the executor reserve without querying or installing Nix paths'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 360000000 40000000 90%% /"\n' >"$WORK/stub/df"
printf '#!/usr/bin/env bash\ntouch "$HOME/nix-called"\nexit 0\n' >"$WORK/stub/nix"
printf '#!/usr/bin/env bash\nif [ "$1" = install ]; then touch "$HOME/install-called"; fi\n' >"$WORK/stub/make"
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kamino4 bash "$SCRIPT"
The status should be success
The output should include 'Changes detected'
The error should include 'From '
The error should include '38 GiB free is below the 42 GiB executor reserve'
The file "$HOME/nix-called" should not be exist
The file "$HOME/install-called" should not be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End

It 'applies a store-resident activation with local Nix builds disabled below the build threshold'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 350000000 55000000 88%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/nix" <<'NIX'
#!/usr/bin/env bash
expected='--offline --extra-experimental-features nix-command flakes path-info --recursive --impure --no-update-lock-file .#homeConfigurations.kamino4.activationPackage'
if [[ "$*" != "$expected" ]]; then
  echo "unexpected nix arguments: $*" >&2
  exit 2
fi
NIX
cat >"$WORK/stub/make" <<'MAKE'
#!/usr/bin/env bash
if [ "$1" = install ]; then
  last_config_line=${NIX_CONFIG##*$'\n'}
  if [[ "$NIX_CONFIG" != *"trusted-users = root"* || "$last_config_line" != "max-jobs = 0" ]]; then
    echo "expected cache-only build setting" >&2
    exit 1
  fi
  touch "$HOME/installed"
fi
MAKE
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kamino4 NIX_CONFIG="$(printf 'trusted-users = root\nmax-jobs = 8')" bash "$SCRIPT"
The status should be success
The output should include 'Changes detected'
The output should include 'Applying the store-resident Kamino activation with local Nix builds disabled'
The error should include 'From '
The file "$HOME/installed" should be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should be exist
End

It 'builds a small activation delta with capped jobs below the build threshold'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 350000000 55000000 88%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/nix" <<'NIX'
#!/usr/bin/env bash
case "$*" in
*path-info*) exit 1 ;;
*'build --dry-run --no-link --impure --no-update-lock-file .#homeConfigurations.kamino4.activationPackage') cat >&2 <<'PLAN'
these 1 derivations will be built:
  /nix/store/aaaa-unit.service.drv
these 20 paths will be fetched (5.7 MiB download, 20.0 MiB unpacked):
  /nix/store/cccc-dep
PLAN
  ;;
*'derivation show /nix/store/'*) echo '{"/nix/store/aaaa-unit.service.drv":{"name":"unit.service","env":{"text":"x"}}}' ;;
*) echo "unexpected nix arguments: $*" >&2; exit 2 ;;
esac
NIX
cat >"$WORK/stub/make" <<'MAKE'
#!/usr/bin/env bash
if [ "$1" = install ]; then
  printf '%s\n' "${NIX_CONFIG:-}" >"$HOME/make-nix-config"
fi
MAKE
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kamino4 bash "$SCRIPT"
The status should be success
The error should be present
The output should include 'Building the small Kamino activation delta'
The contents of file "$HOME/make-nix-config" should include 'max-jobs = 1'
The contents of file "$HOME/make-nix-config" should include 'cores = 2'
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should be exist
End

It 'defers a delta that compiles Rust below the build threshold'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 350000000 55000000 88%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/nix" <<'NIX'
#!/usr/bin/env bash
case "$*" in
*path-info*) exit 1 ;;
*'build --dry-run --no-link --impure --no-update-lock-file .#homeConfigurations.kamino4.activationPackage') cat >&2 <<'PLAN'
these 1 derivations will be built:
  /nix/store/aaaa-unit.service.drv
these 20 paths will be fetched (5.7 MiB download, 20.0 MiB unpacked):
  /nix/store/cccc-dep
PLAN
  ;;
*'derivation show /nix/store/'*) echo '{"/nix/store/aaaa-tool.drv":{"name":"tool","env":{"cargoDeps":"/nix/store/bbbb-vendor"}}}' ;;
*) echo "unexpected nix arguments: $*" >&2; exit 2 ;;
esac
NIX
cat >"$WORK/stub/make" <<'MAKE'
#!/usr/bin/env bash
if [ "$1" = install ]; then
  printf '%s\n' "${NIX_CONFIG:-}" >"$HOME/make-nix-config"
fi
MAKE
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kamino4 bash "$SCRIPT"
The status should be success
The error should be present
The output should include 'Changes detected'
The error should include 'Deferring automated Kamino install'
The file "$HOME/make-nix-config" should not be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End

It 'defers a delta with a large download below the build threshold'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 350000000 55000000 88%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/nix" <<'NIX'
#!/usr/bin/env bash
case "$*" in
*path-info*) exit 1 ;;
*'build --dry-run --no-link --impure --no-update-lock-file .#homeConfigurations.kamino4.activationPackage') cat >&2 <<'PLAN'
these 1 derivations will be built:
  /nix/store/aaaa-unit.service.drv
these 20 paths will be fetched (900.0 MiB download, 3.1 GiB unpacked):
  /nix/store/cccc-dep
PLAN
  ;;
*'derivation show /nix/store/'*) echo '{"/nix/store/aaaa-unit.service.drv":{"name":"unit.service","env":{"text":"x"}}}' ;;
*) echo "unexpected nix arguments: $*" >&2; exit 2 ;;
esac
NIX
cat >"$WORK/stub/make" <<'MAKE'
#!/usr/bin/env bash
if [ "$1" = install ]; then
  printf '%s\n' "${NIX_CONFIG:-}" >"$HOME/make-nix-config"
fi
MAKE
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kamino4 bash "$SCRIPT"
The status should be success
The error should be present
The output should include 'Changes detected'
The error should include 'Deferring automated Kamino install'
The file "$HOME/make-nix-config" should not be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End

It 'defers when the size of the delta cannot be read'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 350000000 55000000 88%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/nix" <<'NIX'
#!/usr/bin/env bash
case "$*" in
*path-info*) exit 1 ;;
*'build --dry-run --no-link --impure --no-update-lock-file .#homeConfigurations.kamino4.activationPackage') cat >&2 <<'PLAN'
these 1 derivations will be built:
  /nix/store/aaaa-unit.service.drv
these 20 paths will be fetched:
  /nix/store/cccc-dep
PLAN
  ;;
*'derivation show /nix/store/'*) echo '{"/nix/store/aaaa-unit.service.drv":{"name":"unit.service","env":{"text":"x"}}}' ;;
*) echo "unexpected nix arguments: $*" >&2; exit 2 ;;
esac
NIX
cat >"$WORK/stub/make" <<'MAKE'
#!/usr/bin/env bash
if [ "$1" = install ]; then
  printf '%s\n' "${NIX_CONFIG:-}" >"$HOME/make-nix-config"
fi
MAKE
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kamino4 bash "$SCRIPT"
The status should be success
The error should be present
The output should include 'Changes detected'
The error should include 'Deferring automated Kamino install'
The file "$HOME/make-nix-config" should not be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End

It 'defers a delta with too many derivations below the build threshold'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 350000000 55000000 88%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/nix" <<'NIX'
#!/usr/bin/env bash
case "$*" in
*path-info*) exit 1 ;;
*'build --dry-run --no-link --impure --no-update-lock-file .#homeConfigurations.kamino4.activationPackage') cat >&2 <<'PLAN'
these 101 derivations will be built:
  /nix/store/aaaa-unit0.drv
  /nix/store/aaaa-unit1.drv
  /nix/store/aaaa-unit2.drv
  /nix/store/aaaa-unit3.drv
  /nix/store/aaaa-unit4.drv
  /nix/store/aaaa-unit5.drv
  /nix/store/aaaa-unit6.drv
  /nix/store/aaaa-unit7.drv
  /nix/store/aaaa-unit8.drv
  /nix/store/aaaa-unit9.drv
  /nix/store/aaaa-unit10.drv
  /nix/store/aaaa-unit11.drv
  /nix/store/aaaa-unit12.drv
  /nix/store/aaaa-unit13.drv
  /nix/store/aaaa-unit14.drv
  /nix/store/aaaa-unit15.drv
  /nix/store/aaaa-unit16.drv
  /nix/store/aaaa-unit17.drv
  /nix/store/aaaa-unit18.drv
  /nix/store/aaaa-unit19.drv
  /nix/store/aaaa-unit20.drv
  /nix/store/aaaa-unit21.drv
  /nix/store/aaaa-unit22.drv
  /nix/store/aaaa-unit23.drv
  /nix/store/aaaa-unit24.drv
  /nix/store/aaaa-unit25.drv
  /nix/store/aaaa-unit26.drv
  /nix/store/aaaa-unit27.drv
  /nix/store/aaaa-unit28.drv
  /nix/store/aaaa-unit29.drv
  /nix/store/aaaa-unit30.drv
  /nix/store/aaaa-unit31.drv
  /nix/store/aaaa-unit32.drv
  /nix/store/aaaa-unit33.drv
  /nix/store/aaaa-unit34.drv
  /nix/store/aaaa-unit35.drv
  /nix/store/aaaa-unit36.drv
  /nix/store/aaaa-unit37.drv
  /nix/store/aaaa-unit38.drv
  /nix/store/aaaa-unit39.drv
  /nix/store/aaaa-unit40.drv
  /nix/store/aaaa-unit41.drv
  /nix/store/aaaa-unit42.drv
  /nix/store/aaaa-unit43.drv
  /nix/store/aaaa-unit44.drv
  /nix/store/aaaa-unit45.drv
  /nix/store/aaaa-unit46.drv
  /nix/store/aaaa-unit47.drv
  /nix/store/aaaa-unit48.drv
  /nix/store/aaaa-unit49.drv
  /nix/store/aaaa-unit50.drv
  /nix/store/aaaa-unit51.drv
  /nix/store/aaaa-unit52.drv
  /nix/store/aaaa-unit53.drv
  /nix/store/aaaa-unit54.drv
  /nix/store/aaaa-unit55.drv
  /nix/store/aaaa-unit56.drv
  /nix/store/aaaa-unit57.drv
  /nix/store/aaaa-unit58.drv
  /nix/store/aaaa-unit59.drv
  /nix/store/aaaa-unit60.drv
  /nix/store/aaaa-unit61.drv
  /nix/store/aaaa-unit62.drv
  /nix/store/aaaa-unit63.drv
  /nix/store/aaaa-unit64.drv
  /nix/store/aaaa-unit65.drv
  /nix/store/aaaa-unit66.drv
  /nix/store/aaaa-unit67.drv
  /nix/store/aaaa-unit68.drv
  /nix/store/aaaa-unit69.drv
  /nix/store/aaaa-unit70.drv
  /nix/store/aaaa-unit71.drv
  /nix/store/aaaa-unit72.drv
  /nix/store/aaaa-unit73.drv
  /nix/store/aaaa-unit74.drv
  /nix/store/aaaa-unit75.drv
  /nix/store/aaaa-unit76.drv
  /nix/store/aaaa-unit77.drv
  /nix/store/aaaa-unit78.drv
  /nix/store/aaaa-unit79.drv
  /nix/store/aaaa-unit80.drv
  /nix/store/aaaa-unit81.drv
  /nix/store/aaaa-unit82.drv
  /nix/store/aaaa-unit83.drv
  /nix/store/aaaa-unit84.drv
  /nix/store/aaaa-unit85.drv
  /nix/store/aaaa-unit86.drv
  /nix/store/aaaa-unit87.drv
  /nix/store/aaaa-unit88.drv
  /nix/store/aaaa-unit89.drv
  /nix/store/aaaa-unit90.drv
  /nix/store/aaaa-unit91.drv
  /nix/store/aaaa-unit92.drv
  /nix/store/aaaa-unit93.drv
  /nix/store/aaaa-unit94.drv
  /nix/store/aaaa-unit95.drv
  /nix/store/aaaa-unit96.drv
  /nix/store/aaaa-unit97.drv
  /nix/store/aaaa-unit98.drv
  /nix/store/aaaa-unit99.drv
  /nix/store/aaaa-unit100.drv
PLAN
  ;;
*'derivation show /nix/store/'*) echo '{"/nix/store/aaaa-unit.service.drv":{"name":"unit.service","env":{"text":"x"}}}' ;;
*) echo "unexpected nix arguments: $*" >&2; exit 2 ;;
esac
NIX
cat >"$WORK/stub/make" <<'MAKE'
#!/usr/bin/env bash
if [ "$1" = install ]; then
  printf '%s\n' "${NIX_CONFIG:-}" >"$HOME/make-nix-config"
fi
MAKE
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kamino4 bash "$SCRIPT"
The status should be success
The error should be present
The output should include 'Changes detected'
The error should include 'Deferring automated Kamino install'
The file "$HOME/make-nix-config" should not be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End

It 'allows a manual updater run to build below the automated headroom threshold'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 350000000 50000000 89%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/make" <<'MAKE'
#!/usr/bin/env bash
if [ "$1" = install ]; then touch "$HOME/installed"; fi
MAKE
chmod +x "$WORK/stub/df" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" HOST=kamino4 bash "$SCRIPT"
The status should be success
The output should include 'Changes detected'
The error should include 'From '
The file "$HOME/installed" should be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should be exist
End
End

Describe 'automated Kyber disk headroom'
It 'defers below the kubelet reserve without querying or installing Nix paths'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sdb2 960000000 905000000 55000000 94%% /"\n' >"$WORK/stub/df"
printf '#!/usr/bin/env bash\ntouch "$HOME/nix-called"\nexit 0\n' >"$WORK/stub/nix"
printf '#!/usr/bin/env bash\nif [ "$1" = install ]; then touch "$HOME/install-called"; fi\n' >"$WORK/stub/make"
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kyber bash "$SCRIPT"
The status should be success
The output should include 'Changes detected'
The error should include '52 GiB free is below the 55 GiB kubelet reserve'
The file "$HOME/nix-called" should not be exist
The file "$HOME/install-called" should not be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End

It 'defers a local activation build below 100 GiB without advancing the marker'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sdb2 960000000 870000000 90000000 91%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/nix" <<'NIX'
#!/usr/bin/env bash
expected='--offline --extra-experimental-features nix-command flakes path-info --recursive --impure --no-update-lock-file .#homeConfigurations.kyber.activationPackage'
if [[ "$*" != "$expected" ]]; then
  echo "unexpected nix arguments: $*" >&2
  exit 2
fi
exit 1
NIX
printf '#!/usr/bin/env bash\nif [ "$1" = install ]; then touch "$HOME/install-called"; fi\n' >"$WORK/stub/make"
chmod +x "$WORK/stub/df" "$WORK/stub/nix" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kyber bash "$SCRIPT"
The status should be success
The output should include 'Changes detected'
The error should include 'Deferring automated Kyber install: 85 GiB free and the activation closure is not fully in the local Nix store'
The file "$HOME/install-called" should not be exist
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should not be exist
End
End

Describe 'automated kamino7 Nix build cap'
It 'caps local Nix build parallelism on kamino7 while keeping headroom for RoboRev'
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/sda1 400000000 280000000 120000000 70%% /"\n' >"$WORK/stub/df"
cat >"$WORK/stub/make" <<'MAKE'
#!/usr/bin/env bash
if [ "$1" = "install" ]; then
  printf '%s\n' "${NIX_CONFIG:-}" >"$HOME/make-nix-config"
fi
MAKE
chmod +x "$WORK/stub/df" "$WORK/stub/make"
When run env PATH="$WORK/stub:$PATH" AUTOMATED_UPDATE=true HOST=kamino7 bash "$SCRIPT"
The status should be success
The output should include 'Changes detected'
The error should be present
The contents of file "$HOME/make-nix-config" should include 'max-jobs = 1'
The contents of file "$HOME/make-nix-config" should include 'cores = 2'
The file "$XDG_STATE_HOME/dotfiles-updater/installed-commit" should be exist
End
End
End

Describe 'cliproxy service PATH'
It 'provides docker to make cliproxy-update'
When run bash -c "grep -E 'pkgs\.docker$' '$MODULE'"
The output should include 'pkgs.docker'
End

It 'takes systemctl from the host, not Nix'
When run bash -c "grep -E 'pkgs\.systemd$|/usr/bin:/bin\"' '$MODULE'"
The output should not include 'pkgs.systemd'
The output should include '/run/current-system/sw/bin:/usr/bin:/bin'
End
End

End
