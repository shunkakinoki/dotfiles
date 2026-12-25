#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'cargo-globals/install-cargo-globals.sh'
SCRIPT="$PWD/home-manager/modules/cargo-globals/install-cargo-globals.sh"

Describe 'systemd activation skip'
It 'checks systemctl is-system-running to detect boot'
When run bash -c "grep 'is-system-running' '$SCRIPT'"
The output should include 'is-system-running'
End

It 'skips install during system boot'
When run bash -c "grep -A 1 'is-system-running' '$SCRIPT'"
The output should include 'skipping cargo globals install'
End
End

Describe 'script properties'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End
End

Describe 'configuration'
It 'reads from dotfiles/Cargo.toml'
When run bash -c "grep 'CARGO_TOML=' '$SCRIPT'"
The output should include 'dotfiles/Cargo.toml'
End
End

Describe 'tool checks'
It 'checks for cargo command'
When run bash -c "grep 'command -v cargo' '$SCRIPT'"
The output should include 'cargo'
End

It 'checks for dasel command'
When run bash -c "grep 'command -v dasel' '$SCRIPT'"
The output should include 'dasel'
End

It 'checks for jq command'
When run bash -c "grep 'command -v jq' '$SCRIPT'"
The output should include 'jq'
End
End

Describe 'file handling'
It 'exits gracefully when Cargo.toml is missing'
When run bash -c "grep -A 2 'if \[ ! -f' '$SCRIPT'"
The output should include 'exit 0'
End
End

Describe 'offline skip'
It 'checks network connectivity before installing'
When run bash -c "grep 'timeout 3 bash' '$SCRIPT'"
The output should include 'timeout 3 bash'
End

It 'exits gracefully when offline'
When run bash -c "grep -A 2 'Network unavailable' '$SCRIPT'"
The output should include 'exit 0'
End
End

Describe 'package installation'
It 'uses dasel to parse TOML'
When run bash -c "grep 'dasel' '$SCRIPT'"
The output should include 'dasel'
End

It 'uses dasel v3 query syntax for dependencies'
When run bash -c "grep 'dasel query dependencies -i toml -o json' '$SCRIPT'"
The output should include 'dasel query dependencies -i toml -o json'
End

It 'supports table-style dependency versions'
When run bash -c "grep -E '\\.value\\.version|type\\)\\s*==\"string\"' '$SCRIPT'"
The output should include '.value.version'
End

It 'uses cargo install with version'
When run bash -c "grep 'cargo install' '$SCRIPT'"
The output should include '--version'
End

It 'supports git dependencies'
When run bash -c "grep -E '\\.value\\.git|--git' '$SCRIPT'"
The output should include '--git'
End

It 'tries --locked flag first'
When run bash -c "grep -- '--locked' '$SCRIPT'"
The output should include '--locked'
End

It 'parses dependencies section'
When run bash -c "grep 'dependencies' '$SCRIPT'"
The output should include 'dependencies'
End

It 'builds an installed version map'
When run bash -c "grep 'INSTALLED_MAP' '$SCRIPT'"
The output should include 'INSTALLED_MAP'
End

It 'reinstalls pinned git dependencies with --force --locked when rev changes and skips when rev matches'
When run bash -c '
  tmp=$(mktemp -d)
  trap "rm -rf \"$tmp\"" EXIT
  mkdir -p "$tmp/bin" "$tmp/dotfiles"
  cat >"$tmp/dotfiles/Cargo.toml" <<'"'"'TOML'"'"'
[package]
name = "test"
version = "0.1.0"

[dependencies]
git-ai = { git = "https://github.com/git-ai-project/git-ai", rev = "d479d827d3a18a7252c16bc7679f5efdf3fabc20" }
rtk = { git = "https://github.com/rtk-ai/rtk", rev = "e001f773f80b22b7dc4c7a79521b30e35aaef026" }
TOML
  cat >"$tmp/bin/timeout" <<'"'"'SH'"'"'
#!/usr/bin/env bash
exit 0
SH
  cat >"$tmp/bin/dasel" <<'"'"'SH'"'"'
