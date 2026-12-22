#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'home-manager/modules/tailscale/activate-create-dirs.sh'
SCRIPT="$PWD/home-manager/modules/tailscale/activate-create-dirs.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End

It 'creates state directory'
When run bash -c "grep 'STATE_DIR' '$SCRIPT'"
The output should include 'STATE_DIR="$1"'
End

It 'creates run directory'
When run bash -c "grep 'RUN_DIR' '$SCRIPT'"
The output should include 'RUN_DIR="$2"'
End

It 'sets permissions to 700'
When run bash -c "grep 'chmod 700' '$SCRIPT'"
The output should include 'chmod 700'
End
End

Describe 'home-manager/modules/tailscale/activate-install-service.sh'
SCRIPT="$PWD/home-manager/modules/tailscale/activate-install-service.sh"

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

Describe 'sudo detection'
It 'checks for sudo'
When run bash -c "grep 'command -v sudo' '$SCRIPT'"
The output should include 'command -v sudo'
End

It 'checks for doas'
When run bash -c "grep 'command -v doas' '$SCRIPT'"
The output should include 'command -v doas'
End
End

Describe 'service installation'
It 'compares service files before installing'
When run bash -c "grep 'cmp -s' '$SCRIPT'"
The output should include 'cmp -s'
End

It 'runs systemctl daemon-reload'
When run bash -c "grep 'daemon-reload' '$SCRIPT'"
The output should include 'daemon-reload'
End

It 'enables tailscaled service'
When run bash -c "grep 'systemctl enable tailscaled' '$SCRIPT'"
The output should include 'enable tailscaled'
End

It 'accepts an optional tailscale-up unit'
When run bash -c "grep 'tailscale_up_service_file' '$SCRIPT'"
The output should include 'tailscale_up_service_file'
End

It 'enables and restarts tailscale-up after installing it'
When run bash -c "grep 'enable tailscale-up.service' '$SCRIPT' && grep 'restart tailscale-up.service' '$SCRIPT'"
The output should include 'restart tailscale-up.service'
End
End

Describe 'sudoers configuration'
It 'configures secure_path for nix'
When run bash -c "grep 'secure_path' '$SCRIPT'"
The output should include 'secure_path'
End

It 'sets sudoers file permissions to 0440'
When run bash -c "grep '0440' '$SCRIPT'"
The output should include '0440'
End

It 'cleans up temp file'
When run bash -c "grep 'rm -f.*TEMP_SUDOERS' '$SCRIPT'"
The output should include 'rm -f'
End
End
End

Describe 'home-manager/modules/tailscale/default.nix'
MODULE="$PWD/home-manager/modules/tailscale/default.nix"

It 'delegates tailscale-up to the external activate script'
When run bash -c "grep 'activate-up.sh' '$MODULE' && grep 'bin/bash' '$MODULE'"
The output should include 'activate-up.sh'
End

It 'does not wrap tailscale-up in an inline writeShellScript'
When run bash -c "grep -E 'writeShellScript[[:space:]]+\"tailscale-up\"' '$MODULE' || true"
The output should equal ''
End

It 'sets Restart=always on the system tailscaled unit so clean SIGTERM exits recover'
When run bash -c "awk '/tailscaledServiceFile =/,/tailscaleUpServiceFile =/' '$MODULE' | grep -F 'Restart=always'"
The output should include 'Restart=always'
End

It 'sets Restart = always on the user tailscaled unit'
When run bash -c "awk '/systemd\.user\.services\.tailscaled =/,/systemd\.user\.services\.tailscale-up =/' '$MODULE' | grep -F 'Restart = \"always\";'"
The output should include 'Restart = "always";'
End
End

Describe 'home-manager/modules/tailscale/activate-up.sh'
SCRIPT="$PWD/home-manager/modules/tailscale/activate-up.sh"

Describe 'script properties'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "head -10 '$SCRIPT'"
The output should include 'set -euo pipefail'
End
End

Describe 'nix-darwin/config/networking.nix'
DARWIN_CONFIG="$PWD/nix-darwin/config/networking.nix"

It 'reapplies Galactica DNS preferences during every system activation'
When run bash -c "grep -F 'system.activationScripts.tailscaleDns.text' '$DARWIN_CONFIG' && grep -F 'tailscale set \${lib.escapeShellArgs tailscaleSetFlags}' '$DARWIN_CONFIG'"
The output should include 'tailscaleDns'
The output should include 'tailscaleSetFlags'
End

It 'sources Galactica preferences from its named host definition'
When run bash -c "grep -F '\"--accept-dns=true\"' '$PWD/named-hosts/galactica/default.nix' && grep -F '\"--accept-routes=true\"' '$PWD/named-hosts/galactica/default.nix' && grep -F '\"--ssh=false\"' '$PWD/named-hosts/galactica/default.nix' && grep -F 'inherit inputs username tailscaleSetFlags;' '$PWD/named-hosts/galactica/default.nix'"
The output should include '--accept-dns=true'
The output should include '--accept-routes=true'
The output should include '--ssh=false'
The output should include 'tailscaleSetFlags'
End
End

Describe 'flag application'
It 'requires a tailscale binary argument'
When run bash -c "grep 'tailscale binary required' '$SCRIPT'"
The output should include 'tailscale binary required'
End

It 'runs tailscale up with the remaining args'
When run bash -c "grep 'TAILSCALE_BIN\" up' '$SCRIPT'"
The output should include 'up'
End

End

Describe 'DNS integration'
It 'restores the systemd-resolved stub resolv.conf'
When run bash -c "grep 'stub-resolv.conf' '$SCRIPT' && grep 'ln -sfn' '$SCRIPT'"
The output should include 'stub-resolv.conf'
End

It 'skips restore when already pointing at the stub'
When run bash -c "grep 'readlink -f' '$SCRIPT'"
The output should include 'readlink -f'
End
End
End

Describe 'home-manager/modules/tailscale/default.nix'
MODULE="$PWD/home-manager/modules/tailscale/default.nix"

It 'protects tailscaled.service from CPU, I/O, and memory starvation'
When run bash -c "sed -n '/tailscaledServiceFile =/,/tailscaleUpServiceFile =/p' '$MODULE'"
The output should include 'Nice=-10'
The output should include 'CPUWeight=1000'
The output should include 'IOWeight=1000'
The output should include 'OOMScoreAdjust=-900'
The output should include 'MemoryMin=256M'
The output should include 'TimeoutStartSec=180'
The output should include 'TimeoutStopSec=180'
The output should include 'RestartSec=5'
End
End