#!/usr/bin/env bash
printf "{\"git-ai\":{\"git\":\"https://github.com/git-ai-project/git-ai\",\"rev\":\"d479d827d3a18a7252c16bc7679f5efdf3fabc20\"},\"rtk\":{\"git\":\"https://github.com/rtk-ai/rtk\",\"rev\":\"e001f773f80b22b7dc4c7a79521b30e35aaef026\"}}\n"
SH
  cat >"$tmp/bin/cargo" <<'"'"'SH'"'"'
#!/usr/bin/env bash
if [ "$1" = "install" ] && [ "$2" = "--list" ]; then
  printf "git-ai v1.7.7 (https://github.com/git-ai-project/git-ai?branch=main#5420ab90):\n    git-ai\n"
  printf "rtk v1.2.0 (https://github.com/rtk-ai/rtk?rev=e001f773f80b22b7dc4c7a79521b30e35aaef026#e001f773):\n    rtk\n"
  exit 0
fi
printf "%s\n" "$*" >>"$CARGO_LOG"
SH
  chmod +x "$tmp/bin/timeout" "$tmp/bin/dasel" "$tmp/bin/cargo"
  : >"$tmp/cargo.log"
  HOME="$tmp" CARGO_LOG="$tmp/cargo.log" PATH="$tmp/bin:$PATH" bash "'"$SCRIPT"'" >/dev/null
  grep -Fq "install git-ai --git https://github.com/git-ai-project/git-ai --rev d479d827d3a18a7252c16bc7679f5efdf3fabc20 --force --locked" "$tmp/cargo.log" || { echo "missing git-ai update: $(cat "$tmp/cargo.log")"; exit 1; }
  ! grep -Fq "install rtk " "$tmp/cargo.log" || { echo "unexpected rtk reinstall: $(cat "$tmp/cargo.log")"; exit 2; }
  echo ok
'
The status should be success
The output should equal 'ok'
End
End

Describe 'glibc garbage collection roots'
setup() {
  home=$(mktemp -d "$SHELLSPEC_TMPBASE/cargo-globals.XXXXXX")
  mkdir -p "$home/bin" "$home/dotfiles" "$home/.cargo/bin"
  touch "$home/dotfiles/Cargo.toml" "$home/.cargo/bin/rtk" "$home/.cargo/bin/static" "$home/.cargo/bin/uncached"
  cat >"$home/bin/timeout" <<'SH'
#!/usr/bin/env bash
exit 0
SH
  cat >"$home/bin/dasel" <<'SH'
#!/usr/bin/env bash
echo '{"rtk":"1.2.0"}'
SH
  cat >"$home/bin/cargo" <<'SH'
#!/usr/bin/env bash
printf 'rtk v1.2.0:\n    rtk\n'
SH
  cat >"$home/bin/readelf" <<'SH'
#!/usr/bin/env bash
name=${*: -1}
name=${name##*/}
echo 'Elf file type is DYN (Position-Independent Executable file)'
[ "$name" = static ] || echo "      [Requesting program interpreter: /nix/store/hash-$name-glibc/lib/ld-linux-x86-64.so.2]"
SH
  cat >"$home/bin/nix-store" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$HOME/nix-store.log"
[[ $* != *uncached* ]]
SH
  chmod +x "$home/bin/"*
}
BeforeEach 'setup'

install_globals() {
  env -u XDG_STATE_HOME -u CARGO_HOME HOME="$home" PATH="$home/bin:$PATH" bash "$SCRIPT"
}

It 'fetches and roots the glibc each binary starts with'
When call install_globals
The status should be success
The output should include 'cargo globals check complete'
The contents of file "$home/nix-store.log" should include "--realise /nix/store/hash-rtk-glibc --add-root $home/.local/state/cargo-globals/gcroots/rtk"
The contents of file "$home/nix-store.log" should not include 'static'
The path "$home/.local/state/cargo-globals/gcroots" should be directory
End

It 'reports a glibc it cannot fetch and goes on'
When call install_globals
The status should be success
The output should include 'Failed to keep the glibc of uncached'
The output should not include 'Failed to keep the glibc of rtk'
The output should include 'cargo globals check complete'
End
End
End
