##@ Variables

SHELL := bash

# Include dotagents from submodule but keep the local targets authoritative.
DOTAGENTS_SKIP_HELP := 1
DOTAGENTS_SKIP_SYNC := 1
-include dotagents/Makefile

# Detect architecture and OS
ARCH := $(shell uname -m)
OS := $(shell uname -s)

# Git variables
GIT_REMOTE_ORIGIN_URL := $(shell git config --get remote.origin.url)
GITHUB_REPO_PATH := $(shell echo $(GIT_REMOTE_ORIGIN_URL) | sed -n 's/.*github.com[:/]\(.*\)\.git/\1/p')
GITHUB_REPO_OWNER := $(shell echo $(GITHUB_REPO_PATH) | cut -d'/' -f1)
GITHUB_REPO_NAME := $(shell echo $(GITHUB_REPO_PATH) | cut -d'/' -f2)
GIT_COMMIT_SHA := $(shell git rev-parse --short HEAD)

# Env ironment variables
NIX_ALLOW_UNFREE := NIXPKGS_ALLOW_UNFREE=1

# Docker image names
DOCKER_IMAGE_NAME_BASE := ghcr.io/$(GITHUB_REPO_OWNER)/$(GITHUB_REPO_NAME)
DOCKER_IMAGE_LATEST := $(DOCKER_IMAGE_NAME_BASE):latest
DOCKER_IMAGE_TAGGED := $(DOCKER_IMAGE_NAME_BASE):$(GIT_COMMIT_SHA)

# Nix executable path
NIX_EXEC := $(shell which nix)

# Common cache settings (only applied when user is trusted to avoid warnings)
NIX_SUBSTITUTERS := https://cache.nixos.org https://devenv.cachix.org https://cachix.cachix.org https://hyprland.cachix.org https://nix-community.cachix.org https://cache.numtide.com https://cloudtide.cachix.org https://yazi.cachix.org
NIX_TRUSTED_KEYS := cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw= cachix.cachix.org-1:eWNHQldwUO7G2VkjpnjDbWwy4KQ/HNxht7H4SSoMckM= hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc= nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs= niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g= cloudtide.cachix.org-1:9NZ1Mah2+u8cd/CmVffFV23z5uFNpZSrhfgTt5fuN/4= yazi.cachix.org-1:Dcdz63NZKfvUCbDGngQDAZq6kOroIrFoyO064uvLh8k=
NIX_CACHIX_CONF := /etc/nix/cachix.conf
# Check if user is trusted (to avoid "ignoring untrusted substituter" warnings)
# The daemon always trusts root, even before nix-trust writes trusted-users on a fresh host.
NIX_USER_TRUSTED := $(shell { [ "$$(id -u)" = 0 ] || grep -qE "trusted-users.*=.*(\\*|$(shell whoami))" /etc/nix/nix.conf 2>/dev/null; } && echo "yes" || echo "no")
NAMED_HOSTS := andor beskar galactica kamino kyber matic pod viper
NIXOS_NAMED_HOSTS := $(filter matic viper,$(NAMED_HOSTS))
ISO_NAMED_HOSTS := $(filter matic viper,$(NAMED_HOSTS))
DMI_SYS_VENDOR ?= $(shell cat /sys/class/dmi/id/sys_vendor 2>/dev/null || true)
DMI_PRODUCT_NAME ?= $(shell cat /sys/class/dmi/id/product_name 2>/dev/null || true)
MACHINE_HOSTNAME ?= $(shell hostname 2>/dev/null || true)
TAILSCALE_DNS_NAME ?= $(shell \
	if command -v tailscale >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then \
		tailscale status --json 2>/dev/null | jq -r '.Self.DNSName // "" | rtrimstr(".")' 2>/dev/null; \
	fi)

# Nix configuration system
NIX_SYSTEM := $(shell if [ "$(OS)" = "Darwin" ] && [ "$(ARCH)" = "arm64" ]; then \
		echo "aarch64-darwin"; \
	elif [ "$(OS)" = "Darwin" ] && [ "$(ARCH)" = "x86_64" ]; then \
		echo "x86_64-darwin"; \
	elif [ "$(OS)" = "Linux" ] && [ "$(ARCH)" = "x86_64" ]; then \
		echo "x86_64-linux"; \
	elif [ "$(OS)" = "Linux" ] && [ "$(ARCH)" = "aarch64" ]; then \
		echo "aarch64-linux"; \
	else \
		echo "unsupported"; \
	fi)
NIX_CONFIG_TYPE := $(shell \
	if [ "$(OS)" = "Darwin" ]; then \
		echo "darwinConfigurations"; \
	elif [ "$(OS)" = "Linux" ]; then \
		if [ "$$CI" = "true" ] && [ -n "$(NIX_CONFIG_TARGET)" ]; then \
			if [ "$(NIX_CONFIG_TARGET)" = "nixos" ]; then \
				echo "nixosConfigurations"; \
			else \
				echo "homeConfigurations"; \
			fi; \
		elif [ -f /etc/NIXOS ]; then \
			echo "nixosConfigurations"; \
		else \
			echo "homeConfigurations"; \
		fi; \
	else \
		echo "homeConfigurations"; \
	fi)
NIX_USERNAME := $(shell \
	if echo "$(HOST)" | grep -qE '^kamino([1-9][0-9]*)?$$'; then \
		echo "root"; \
	elif [ -n "$$RUNPOD_POD_ID" ]; then \
		echo "root"; \
	elif [ "$$CI" = "true" ] || [ "$$IN_DOCKER" = "true" ]; then \
		echo "runner"; \
	else \
		echo "$(shell whoami)"; \
	fi)
NIX_ENV := $(shell . ~/.nix-profile/etc/profile.d/nix.sh 2>/dev/null || . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh 2>/dev/null || command -v nix >/dev/null 2>&1 || echo "not_found")
NIX_FLAGS := --extra-experimental-features 'flakes nix-command' --no-pure-eval --impure --fallback --option download-attempts 5 --option connect-timeout 10
# Optional packages are omitted by default because their fixed-output builders
# may require registry access during the build. Opt in with
# NIX_INCLUDE_OPTIONAL_PACKAGES=1 when network-backed packages are desired.
export NIX_INCLUDE_OPTIONAL_PACKAGES
# Only add cache options when user is trusted or on Darwin/CI (avoids "ignoring untrusted substituter" warnings)
ifeq ($(OS),Darwin)
NIX_FLAGS += --option substituters "$(NIX_SUBSTITUTERS)" --option trusted-public-keys "$(NIX_TRUSTED_KEYS)"
else ifeq ($(NIX_USER_TRUSTED),yes)
NIX_FLAGS += --option substituters "$(NIX_SUBSTITUTERS)" --option trusted-public-keys "$(NIX_TRUSTED_KEYS)"
else ifdef CI
NIX_FLAGS += --option substituters "$(NIX_SUBSTITUTERS)" --option trusted-public-keys "$(NIX_TRUSTED_KEYS)"
endif

# Machine detection for automatic host mapping
DETECTED_HOST := $(shell \
	if [ "$(OS)" = "Darwin" ] && [ "$(shell whoami)" = "shunkakinoki" ] && [ "$(ARCH)" = "arm64" ]; then \
		hostname="$(MACHINE_HOSTNAME)"; \
		tailscale_dns="$(TAILSCALE_DNS_NAME)"; \
		if [ "$${hostname%%.*}" = "galactica" ] \
			|| [ "$$tailscale_dns" = "galactica.tail950b36.ts.net" ]; then \
			echo "galactica"; \
		else \
			echo ""; \
		fi; \
	elif [ "$(OS)" = "Linux" ]; then \
		if [ -n "$$RUNPOD_POD_ID" ]; then \
			echo "pod"; \
		else \
			hostname="$(MACHINE_HOSTNAME)"; \
			tailscale_dns="$(TAILSCALE_DNS_NAME)"; \
			if [ "$$hostname" = "andor" ]; then \
				echo "andor"; \
			elif [ "$$hostname" = "beskar" ] \
				|| [ "$$tailscale_dns" = "beskar.tail950b36.ts.net" ]; then \
				echo "beskar"; \
			elif echo "$${hostname%%.*}" | grep -qE '^kamino([1-9][0-9]*)?$$'; then \
				echo "$${hostname%%.*}"; \
			elif echo "$$tailscale_dns" | grep -qE '^kamino([1-9][0-9]*)?\.tail950b36\.ts\.net$$'; then \
				echo "$${tailscale_dns%%.*}"; \
			elif [ "$$hostname" = "kyber" ] \
				|| [ "$$tailscale_dns" = "kyber.tail950b36.ts.net" ]; then \
				echo "kyber"; \
			elif [ "$$hostname" = "matic" ] \
				|| [ "$$tailscale_dns" = "matic.tail950b36.ts.net" ]; then \
				echo "matic"; \
			elif [ "$(DMI_SYS_VENDOR)" = "Framework" ] \
				&& echo "$(DMI_PRODUCT_NAME)" | grep -q "Laptop 13.*AMD Ryzen AI 300"; then \
				echo "matic"; \
			else \
				echo ""; \
			fi; \
		fi; \
	else \
		echo ""; \
	fi)

# User's home directory
HOME_DIR := $(shell echo $$HOME)
CONFIG_DIR := $(HOME_DIR)/.config

# Darwin-rebuild path
DARWIN_REBUILD := $(shell command -v darwin-rebuild 2>/dev/null || echo "./result/sw/bin/darwin-rebuild")

# Sudo path (NixOS uses /run/wrappers/bin/sudo)
SUDO := $(shell \
	if [ "$(shell id -u)" = 0 ]; then \
		echo "env"; \
	elif [ -x /run/wrappers/bin/sudo ]; then \
		echo "/run/wrappers/bin/sudo"; \
	elif command -v sudo >/dev/null 2>&1; then \
		echo "sudo"; \
	elif [ -x /usr/bin/sudo ]; then \
		echo "/usr/bin/sudo"; \
	else \
		echo "sudo"; \
	fi)

##@ Help

# Default target
.PHONY: default
default: help ## Default target (shows help).

# ====================================================================================
# HELP
# ====================================================================================
.PHONY: help
help: ## Show this help message.
	@echo "Usage: make <target>"
	@echo
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z0-9_%-]+:.*?## / {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

##@ General

.PHONY: install
install: setup git-submodule-sync nix-build nix-switch shell-install ## Set up full environment (setup, flake-update, build, switch, shell-install).

.PHONY: build
build: nix-build ## Build Nix configuration.

.PHONY: check
check: ## Run all validation checks (nix, format, lua).
	@echo "🔍 Running all validation checks..."
	@$(MAKE) nix-flake-check
	@$(MAKE) nix-format-check
	@$(MAKE) nix-lint
	@$(MAKE) lua-check
	@echo "✅ All checks passed"

.PHONY: flake-check
flake-check: nix-flake-check ## Check Nix flake configuration (alias for nix-flake-check).

.PHONY: format
format: nix-format ## Format Nix files (alias for nix-format).

.PHONY: setup
setup: nix-setup ## Basic Nix setup (alias for nix-setup).

.PHONY: setup-dev
setup-dev: nix-setup git-submodule-sync shell-install ## Set up local development environment (Nix + submodules + shell).

.PHONY: nvim-plugins-install
nvim-plugins-install: ## Download/build missing Neovim native plugin binaries (fff.nvim, telescope-fzf-native, vscode-diff).
	@PACK_DIR="$$HOME/.local/share/nvim/site/pack"; \
	\
	FFF_DIR=""; \
	for d in "$$PACK_DIR"/*/opt/fff.nvim "$$PACK_DIR"/*/start/fff.nvim; do \
		if [ -d "$$d" ]; then FFF_DIR="$$d"; break; fi; \
	done; \
	if [ -n "$$FFF_DIR" ]; then \
		_ARCH=$$(uname -m); \
		case "$$_ARCH" in arm64) _ARCH="aarch64" ;; amd64) _ARCH="x86_64" ;; esac; \
		case "$$(uname -s)" in \
			Darwin) _LIB_EXT="dylib"; _TRIPLE="$${_ARCH}-apple-darwin" ;; \
			Linux) \
				_LDD=$$(ldd --version 2>&1 || echo ""); \
				if echo "$$_LDD" | grep -q musl; then _TRIPLE="$${_ARCH}-unknown-linux-musl"; else _TRIPLE="$${_ARCH}-unknown-linux-gnu"; fi; \
				_LIB_EXT="so" ;; \
			*) _LIB_EXT=""; _TRIPLE=""; echo "fff.nvim: unsupported platform, skipping download" ;; \
		esac; \
		if [ -n "$$_LIB_EXT" ]; then \
			FFF_BINARY="$$FFF_DIR/target/libfff_nvim.$$_LIB_EXT"; \
			if [ ! -f "$$FFF_BINARY" ]; then \
				echo "Downloading fff.nvim native binary..."; \
				FFF_VERSION=$$(git -C "$$FFF_DIR" rev-parse --short HEAD 2>/dev/null || echo ""); \
				if [ -n "$$FFF_VERSION" ]; then \
					mkdir -p "$$FFF_DIR/target"; \
					echo "Fetching https://github.com/dmtrKovalenko/fff.nvim/releases/download/$$FFF_VERSION/$${_TRIPLE}.$${_LIB_EXT}"; \
					curl --fail --location --silent --show-error \
						-o "$$FFF_BINARY" \
						"https://github.com/dmtrKovalenko/fff.nvim/releases/download/$$FFF_VERSION/$${_TRIPLE}.$${_LIB_EXT}" \
						&& echo "fff.nvim binary downloaded successfully" \
						|| echo "fff.nvim binary download failed"; \
				else \
					echo "fff.nvim: could not determine version, skipping"; \
				fi; \
			else \
				echo "fff.nvim binary already present"; \
			fi; \
		fi; \
	else \
		echo "fff.nvim plugin directory not found, skipping"; \
	fi

# The Linux dotfiles-updater timer takes the same lock in the systemd user runtime
# directory (%t). Overlapping Home Manager activations drop every unit file
# mid-switch, so systemctl calls here fail. Without a runtime directory there is
# no user manager to run the updater, so no lock is needed. Activation calls
# systemctl --user, so a switch launched from systemd-run, sudo or cron (no
# login session env) points it at the user bus instead of failing midway.
.PHONY: switch
switch: ## Apply Nix config, refresh services/plugins, and refresh agent daemons.
ifeq ($(OS),Linux)
	@runtime="$${XDG_RUNTIME_DIR:-/run/user/$$(id -u)}"; \
	if [ ! -d "$$runtime" ]; then \
		exec $(MAKE) apply-switch; \
	fi; \
	export XDG_RUNTIME_DIR="$$runtime"; \
	if [ -z "$${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -S "$$runtime/bus" ]; then \
		export DBUS_SESSION_BUS_ADDRESS="unix:path=$$runtime/bus"; \
	fi; \
	lock="$$runtime/dotfiles-switch.lock"; \
	if ! flock -n "$$lock" true; then \
		echo "Waiting for the running dotfiles update to release $$lock..."; \
	fi; \
	flock "$$lock" $(MAKE) apply-switch
else
	@$(MAKE) apply-switch
endif

.PHONY: apply-switch
apply-switch: nix-switch services nvim-plugins-install dotagents-switch-sync
	@$(MAKE) refresh

.PHONY: refresh
refresh: refresh-codex-daemon refresh-claude-daemon cliproxy-update ## Refresh the Codex and Claude daemons and CLIProxyAPI images.

.PHONY: refresh-codex-daemon
refresh-codex-daemon: ## Restart the managed Codex app-server daemon on Kyber.
	@set -euo pipefail; \
	if [ "$(DETECTED_HOST)" != "kyber" ]; then \
		echo "⏭️ Codex daemon refresh skipped (Kyber only)"; \
		exit 0; \
	fi; \
	CODEX_BIN="$$(command -v codex || true)"; \
	if [ -z "$$CODEX_BIN" ]; then \
		echo "❌ Codex is not installed"; \
		exit 1; \
	fi; \
	MANAGED_CODEX_BIN="$$("$$CODEX_BIN" app-server daemon version | jq -er '.managedCodexPath')"; \
	if [ ! -e "$$MANAGED_CODEX_BIN" ]; then \
		echo "⏭️ Codex daemon refresh skipped (no managed standalone installation; preserving the existing app server)"; \
		exit 0; \
	fi; \
	echo "🔄 Refreshing the Kyber Codex app-server daemon..."; \
	"$$CODEX_BIN" app-server daemon restart; \
	"$$CODEX_BIN" app-server daemon version; \
	echo "✅ Kyber Codex app-server daemon refreshed"

.PHONY: refresh-claude-daemon
refresh-claude-daemon: ## Respawn Claude background sessions on the current binary on Kyber.
	@set -euo pipefail; \
	if [ "$(DETECTED_HOST)" != "kyber" ]; then \
		echo "⏭️ Claude daemon refresh skipped (Kyber only)"; \
		exit 0; \
	fi; \
	CLAUDE_BIN="$$(command -v claude || true)"; \
	if [ -z "$$CLAUDE_BIN" ]; then \
		echo "❌ Claude is not installed"; \
		exit 1; \
	fi; \
	echo "🔄 Refreshing Kyber Claude background sessions..."; \
	"$$CLAUDE_BIN" respawn --all; \
	"$$CLAUDE_BIN" --version; \
	echo "✅ Kyber Claude background sessions refreshed"

.PHONY: clean
clean: ## Clean up Nix generations older than 30 days and garbage collect.
	@echo "🧹 Cleaning up old generations and garbage collecting..."
	@$(SUDO) nix-collect-garbage --delete-older-than 30d
	@nix store optimise
	@echo "✅ Cleanup complete"

.PHONY: clean-all
clean-all: ## Delete ALL old Nix generations and garbage collect (nuclear).
	@echo "🧹 Removing all old generations..."
	@$(SUDO) nix-collect-garbage -d
	@nix store optimise
	@echo "✅ Full cleanup complete"

.PHONY: reset
reset: ## Reset git status to clean (restore all changes and reinitialize submodules).
	@echo "🔄 Resetting git status to clean..."
	@git reset --hard HEAD
	@git submodule foreach --recursive 'git reset --hard HEAD && git clean -fd'
	@git submodule sync --recursive
	@git submodule update --init --recursive --force
	@echo "✅ Git status reset to clean"

.PHONY: services
services: ## Restart platform-specific services (launchd on macOS, systemd on Linux).
	@if [ "$(OS)" = "Darwin" ]; then \
		$(MAKE) launchctl; \
	elif [ "$(OS)" = "Linux" ]; then \
		$(MAKE) systemctl; \
	fi

.PHONY: test
test: neovim-test nix-test shell-test python-test shell-inline-check ## Run all tests (neovim + nix + shell + python + shell-inline-check).

##@ Dev
.PHONY: dev
dev: nix-develop ## Enter the Nix dev shell (alias for nix-develop).

.PHONY: nix-develop
nix-develop: ## Enter the Nix development shell.
	DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS)

.PHONY: devenv-cli
devenv-cli: ## Build the packaged devenv CLI binary.
	@echo "📦 Building packaged devenv CLI..."
	@$(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#devenv-cli $(NIX_FLAGS) --show-trace
	@echo "✅ devenv CLI available in ./result/bin/devenv"

##@ Upgrade

.PHONY: upgrade
upgrade: sync update

.PHONY: upgrade-dev
upgrade-dev: ## Upgrade inside the Nix dev shell (mirrors CI).
	@echo "🔄 Running upgrade inside the Nix dev shell..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command $(MAKE) upgrade

##@ Sync

.PHONY: sync
sync: dotagents-sync codex-security-sync rtk-rewrite-sync ## Sync all components (dotagents, Codex security patterns, rtk-rewrite.sh).

.PHONY: dotagents-sync
dotagents-sync: dotagents-prepare ## Sync dotagents (commands, skills, MCP configuration).
	@if [ "$$CI" = "true" ]; then \
		echo "⏭️ Skipping external dotagents skill installation in CI"; \
		$(MAKE) -C dotagents DOTAGENTS_SKIP_SYNC=1 ruler-prepare ruler-dotdirs-sync commands-sync skills-sync mcp-sync; \
	else \
		$(MAKE) -C dotagents DOTAGENTS_SKIP_SYNC= sync; \
	fi

.PHONY: dotagents-prepare
dotagents-prepare: ## Initialize the dotagents submodule when needed.
	@if [ ! -f dotagents/Makefile ]; then \
		echo "🔁 Initializing dotagents submodule..."; \
		git submodule update --init dotagents; \
	fi
	@if [ ! -f dotagents/Makefile ]; then \
		echo "❌ dotagents submodule is unavailable"; \
		exit 1; \
	fi

.PHONY: dotagents-switch-sync
dotagents-switch-sync: dotagents-prepare ## Sync checked-in dotagents content during switch.
	@echo "🔄 Syncing checked-in dotagents content..."
	@$(MAKE) -C dotagents DOTAGENTS_SKIP_SYNC=1 ruler-prepare ruler-dotdirs-sync commands-sync skills-sync mcp-sync ruler-apply-global

.PHONY: codex-security-sync
codex-security-sync: ## Sync Codex security deny patterns from Claude settings.
	@echo "🔒 Syncing Codex security deny patterns..."
	@./scripts/sync-codex-security.sh
	@echo "✅ Codex security patterns synced"

.PHONY: rtk-rewrite-sync
rtk-rewrite-sync: ## Sync rtk-rewrite.sh from upstream rtk repo.
	@echo "🔄 Syncing rtk-rewrite.sh from upstream..."
	@./scripts/sync-rtk-rewrite.sh
	@echo "✅ rtk-rewrite.sh synced"



##@ Update

.PHONY: update
update: neovim-update gitalias-update llm-update moshi-update overlays-update  ## Update Nix flake, overlays, Neovim plugins, LLM configs, gitalias, moshi hooks, and bun deps

.PHONY: update-lock
update-lock: nix-flake-update bun-update cargo-update uv-update ## Update lock files for Nix flake, bun, and Cargo.

.PHONY: bun-update
bun-update: ## Update bun dependencies to latest and regenerate lock file.
	@echo "📦 Updating bun dependencies..."
	@bun scripts/package-patches.ts update
	@echo "✅ bun dependencies updated"

.PHONY: patches-check
patches-check: ## Check patch versions and verify a clean patched installation.
	@bun scripts/package-patches.ts verify

.PHONY: cargo-update
cargo-update: ## Update Rust dependencies to latest and regenerate lock file.
	@echo "🦀 Updating Cargo dependencies..."
	@cargo +nightly update --breaking -Z unstable-options
	@echo "✅ Cargo dependencies updated"

.PHONY: gitalias-update
gitalias-update: ## Download latest gitalias.txt from upstream.
	@echo "📥 Updating gitalias.txt..."
	@./scripts/update-gitalias.sh
	@echo "✅ gitalias.txt updated"

.PHONY: moshi-update
moshi-update: ## Regenerate moshi-hook configs in dotfiles without touching live agent configs.
	@if [ "$$AUTOMATED_UPDATE" = "true" ]; then \
		echo "⏭️  Skipping moshi-hook regeneration in automated update (dirty tracked files block dotfiles-updater)"; \
	elif command -v moshi-hook >/dev/null 2>&1; then \
		echo "📥 Updating moshi-hook configs..."; \
		./scripts/update-moshi-hooks.sh; \
		echo "✅ moshi-hook configs updated"; \
	else \
		echo "⏭️  moshi-hook not found, skipping"; \
	fi

.PHONY: generate
generate: ## Regenerate checked-in hook artifacts.
	@./scripts/generate-hooks.sh

.PHONY: llm-update
llm-update: ## Regenerate tool configs from models.json.
	@echo "🤖 Updating LLM tool configs..."
	@./scripts/llm-update.sh
	@echo "✅ LLM configs updated"

.PHONY: overlays-update
overlays-update: ## Upgrade all custom overlay versions and fixed hashes (CI only).
	@if [ "$$CI" != "true" ]; then \
		echo "⏭️ Skipping overlay upgrade outside CI"; \
	elif [ "$$IN_DOCKER" = "true" ]; then \
		echo "⏭️ Skipping overlay upgrade in Docker"; \
	else \
		echo "🔄 Upgrading custom overlays..."; \
		./scripts/upgrade-overlays.sh all; \
	fi

.PHONY: uv-update
uv-update: ## Update uv tool versions in pyproject.toml to latest.
	@echo "🐍 Updating uv dependencies..."
	@tomlq -r '.["dependency-groups"].tools[]' pyproject.toml | while read -r pkg; do \
		name=$${pkg%%[><=!]*}; \
		latest=$$(uv pip compile --no-deps - <<< "$$name" 2>/dev/null | grep "^$$name==" | sed "s/$$name==//"); \
		if [ -n "$$latest" ]; then \
			sed -i '' "s|\"$$name>=.*\"|\"$$name>=$$latest\"|" pyproject.toml; \
			echo "  $$name -> $$latest"; \
		fi; \
	done
	@echo "✅ uv dependencies updated"

##@ Nix Setup

.PHONY: nix-setup
nix-setup: nix-install nix-check nix-connect nix-trust ## Set up Nix environment (install, check, connect, trust caches).

.PHONY: nix-connect
nix-connect: ## Ensure Nix daemon is running.
	@echo "🔌 Ensuring Nix daemon is running for $(NIX_CONFIG_TYPE) on $(OS) $(ARCH) for USER=$(NIX_USERNAME)"
	@if [ "$(OS)" = "Darwin" ]; then \
		if nix store info >/dev/null 2>&1; then \
			echo "✅ Nix daemon is already reachable. Skipping restart."; \
		elif [ -f /Library/LaunchDaemons/systems.determinate.nix-daemon.plist ]; then \
			$(SUDO) launchctl bootout system/systems.determinate.nix-daemon 2>/dev/null || true; \
			$(SUDO) launchctl bootstrap system /Library/LaunchDaemons/systems.determinate.nix-daemon.plist; \
		elif [ -f /Library/LaunchDaemons/org.nixos.nix-daemon.plist ]; then \
			$(SUDO) launchctl bootout system/org.nixos.nix-daemon 2>/dev/null || true; \
			$(SUDO) launchctl bootstrap system /Library/LaunchDaemons/org.nixos.nix-daemon.plist; \
		else \
			echo "❌ No Nix daemon plist found"; exit 1; \
		fi; \
	elif [ "$(OS)" = "Linux" ]; then \
		if [ "$$CI" = "true" ] || [ "$$IN_DOCKER" = "true" ] || [ "$$AUTOMATED_UPDATE" = "true" ]; then \
			echo "🏃‍♂️ Nix daemon management (e.g., systemctl) is skipped in CI/Docker/automated environments."; \
			if [ "$$IN_DOCKER" = "true" ]; then \
				echo "ℹ️ Docker environment is using a single-user Nix installation (no separate daemon)."; \
			fi; \
			if [ "$$AUTOMATED_UPDATE" = "true" ]; then \
				echo "ℹ️ Running in automated update mode - assuming nix-daemon is already running."; \
			fi; \
		else \
			if [ -d /run/systemd/system ] && [ -S /run/systemd/private ]; then \
				if systemctl is-active --quiet nix-daemon.service; then \
					echo "🐧 nix-daemon.service is already running. Skipping restart."; \
				else \
					echo "🐧 nix-daemon.service not running. Attempting to start..."; \
					$(SUDO) systemctl start nix-daemon.service; \
				fi; \
			else \
				echo "🏃‍♂️ systemd not detected as PID 1 or not fully operational. Nix daemon management via systemctl is skipped."; \
				echo "ℹ️ This environment might be using a single-user Nix installation, require manual daemon setup, or be inside a container without full systemd."; \
			fi; \
		fi; \
	else \
		echo "❌ Unsupported OS: $(OS)"; \
		exit 1; \
	fi
	@echo "⏳ Waiting for daemon to initialize..."
	@sleep 3
	@echo "✅ Nix daemon should now be active!"

.PHONY: nix-trust
nix-trust: ## Ensure current user is trusted by the Nix daemon.
	@if [ "$(OS)" = "Linux" ] && [ "$(NIX_USER_TRUSTED)" = "no" ] && [ "$$CI" != "true" ] && [ "$$IN_DOCKER" != "true" ]; then \
		echo "🔐 Adding $(NIX_USERNAME) to trusted-users in /etc/nix/nix.conf"; \
		if grep -q '^trusted-users' /etc/nix/nix.conf 2>/dev/null; then \
			$(SUDO) sed -i 's/^trusted-users.*/trusted-users = root $(NIX_USERNAME)/' /etc/nix/nix.conf; \
		else \
			echo "trusted-users = root $(NIX_USERNAME)" | $(SUDO) tee -a /etc/nix/nix.conf > /dev/null; \
		fi; \
		$(SUDO) systemctl restart nix-daemon.service; \
		echo "✅ $(NIX_USERNAME) is now a trusted Nix user"; \
	fi

.PHONY: nix-check
nix-check: ## Verify Nix environment setup.
	@echo "🔍 Verifying Nix environment setup for $(NIX_CONFIG_TYPE) on $(OS) $(ARCH) for USER=$(NIX_USERNAME)"
	@if [ "$(NIX_ENV)" = "not_found" ]; then \
		echo "❌ Nix environment not found. Please ensure Nix is installed and run:"; \
		exit 1; \
	fi
	@echo "✅ Nix environment found!"

.PHONY: nix-install
nix-install: ## Install Nix if not already installed.
	@if [ "$(NIX_ENV)" = "not_found" ]; then \
		echo "🚀 Installing Determinate Nix environment for $(NIX_CONFIG_TYPE) on $(OS) $(ARCH) for USER=$(NIX_USERNAME)"; \
		curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install --no-confirm; \
	fi
	@echo "✅ Nix environment installed!"

.PHONY: nix-relocate-store
nix-relocate-store: ## Relocate the Nix store to /mnt (CI-only, Linux runners).
	@if [ "$(OS)" != "Linux" ]; then \
		echo "🏃‍♂️ Nix store relocation is Linux-only. Skipping on $(OS)."; \
	elif [ "$$CI" != "true" ]; then \
		echo "🏃‍♂️ Nix store relocation only runs in CI. Skipping."; \
	elif ! mountpoint -q /mnt; then \
		echo "ℹ️ /mnt is not a separate mount. Leaving the Nix store on /."; \
	elif mountpoint -q /nix; then \
		echo "✅ /nix is already a separate mount. Skipping."; \
	elif [ -d /nix ] && [ -n "$$(ls -A /nix 2>/dev/null)" ]; then \
		echo "ℹ️ /nix already exists and is not empty. Leaving it alone."; \
	else \
		echo "💾 Relocating the Nix store to /mnt/nix..."; \
		$(SUDO) mkdir -p /mnt/nix /nix; \
		$(SUDO) mount --bind /mnt/nix /nix; \
		df -h /nix; \
		echo "✅ Nix store relocated to /mnt/nix"; \
	fi

##@ Nix

.PHONY: nix-update
nix-update: nix-connect nix-daemon-update nix-flake-update ## Upgrade Nix flake, build, and switch.

.PHONY: nix-backup
nix-backup: ## Backup configuration files.
	@echo "🗄️ Backing up configuration files for $(NIX_CONFIG_TYPE) on $(OS) $(ARCH) for USER=$(NIX_USERNAME)"
	@backup_dir="$$HOME/.config/backups/$(shell date +%Y%m%d_%H%M%S)"; \
	mkdir -p "$$backup_dir"; \
	if [ -d "$$HOME/.config" ]; then \
		cp -R "$$HOME/.config" "$$backup_dir/" 2>/dev/null || true; \
		echo "✅ Backup created at $$backup_dir"; \
	fi

.PHONY: nix-build
nix-build: nix-connect nix-trust ## Build Nix configuration.
	@echo "🏗️ Building Nix configuration for $(NIX_CONFIG_TYPE) on $(OS) $(ARCH) for USER=$(NIX_USERNAME)"
	@if [ "$$CI" = "true" ] || [ "$$IN_DOCKER" = "true" ]; then \
		echo "🤖 Running in CI/Docker environment"; \
		if [ "$(OS)" = "Darwin" ]; then \
			if [ -n "$(HOST)" ]; then \
				case " $(NIXOS_NAMED_HOSTS) " in \
					*" $(HOST) "*) \
						echo "Building named NixOS host: $(HOST)"; \
						HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#nixosConfigurations.$(HOST).config.system.build.toplevel $(NIX_FLAGS) --impure --no-update-lock-file --show-trace; \
						;; \
					*) \
						echo "Building named Darwin host: $(HOST)"; \
						HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#darwinConfigurations.$(HOST).system $(NIX_FLAGS) --impure --no-update-lock-file --show-trace; \
						;; \
				esac; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#darwinConfigurations.$(DETECTED_HOST).system $(NIX_FLAGS) --impure --no-update-lock-file --show-trace; \
			else \
				HOST=runner HOSTNAME=runner $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#$(NIX_CONFIG_TYPE).runner.system $(NIX_FLAGS) --impure --no-update-lock-file --show-trace; \
			fi; \
		elif [ "$(NIX_CONFIG_TYPE)" = "nixosConfigurations" ]; then \
			if [ -n "$(HOST)" ]; then \
				echo "Building named NixOS host: $(HOST)"; \
				$(SUDO) env HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- build --flake .#$(HOST) --impure --no-update-lock-file; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				$(SUDO) env HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- build --flake .#$(DETECTED_HOST) --impure --no-update-lock-file; \
			else \
				HOST=runner HOSTNAME=runner $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#nixosConfigurations.runner.config.system.build.toplevel $(NIX_FLAGS) --impure --no-update-lock-file --show-trace; \
			fi; \
		elif [ "$(NIX_CONFIG_TYPE)" = "homeConfigurations" ]; then \
			if [ -n "$(HOST)" ]; then \
				echo "Building named home config: $(HOST)"; \
				HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#homeConfigurations.$(HOST).activationPackage $(NIX_FLAGS) --impure --no-update-lock-file --show-trace; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#homeConfigurations.$(DETECTED_HOST).activationPackage $(NIX_FLAGS) --impure --no-update-lock-file --show-trace; \
			else \
				HOST=$(NIX_SYSTEM) HOSTNAME=$(NIX_SYSTEM) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#$(NIX_CONFIG_TYPE)."$(NIX_USERNAME)@$(NIX_SYSTEM)".activationPackage $(NIX_FLAGS) --impure --no-update-lock-file --show-trace; \
			fi; \
		else \
			echo "Unsupported OS $(OS) for non-CI build"; \
			exit 1; \
		fi; \
	else \
		if [ "$(NIX_SYSTEM)" = "unsupported" ]; then \
			echo "❌ Unsupported system architecture: $(OS) $(ARCH)"; \
			exit 1; \
		elif [ "$(OS)" = "Darwin" ]; then \
			if [ -n "$(HOST)" ]; then \
				case " $(NIXOS_NAMED_HOSTS) " in \
					*" $(HOST) "*) \
						echo "Building named NixOS host: $(HOST)"; \
						HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#nixosConfigurations.$(HOST).config.system.build.toplevel $(NIX_FLAGS) --impure --show-trace; \
						;; \
					*) \
						echo "Building named Darwin host: $(HOST)"; \
						HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#darwinConfigurations.$(HOST).system $(NIX_FLAGS) --impure --show-trace; \
						;; \
				esac; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#darwinConfigurations.$(DETECTED_HOST).system $(NIX_FLAGS) --impure --show-trace; \
			else \
				HOST=$(NIX_SYSTEM) HOSTNAME=$(NIX_SYSTEM) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#$(NIX_CONFIG_TYPE).$(NIX_SYSTEM).system $(NIX_FLAGS) --impure --show-trace; \
			fi; \
		elif [ "$(NIX_CONFIG_TYPE)" = "nixosConfigurations" ]; then \
			if [ -n "$(HOST)" ]; then \
				echo "Building named host: $(HOST)"; \
				$(SUDO) env HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- build --flake .#$(HOST) --impure --no-update-lock-file; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				$(SUDO) env HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- build --flake .#$(DETECTED_HOST) --impure --no-update-lock-file; \
			else \
				$(SUDO) env HOST=$(NIX_SYSTEM) HOSTNAME=$(NIX_SYSTEM) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- build --flake .#$(NIX_SYSTEM) --impure; \
			fi; \
		elif [ "$(NIX_CONFIG_TYPE)" = "homeConfigurations" ]; then \
			if [ -n "$(HOST)" ]; then \
				echo "Building named home config: $(HOST)"; \
				HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#homeConfigurations.$(HOST).activationPackage $(NIX_FLAGS) --impure --show-trace; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#homeConfigurations.$(DETECTED_HOST).activationPackage $(NIX_FLAGS) --impure --show-trace; \
			else \
				HOST=$(NIX_SYSTEM) HOSTNAME=$(NIX_SYSTEM) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#$(NIX_CONFIG_TYPE)."$(NIX_USERNAME)@$(NIX_SYSTEM)".activationPackage $(NIX_FLAGS) --impure --show-trace; \
			fi; \
		else \
			echo "Unsupported OS $(OS) for non-CI build"; \
			exit 1; \
		fi; \
	fi
	@echo "✅ Nix configuration built successfully!"

.PHONY: nix-daemon-update
nix-daemon-update: ## Upgrade Determinate Nix daemon to latest version.
	@if [ "$$CI" = "true" ] || [ "$$IN_DOCKER" = "true" ]; then \
		echo "⏭️ Skipping determinate-nixd upgrade in CI"; \
	else \
		echo "⬆️ Upgrading Determinate Nix daemon..."; \
		$(SUDO) determinate-nixd upgrade || true; \
	fi

.PHONY: nix-flake-check
nix-flake-check: ## Check Nix flake configuration.
	@echo "🔍 Checking Nix flake configuration..."
	@if [ "$(OS)" = "Darwin" ]; then \
		$(NIX_ALLOW_UNFREE) $(NIX_EXEC) flake check --all-systems --impure $(NIX_FLAGS); \
	else \
		$(NIX_ALLOW_UNFREE) $(NIX_EXEC) flake check --system $(NIX_SYSTEM) --impure $(NIX_FLAGS); \
	fi
	@echo "✅ Nix flake check completed successfully"

.PHONY: nix-flake-update
nix-flake-update: nix-connect ## Update flake.lock file.
	@echo "♻️ Refreshing flake.lock file..."
	@if [ "$$CI" = "true" ] || [ "$$IN_DOCKER" = "true" ] || [ "$$AUTOMATED_UPDATE" = "true" ]; then \
		echo "Bypassing flake update in CI/Docker/automated update"; \
	else \
		$(NIX_EXEC) flake update $(NIX_FLAGS); \
	fi
	@echo "✅ flake.lock updated!"

.PHONY: nix-format
nix-format: nix-format-clear-cache ## Format Nix files.
	@echo "🧹 Formatting Nix files..."
	@if $(NIX_EXEC) fmt -- --clear-cache; then \
		:; \
	else \
		nixfmt_bin=$$(command -v nixfmt 2>/dev/null || true); \
		if [ -z "$$nixfmt_bin" ]; then \
			set -- /nix/store/*-nixfmt-*/bin/nixfmt; \
			if [ -x "$$1" ]; then \
				nixfmt_bin=$$1; \
			fi; \
		fi; \
		if [ -z "$$nixfmt_bin" ]; then \
			echo "❌ nix fmt failed and no local nixfmt fallback is available"; \
			exit 1; \
		fi; \
		echo "⚠️ nix fmt unavailable; falling back to $$nixfmt_bin"; \
		git ls-files -z '*.nix' | xargs -0 -r "$$nixfmt_bin"; \
	fi
	@echo "✅ Formatting complete"

.PHONY: nix-format-clear-cache
nix-format-clear-cache: ## Clear Nix format cache.
	@echo "🧹 Clearing Nix cache..."
	@if $(NIX_EXEC) fmt -- --clear-cache >/dev/null 2>&1; then \
		echo "✅ Cache cleared"; \
	else \
		echo "⚠️ nix fmt cache clear unavailable; continuing without it"; \
	fi

.PHONY: nix-format-check
nix-format-check: ## Check Nix file formatting.
	@echo "🔍 Checking Nix file formatting..."
	@$(NIX_EXEC) fmt -- --clear-cache --fail-on-change
	@echo "✅ All Nix files are properly formatted"

.PHONY: nix-lint
nix-lint: ## Lint Nix files with statix from the flake/dev shell.
	@echo "🔍 Linting Nix files with statix..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command statix check .
	@echo "🔍 Checking for dead Nix code with deadnix..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command deadnix .
	@echo "✅ All Nix files pass lint checks"

.PHONY: nix-switch
nix-switch: ## Activate Nix configuration.
	@echo "🔧 Activating Nix configuration for $(NIX_CONFIG_TYPE) on $(OS) $(ARCH) for USER=$(NIX_USERNAME)"
	@if [ "$$CI" = "true" ] || [ "$$IN_DOCKER" = "true" ]; then \
		if [ "$(OS)" = "Darwin" ]; then \
			$(SUDO) env CI="$$CI" IN_DOCKER="$$IN_DOCKER" HOST=runner HOSTNAME=runner $(NIX_ALLOW_UNFREE) $(DARWIN_REBUILD) switch --flake .#runner --impure --no-update-lock-file; \
		elif [ "$(NIX_CONFIG_TYPE)" = "nixosConfigurations" ]; then \
			if [ -n "$(HOST)" ]; then \
				echo "Switching named host: $(HOST)"; \
				$(SUDO) env HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure --inputs-from . nixpkgs#nixos-rebuild -- switch --flake .#$(HOST) --no-update-lock-file || exit 0; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				$(SUDO) env HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure --inputs-from . nixpkgs#nixos-rebuild -- switch --flake .#$(DETECTED_HOST) --no-update-lock-file || exit 0; \
			else \
				echo "⏭️ NixOS switch skipped in CI as the runner is not a NixOS system"; \
				$(SUDO) env HOST=runner HOSTNAME=runner $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure --inputs-from . nixpkgs#nixos-rebuild -- switch --flake .#runner --no-update-lock-file || exit 0; \
			fi; \
		elif [ "$(NIX_CONFIG_TYPE)" = "homeConfigurations" ]; then \
			if [ "$$SKIP_HOME_MANAGER_SWITCH" = "true" ]; then \
				echo "⏭️ Home-manager switch skipped (SKIP_HOME_MANAGER_SWITCH=true)"; \
			elif [ -n "$(HOST)" ]; then \
				echo "Switching named home config: $(HOST)"; \
				HOST=$(HOST) HOSTNAME=$(HOST) USER=$(NIX_USERNAME) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure .#homeConfigurations.$(HOST).activationPackage; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) USER=$(NIX_USERNAME) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure .#homeConfigurations.$(DETECTED_HOST).activationPackage; \
			else \
				HOST=$(NIX_SYSTEM) HOSTNAME=$(NIX_SYSTEM) USER=$(NIX_USERNAME) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure .#$(NIX_CONFIG_TYPE)."$(NIX_USERNAME)@$(NIX_SYSTEM)".activationPackage; \
			fi; \
		else \
			echo "Unsupported OS $(OS) for non-CI switch"; \
			exit 1; \
		fi; \
	else \
		if [ "$(NIX_SYSTEM)" = "unsupported" ]; then \
			echo "❌ Unsupported system architecture: $(OS) $(ARCH)"; \
			exit 1; \
		elif [ "$(OS)" = "Darwin" ]; then \
			if [ -n "$(HOST)" ]; then \
				echo "Switching named host: $(HOST)"; \
				HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(SUDO) $(DARWIN_REBUILD) switch --flake "$(CURDIR)#$(HOST)" --impure; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(SUDO) $(DARWIN_REBUILD) switch --flake "$(CURDIR)#$(DETECTED_HOST)" --impure; \
			else \
				HOST=$(NIX_SYSTEM) HOSTNAME=$(NIX_SYSTEM) $(NIX_ALLOW_UNFREE) $(SUDO) $(DARWIN_REBUILD) switch --flake "$(CURDIR)#$(NIX_SYSTEM)" --impure; \
			fi; \
		elif [ "$(NIX_CONFIG_TYPE)" = "nixosConfigurations" ]; then \
			if [ -n "$(HOST)" ]; then \
				echo "Switching named host: $(HOST)"; \
				$(SUDO) env HOST=$(HOST) HOSTNAME=$(HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- switch --flake .#$(HOST) --impure; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				$(SUDO) env HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- switch --flake .#$(DETECTED_HOST) --impure; \
			else \
				$(SUDO) env HOST=$(NIX_SYSTEM) HOSTNAME=$(NIX_SYSTEM) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- switch --flake .#$(NIX_SYSTEM) --impure; \
			fi; \
		elif [ "$(NIX_CONFIG_TYPE)" = "homeConfigurations" ]; then \
			if [ -n "$(HOST)" ]; then \
				echo "Switching named home config: $(HOST)"; \
				HOST=$(HOST) HOSTNAME=$(HOST) USER=$(NIX_USERNAME) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure .#homeConfigurations.$(HOST).activationPackage; \
			elif [ -n "$(DETECTED_HOST)" ]; then \
				echo "Auto-detected host: $(DETECTED_HOST)"; \
				HOST=$(DETECTED_HOST) HOSTNAME=$(DETECTED_HOST) USER=$(NIX_USERNAME) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure .#homeConfigurations.$(DETECTED_HOST).activationPackage; \
			else \
				HOST=$(NIX_SYSTEM) HOSTNAME=$(NIX_SYSTEM) USER=$(NIX_USERNAME) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure .#$(NIX_CONFIG_TYPE)."$(NIX_USERNAME)@$(NIX_SYSTEM)".activationPackage; \
			fi; \
		else \
			echo "Unsupported OS $(OS) for non-CI switch"; \
			exit 1; \
		fi; \
	fi
	@echo "✅ Nix configuration activated successfully!"

.PHONY: nix-switch-vm
nix-switch-vm: ## Switch NixOS configuration in VM.
	@if [ ! -f "./result/bin/run-nixos-vm" ]; then \
		echo "❌ VM binary not found at ./result/bin/run-nixos-vm"; \
		exit 0; \
	fi; \
	export QEMU_OPTS="-m 4096 -smp 2"; \
	printf "sleep 5\nmkdir -p /tmp/test && cd /tmp/test\ncp -r /mnt/shared/* .\n$(NIX_EXEC) run $(NIX_FLAGS) --inputs-from . nixpkgs#nixos-rebuild -- switch --flake .#runner --no-update-lock-file\npoweroff\n" > vm_commands.txt; \
	timeout 600 ./result/bin/run-nixos-vm -nographic < vm_commands.txt || exit 1; \
	rm -f vm_commands.txt

##@ Nix Offline Mode

.PHONY: nix-build-offline 
nix-build-offline: ## Build Nix configuration in offline mode.
	@echo "🏗️ Building Nix configuration in offline mode"
	@if [ "$(OS)" = "Darwin" ]; then \
		NIX_OFFLINE=1 $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#darwinConfigurations.galactica.system $(NIX_FLAGS) --impure --no-update-lock-file --offline --show-trace; \
	elif [ "$(NIX_CONFIG_TYPE)" = "nixosConfigurations" ]; then \
		NIX_OFFLINE=1 $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#nixosConfigurations.runner.config.system.build.toplevel $(NIX_FLAGS) --impure --no-update-lock-file --offline --show-trace; \
	elif [ "$(NIX_CONFIG_TYPE)" = "homeConfigurations" ]; then \
		NIX_OFFLINE=1 $(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#$(NIX_CONFIG_TYPE)."$(NIX_USERNAME)@$(NIX_SYSTEM)".activationPackage $(NIX_FLAGS) --impure --no-update-lock-file --offline --show-trace; \
	else \
		echo "Unsupported OS $(OS) for offline build"; \
		exit 1; \
	fi
	@echo "✅ Nix configuration built successfully in offline mode!"

.PHONY: nix-switch-offline
nix-switch-offline: ## Activate Nix configuration in offline mode.
	@echo "🔧 Activating Nix configuration in offline mode"
	@if [ "$(OS)" = "Darwin" ]; then \
		NIX_OFFLINE=1 $(SUDO) $(NIX_ALLOW_UNFREE) $(DARWIN_REBUILD) switch --flake .#galactica --impure --offline; \
	elif [ "$(NIX_CONFIG_TYPE)" = "nixosConfigurations" ]; then \
		NIX_OFFLINE=1 $(SUDO) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure --inputs-from . nixpkgs#nixos-rebuild -- switch --flake .#runner --no-update-lock-file --offline || exit 0; \
	elif [ "$(NIX_CONFIG_TYPE)" = "homeConfigurations" ]; then \
		NIX_OFFLINE=1 USER=$(NIX_USERNAME) $(SUDO) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) run $(NIX_FLAGS) --impure .#$(NIX_CONFIG_TYPE)."$(NIX_USERNAME)@$(NIX_SYSTEM)".activationPackage --offline; \
	else \
		echo "Unsupported OS $(OS) for offline switch"; \
		exit 1; \
	fi
	@echo "✅ Nix configuration activated successfully in offline mode!"

.PHONY: nix-setup-offline
nix-setup-offline: ## Set up offline environment.
	@echo "🔧 Setting up offline environment"
	@mkdir -p ~/.cache/nix
	@echo "✅ Offline environment setup complete"

##@ Offline Mode

##@ Named Hosts Specific Targets

define MAKE_NIXOS_HOST_BUILD_TARGET
.PHONY: build-$(1)
build-$(1): ## Build the $(1) named host configuration.
	@$(MAKE) build HOST=$(1)
endef

define MAKE_NIXOS_HOST_ISO_TARGET
.PHONY: build-$(1)-iso
build-$(1)-iso: ## Build the $(1) named host live/install ISO.
	@$(MAKE) build-iso HOST=$(1)
endef

$(foreach host,$(NIXOS_NAMED_HOSTS),$(eval $(call MAKE_NIXOS_HOST_BUILD_TARGET,$(host))))
$(foreach host,$(ISO_NAMED_HOSTS),$(eval $(call MAKE_NIXOS_HOST_ISO_TARGET,$(host))))

.PHONY: build-vm
build-vm: ## Build a named host VM launcher (set HOST=<name>, e.g. make build-vm HOST=viper).
	@host="$(HOST)"; \
	if [ -z "$$host" ]; then \
		host="$(DETECTED_HOST)"; \
	fi; \
	if [ -z "$$host" ]; then \
		echo "❌ No HOST specified and no named host auto-detected"; \
		exit 1; \
	fi; \
	echo "🏗️ Building VM for $$host"; \
	$(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#nixosConfigurations.$$host.config.system.build.vm $(NIX_FLAGS) --impure --show-trace

.PHONY: run-vm
run-vm: ## Run a named host VM launcher (set HOST=<name>, e.g. make run-vm HOST=viper).
	@host="$(HOST)"; \
	if [ -z "$$host" ]; then \
		host="$(DETECTED_HOST)"; \
	fi; \
	if [ -z "$$host" ]; then \
		echo "❌ No HOST specified and no named host auto-detected"; \
		exit 1; \
	fi; \
	$(MAKE) build-vm HOST="$$host"; \
	script=$$(find ./result/bin -maxdepth 1 -type f \( -name 'run-*-vm' -o -name 'run-nixos-vm' \) | head -n 1); \
	if [ -z "$$script" ]; then \
		echo "❌ Could not find a VM launcher under ./result/bin"; \
		exit 1; \
	fi; \
	"$$script"

.PHONY: build-iso
build-iso: ## Build a named host live/install ISO and copy it to ./<host>.iso (set HOST=<name>, e.g. make build-iso HOST=viper).
	@set -e; \
	host="$(HOST)"; \
	if [ -z "$$host" ]; then \
		host="$(DETECTED_HOST)"; \
	fi; \
	if [ -z "$$host" ]; then \
		echo "❌ No HOST specified and no named host auto-detected"; \
		exit 1; \
	fi; \
	echo "💿 Building ISO for $$host"; \
	$(NIX_ALLOW_UNFREE) $(NIX_EXEC) build .#nixosConfigurations.$$host"Iso".config.system.build.isoImage $(NIX_FLAGS) --impure --show-trace; \
	iso_path=$$(bash ./scripts/find-built-iso.sh ./result); \
	if [ -z "$$iso_path" ]; then \
		echo "❌ Could not find a built ISO under ./result"; \
		exit 1; \
	fi; \
	cp -f "$$iso_path" "./$$host.iso"; \
	echo "✅ Copied $$iso_path to ./$$host.iso"

.PHONY: switch-%
switch-%: ## Switch to a named host configuration (e.g., make switch-galactica).
	@$(MAKE) nix-switch HOST=$*

.PHONY: encrypt-key-%
encrypt-key-%: ## Encrypt a key for a named host (e.g., make encrypt-key-galactica KEY_FILE=~/.ssh/id_ed25519).
	@$(MAKE) encrypt-key HOST=$* KEY_FILE=$(KEY_FILE)

.PHONY: decrypt-key-%
decrypt-key-%: ## Decrypt a key for a named host (e.g., make decrypt-key-galactica KEY_FILE=id_ed25519).
	@$(MAKE) decrypt-key HOST=$* KEY_FILE=$(KEY_FILE)

.PHONY: rekey-%
rekey-%: ## Rekey all secrets for a named host (e.g., make rekey-galactica).
	@$(MAKE) rekey HOST=$*

##@ Agenix Secrets Management

.PHONY: encrypt-key
encrypt-key: ## Encrypt a key file for a host (requires HOST and KEY_FILE variables).
	@if [ -z "$(HOST)" ]; then \
		echo "❌ HOST variable is not set. Usage: make encrypt-key HOST=<hostname> KEY_FILE=<path_to_key>"; \
		exit 1; \
	fi
	@if [ -z "$(KEY_FILE)" ]; then \
		echo "❌ KEY_FILE variable is not set. Usage: make encrypt-key HOST=<hostname> KEY_FILE=<path_to_key>"; \
		exit 1; \
	fi
	@echo "🔐 Encrypting $(KEY_FILE) for host $(HOST)..."
	@cd named-hosts/$(HOST) && mkdir -p keys && cat $(KEY_FILE) | agenix -e keys/$(shell basename $(KEY_FILE)).age
	@echo "✅ Key encrypted to named-hosts/$(HOST)/keys/$(shell basename $(KEY_FILE)).age"

.PHONY: decrypt-key
decrypt-key: ## Decrypt a key file for a host (requires HOST variable, optional KEY_FILE).
	@if [ -z "$(HOST)" ]; then \
		echo "❌ HOST variable is not set. Usage: make decrypt-key HOST=<hostname> KEY_FILE=<path_to_key>"; \
		exit 1; \
	fi
	@if [ -z "$(KEY_FILE)" ]; then \
		KEY_FILE="id_ed25519"; \
	fi
	@echo "🔓 Decrypting keys/$(KEY_FILE).age for host $(HOST)..."
	@cd named-hosts/$(HOST) && agenix -d keys/$(KEY_FILE).age

.PHONY: rekey
rekey: ## Rekey all secrets for a host (requires HOST variable).
	@if [ -z "$(HOST)" ]; then \
		echo "❌ HOST variable is not set. Usage: make rekey HOST=<hostname>"; \
		exit 1; \
	fi
	@echo "🔑 Rekeying all secrets for host $(HOST)..."
	@cd named-hosts/$(HOST) && agenix --rekey
	@echo "✅ Rekeying complete for $(HOST)."

##@ Shell Installation

.PHONY: shell-install
shell-install: ## Set up Fish shell as default shell.
	@echo "🐠 Setting up Fish shell..."
	@if command -v fish > /dev/null; then \
		fish_path=$$(command -v fish); \
		if ! grep -q "$$fish_path" /etc/shells; then \
			echo "Adding $$fish_path to /etc/shells..."; \
			echo $$fish_path | $(SUDO) tee -a /etc/shells; \
		fi; \
		if [ "$$(basename "$$SHELL")" != "fish" ]; then \
			echo "Changing default shell to Fish shell..."; \
			chsh -s $$fish_path; \
			echo "✅ Default shell changed to Fish. Please log out and back in for changes to take effect."; \
		else \
			echo "✅ Fish is already the default shell."; \
		fi; \
	else \
		echo "⚠️ Fish shell not found. Skipping Fish setup."; \
	fi


##@ Docker

.PHONY: docker-build
docker-build: ## Build Docker image.
	@echo "🐳 Building Docker image: $(DOCKER_IMAGE_LATEST) and $(DOCKER_IMAGE_TAGGED)..."
	@docker build -t $(DOCKER_IMAGE_LATEST) -t $(DOCKER_IMAGE_TAGGED) -f Dockerfile .
	@echo "✅ Docker image built: $(DOCKER_IMAGE_LATEST) and $(DOCKER_IMAGE_TAGGED)"

.PHONY: docker-relocate-root
docker-relocate-root: ## Relocate the Docker data root to /mnt (CI-only, Linux runners).
	@if [ "$(OS)" != "Linux" ]; then \
		echo "🏃‍♂️ Docker data root relocation is Linux-only. Skipping on $(OS)."; \
	elif [ "$$CI" != "true" ]; then \
		echo "🏃‍♂️ Docker data root relocation only runs in CI. Skipping."; \
	elif ! mountpoint -q /mnt; then \
		echo "ℹ️ /mnt is not a separate mount. Leaving the Docker data root on /."; \
	else \
		echo "🐳 Relocating the Docker data root to /mnt/docker..."; \
		$(SUDO) mkdir -p /mnt/docker /etc/docker; \
		tmp_daemon=$$(mktemp); \
		if [ -s /etc/docker/daemon.json ]; then \
			jq '. + {"data-root": "/mnt/docker"}' /etc/docker/daemon.json > "$$tmp_daemon"; \
		else \
			echo '{"data-root": "/mnt/docker"}' > "$$tmp_daemon"; \
		fi; \
		chmod 0644 "$$tmp_daemon"; \
		$(SUDO) mv -f "$$tmp_daemon" /etc/docker/daemon.json; \
		$(SUDO) systemctl restart docker; \
		docker info -f 'Docker root dir: {{ .DockerRootDir }}'; \
		echo "✅ Docker data root relocated to /mnt/docker"; \
	fi

##@ Neovim

.PHONY: neovim-dev
neovim-dev: ## Set up local Neovim development environment.
	@echo "🔧 Setting up local Neovim development environment..."
	@if [ -L "$(HOME)/.config/nvim" ]; then \
		rm "$(HOME)/.config/nvim"; \
	fi
	@mkdir -p "$(HOME)/.config/nvim"
	@if [ -L "$(HOME)/.config/nvim/lua" ] || [ -d "$(HOME)/.config/nvim/lua" ]; then \
		rm -rf "$(HOME)/.config/nvim/lua"; \
	fi
	@ln -sf "$(PWD)/home-manager/programs/neovim/init.lua" "$(HOME)/.config/nvim/init.lua"
	@ln -sf "$(PWD)/home-manager/programs/neovim/lua" "$(HOME)/.config/nvim/lua"
	@rm -f "$(HOME)/.config/nvim/nvim-pack-lock.json"
	@cp "$(PWD)/home-manager/programs/neovim/nvim-pack-lock.json" "$(HOME)/.config/nvim/nvim-pack-lock.json"
	@echo "✅ Local Neovim development environment ready"
	@echo "🚧 To restore the Nix-managed version, run 'make switch'"

.PHONY: neovim-sync
neovim-sync: neovim-update ## Sync Neovim plugins.
	@echo "🔄 Syncing neovim plugins..."
	@nvim --headless +"lua vim.cmd('source ' .. vim.fn.stdpath('config') .. '/init.lua')" +qa
	@echo "✅ Neovim plugins synced"

.PHONY: neovim-update
neovim-update: ## Update Neovim plugins.
	@echo "📦 Updating neovim plugins..."
	@mkdir -p ~/.config/nvim
	@if [ -L "$(HOME)/.config/nvim/lua" ] || [ -d "$(HOME)/.config/nvim/lua" ]; then \
		rm -rf "$(HOME)/.config/nvim/lua"; \
	fi
	@ln -sf "$(PWD)/home-manager/programs/neovim/init.lua" ~/.config/nvim/init.lua
	@ln -sf "$(PWD)/home-manager/programs/neovim/lua" ~/.config/nvim/lua
	@rm -f ~/.config/nvim/nvim-pack-lock.json
	@cp "$(PWD)/home-manager/programs/neovim/nvim-pack-lock.json" ~/.config/nvim/nvim-pack-lock.json
	@nvim --headless +"lua vim.pack.update()" +qa
	@echo "✅ Neovim plugins updated"

.PHONY: neovim-test
neovim-test: ## Run Neovim tests using plenary.nvim.
	@echo "🧪 Running Neovim tests..."
	@$(PWD)/home-manager/programs/neovim/run_tests.sh
	@echo "✅ Neovim tests completed"

.PHONY: neovim-test-dev
neovim-test-dev: ## Run Neovim tests inside the Nix dev shell (mirrors CI).
	@echo "🧪 Running Neovim tests inside the Nix dev shell..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command $(MAKE) neovim-test

##@ Lua

.PHONY: lua-check
lua-check: lua-check-neovim lua-check-hammerspoon ## Check all Lua configurations (Neovim and Hammerspoon).
	@echo "✅ All Lua configurations validated"

.PHONY: lua-check-neovim
lua-check-neovim: ## Check Neovim configuration.
	@echo "🔍 Checking Neovim configuration..."
	@if ! command -v nvim >/dev/null 2>&1; then \
		echo "⚠️  Neovim is not installed or not in PATH"; \
		exit 1; \
	fi
	@NVIM_CONFIG="$(PWD)/home-manager/programs/neovim/init.lua"; \
	if [ ! -f "$$NVIM_CONFIG" ]; then \
		echo "⚠️  Could not find Neovim configuration at $$NVIM_CONFIG"; \
		exit 1; \
	fi
	@echo "📝 Validating Neovim configuration syntax..."
	@echo "📦 Installing plugins..."
	@log=$$(mktemp); trap 'rm -f "$$log"' EXIT; \
	nvim -u "$(PWD)/home-manager/programs/neovim/init.lua" --headless +"lua vim.pack.update()" +qa 2>&1 | tee "$$log"; \
	if grep -q "^E[0-9]\|^Error\|module .* not found" "$$log"; then \
		echo "❌ Neovim plugin installation has errors"; \
		exit 1; \
	fi
	@bash $(PWD)/scripts/build-neovim-plugins.sh
	@echo "🌳 Installing and verifying configured Treesitter parsers..."
	@log=$$(mktemp); trap 'rm -f "$$log"' EXIT; \
	nvim -u "$(PWD)/home-manager/programs/neovim/init.lua" --headless \
		-l "$(PWD)/home-manager/programs/neovim/verify_parsers.lua" 2>&1 | tee "$$log"; \
	if grep -q "^E[0-9]\|^Error\|module .* not found" "$$log"; then \
		echo "❌ Treesitter parser verification has errors"; \
		exit 1; \
	fi
	@log=$$(mktemp); trap 'rm -f "$$log"' EXIT; \
	nvim -u "$(PWD)/home-manager/programs/neovim/init.lua" --headless -c "qa" 2>&1 | tee "$$log"; \
	if grep -qE '^E[0-9]|^Error|module .* not found' "$$log"; then \
		echo "❌ Neovim configuration has errors"; \
		exit 1; \
	fi
	@echo "🔑 Checking for keymap conflicts..."
	@TMPFILE=$$(mktemp /tmp/nvim-keymap-check-XXXXXX.lua); \
	OVERLAPS=$$(nvim -u "$(PWD)/home-manager/programs/neovim/init.lua" --headless "$$TMPFILE" \
		-c "checkhealth which-key" -c "qa" 2>&1 | grep "WARNING" | grep -i "overlaps with"); \
	rm -f "$$TMPFILE"; \
	if [ -n "$$OVERLAPS" ]; then \
		echo "❌ Keymap overlaps found:"; \
		echo "$$OVERLAPS"; \
		exit 1; \
	else \
		echo "✅ No keymap overlaps"; \
	fi
	@echo "✅ Neovim configuration is valid"

.PHONY: lua-check-neovim-dev
lua-check-neovim-dev: ## Run the Neovim Lua check inside the Nix dev shell (mirrors CI).
	@echo "🧪 Running Neovim Lua check inside the Nix dev shell..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command $(MAKE) lua-check-neovim

.PHONY: lua-check-hammerspoon
lua-check-hammerspoon: ## Check Hammerspoon configuration.
	@echo "🔍 Checking Hammerspoon configuration..."
	@HAMMERSPOON_CONFIG="$(PWD)/config/hammerspoon/init.lua"; \
	if [ ! -f "$$HAMMERSPOON_CONFIG" ]; then \
		echo "⚠️  Could not find Hammerspoon configuration at $$HAMMERSPOON_CONFIG"; \
		exit 1; \
	fi
	@echo "📝 Validating Hammerspoon configuration syntax..."
	@if command -v lua >/dev/null 2>&1; then \
		lua -e "assert(loadfile('$(PWD)/config/hammerspoon/init.lua'))" && \
		echo "✅ Hammerspoon configuration is valid" || \
		(echo "❌ Hammerspoon configuration has syntax errors" && exit 1); \
	elif command -v nix >/dev/null 2>&1; then \
		nix run nixpkgs#lua -- -e "assert(loadfile('$(PWD)/config/hammerspoon/init.lua'))" && \
		echo "✅ Hammerspoon configuration is valid" || \
		(echo "❌ Hammerspoon configuration has syntax errors" && exit 1); \
	else \
		echo "⚠️  Neither lua nor nix is available for syntax checking"; \
		exit 1; \
	fi

.PHONY: lua-check-hammerspoon-dev
lua-check-hammerspoon-dev: ## Run the Hammerspoon Lua check inside the Nix dev shell (mirrors CI).
	@echo "🧪 Running Hammerspoon Lua check inside the Nix dev shell..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command $(MAKE) lua-check-hammerspoon

##@ Launchd Services

.PHONY: launchctl
launchctl: launchctl-screenshot-clipboard launchctl-brew-upgrader launchctl-openclaw launchctl-cliproxyapi launchctl-code-syncer launchctl-docker-postgres launchctl-dotfiles-updater launchctl-neverssl-keepalive launchctl-ollama launchctl-roborev launchctl-tmux-session-logger ## Restart all launchd agents.

.PHONY: launchctl-screenshot-clipboard
launchctl-screenshot-clipboard: ## Restore and verify screenshot clipboard auto-copy.
	@bash home-manager/services/screenshot-clipboard/ensure-loaded.sh

.PHONY: launchctl-brew-upgrader
launchctl-brew-upgrader: ## Restart brew-updater launchd agent.
	@echo "🔄 Restarting brew-updater..."
	@launchctl unload ~/Library/LaunchAgents/org.nix-community.home.brew-updater.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/org.nix-community.home.brew-updater.plist
	@echo "✅ brew-updater restarted"

.PHONY: launchctl-cliproxyapi
launchctl-cliproxyapi: ## Restart cliproxyapi launchd agent.
	@echo "🔄 Restarting cliproxyapi..."
	@launchctl unload ~/Library/LaunchAgents/org.nix-community.home.cliproxyapi.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/org.nix-community.home.cliproxyapi.plist
	@echo "✅ cliproxyapi restarted"

.PHONY: launchctl-code-syncer
launchctl-code-syncer: ## Restart code-syncer launchd agent.
	@echo "🔄 Restarting code-syncer..."
	@launchctl unload ~/Library/LaunchAgents/org.nix-community.home.code-syncer.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/org.nix-community.home.code-syncer.plist
	@echo "✅ code-syncer restarted"

.PHONY: launchctl-dotfiles-updater
launchctl-dotfiles-updater: ## Restart dotfiles-updater launchd agent.
	@echo "🔄 Restarting dotfiles-updater..."
	@launchctl unload ~/Library/LaunchAgents/org.nix-community.home.dotfiles-updater.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/org.nix-community.home.dotfiles-updater.plist
	@echo "✅ dotfiles-updater restarted"

.PHONY: launchctl-openclaw
launchctl-openclaw: ## Restart OpenClaw gateway launchd agent.
	@echo "🔄 Restarting openclaw..."
	@launchctl unload ~/Library/LaunchAgents/bot.molt.gateway.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/bot.molt.gateway.plist
	@echo "✅ openclaw restarted"

.PHONY: launchctl-neverssl-keepalive
launchctl-neverssl-keepalive: ## Restart neverssl-keepalive launchd agent.
	@echo "🔄 Restarting neverssl-keepalive..."
	@launchctl unload ~/Library/LaunchAgents/org.nix-community.home.neverssl-keepalive.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/org.nix-community.home.neverssl-keepalive.plist
	@echo "✅ neverssl-keepalive restarted"

.PHONY: launchctl-docker-postgres
launchctl-docker-postgres: ## Restart docker-postgres launchd agent.
	@echo "🔄 Restarting docker-postgres..."
	@launchctl unload ~/Library/LaunchAgents/org.nix-community.home.docker-postgres.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/org.nix-community.home.docker-postgres.plist
	@echo "✅ docker-postgres restarted"

.PHONY: launchctl-ollama
launchctl-ollama: ## Restart ollama launchd agent.
	@echo "🔄 Restarting ollama..."
	@launchctl unload ~/Library/LaunchAgents/org.nix-community.home.ollama.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/org.nix-community.home.ollama.plist
	@echo "✅ ollama restarted"

.PHONY: launchctl-roborev
launchctl-roborev: ## Restart roborev launchd agent.
	@echo "🔄 Restarting roborev..."
	@if [ "$(DETECTED_HOST)" = "galactica" ] || [ "$(HOST)" = "galactica" ]; then \
		launchctl unload ~/Library/LaunchAgents/org.nix-community.home.roborev.plist 2>/dev/null || true; \
		sleep 3; \
		launchctl load ~/Library/LaunchAgents/org.nix-community.home.roborev.plist; \
	else \
		echo "Skipping roborev launchd agent (host not galactica)"; \
	fi
	@echo "✅ roborev restarted"

.PHONY: launchctl-tmux-session-logger
launchctl-tmux-session-logger: ## Restart tmux-session-logger launchd agent.
	@echo "🔄 Restarting tmux-session-logger..."
	@launchctl unload ~/Library/LaunchAgents/org.nix-community.home.tmux-session-logger.plist 2>/dev/null || true
	@sleep 3
	@launchctl load ~/Library/LaunchAgents/org.nix-community.home.tmux-session-logger.plist
	@echo "✅ tmux-session-logger restarted"

##@ Systemd Services (Linux)

.PHONY: systemctl
systemctl: systemctl-docker systemctl-cliproxyapi systemctl-cpa-manager-plus systemctl-crabbox systemctl-code-syncer systemctl-docker-postgres systemctl-dotfiles-updater systemctl-hermes systemctl-make-updater systemctl-neverssl-keepalive systemctl-noctalia-shell systemctl-obsidian systemctl-ollama systemctl-openclaw systemctl-paperclip systemctl-roborev systemctl-t3-connect systemctl-tmux-session-logger ## Restart all systemd user services.

.PHONY: systemctl-t3-connect
systemctl-t3-connect: t3-linger ## Restart the t3-connect timer and run it once.
	@echo "🔄 Restarting t3-connect..."
	@systemctl --user daemon-reload
	@systemctl --user restart t3-connect.timer || true
	@systemctl --user start t3-connect.service || true
	@echo "✅ t3-connect restarted"

.PHONY: t3-export-prefs
t3-export-prefs: ## Export local T3 Code model preferences (favorites, hidden/ordered models, selections) into dotfiles.
	@bash ./scripts/t3-export-prefs.sh

.PHONY: t3-linger
t3-linger: ## Enable systemd lingering so user timers survive reboot without a login session.
	@set -eu; \
	if [ "$(OS)" != "Linux" ]; then \
		echo "⏭️ Lingering is Linux-only, skipped"; \
		exit 0; \
	fi; \
	user="$$(id -un)"; \
	if [ "$$(loginctl show-user "$$user" -p Linger --value 2>/dev/null || echo no)" = "yes" ]; then \
		echo "✅ Lingering already enabled for $$user"; \
		exit 0; \
	fi; \
	echo "🔧 Enabling lingering for $$user..."; \
	loginctl enable-linger "$$user" 2>/dev/null \
		|| $(SUDO) loginctl enable-linger "$$user" \
		|| { echo "❌ Could not enable lingering for $$user"; exit 1; }; \
	echo "✅ Lingering enabled for $$user"

.PHONY: t3-service
t3-service: t3-linger ## Install/repair the T3 background server so the client never cold-starts it.
	@set -eu; \
	if [ "$(OS)" != "Linux" ]; then \
		echo "⏭️ T3 background service is Linux-only, skipped"; \
		exit 0; \
	fi; \
	T3_BIN="$$(command -v t3 || true)"; \
	if [ -z "$$T3_BIN" ]; then \
		echo "❌ t3 is not installed (expected from package.json npm globals)"; \
		exit 1; \
	fi; \
	echo "🔧 Installing T3 background service..."; \
	NIX_NODE_BIN=""; \
	for c in "$$HOME/.nix-profile/bin/node" "/etc/profiles/per-user/$$(id -un)/bin/node" "/run/current-system/sw/bin/node"; do \
		[ -x "$$c" ] || continue; \
		case "$$(readlink -f "$$c")" in /nix/store/*) NIX_NODE_BIN="$$(dirname "$$c")"; break ;; esac; \
	done; \
	if [ -n "$$NIX_NODE_BIN" ]; then \
		echo "   pinning the service to the nix node at $$NIX_NODE_BIN"; \
	else \
		echo "   no nix node found; leaving the service on the default node"; \
	fi; \
	STATE="$${T3CODE_HOME:-$$HOME/.t3}/runtime/service-state.json"; \
	if [ -f "$$STATE" ] && grep -qE '"protocol": ([4-9]|[1-9][0-9]+)[^0-9]' "$$STATE"; then \
		echo "✅ T3 launcher already supports protocol 4+; leaving the service to the desktop client"; \
	else \
		echo "🔧 Bootstrapping a protocol-4 T3 launcher..."; \
		npx --yes t3@nightly service install \
			|| npx --yes t3@nightly service update; \
	fi; \
	systemctl --user daemon-reload; \
	systemctl --user enable --now t3code.service; \
	echo "🔧 Building native modules for the service runtime..."; \
	$(MAKE) systemctl-t3-connect; \
	systemctl --user restart t3code.service; \
	PATH="$${NIX_NODE_BIN:+$$NIX_NODE_BIN:}$$PATH" "$$T3_BIN" service status

.PHONY: systemctl-docker
systemctl-docker: ## Start Docker daemon.
	@echo "🐳 Starting Docker..."
	@docker-setup || true
	@echo "✅ Docker started"

.PHONY: systemctl-cliproxyapi
systemctl-cliproxyapi: ## Reload cliproxyapi config in place (starts it if stopped).
	@echo "🔄 Reloading cliproxyapi..."
	@systemctl --user daemon-reload
	@systemctl --user reload-or-restart cliproxyapi.service || true
	@echo "✅ cliproxyapi reloaded"

.PHONY: systemctl-cpa-manager-plus
systemctl-cpa-manager-plus: ## Restart CPA Manager Plus systemd user service.
	@echo "🔄 Restarting CPA Manager Plus..."
	@if [ "$(DETECTED_HOST)" = "kyber" ] || [ "$(HOST)" = "kyber" ]; then \
		systemctl --user daemon-reload; \
		systemctl --user restart cpa-manager-plus.service; \
	else \
		echo "Skipping cpa-manager-plus.service (host not kyber)"; \
	fi
	@echo "✅ CPA Manager Plus restarted"

# Pulling while the old containers still serve keeps each outage to the
# container swap. CLIProxyAPI hands new ingress connections to a standby while
# it restarts, falling back to an in-place restart without passwordless
# iptables. CPA Manager Plus reads from CLIProxyAPI, so it goes second.
.PHONY: cliproxy-update
cliproxy-update: ## Pull CLIProxyAPI (and CPA Manager Plus on kyber) images and restart whichever changed.
	@target_host="$(HOST)"; \
	if [ -z "$$target_host" ]; then target_host="$(DETECTED_HOST)"; fi; \
	if [ "$$target_host" != "kyber" ] && [ "$$target_host" != "beskar" ]; then \
		echo "⏭️ Skipping cliproxy-update (host not kyber or beskar)"; \
		exit 0; \
	fi; \
	if [ -f "$$HOME/dotfiles/.env" ]; then set -a; . "$$HOME/dotfiles/.env"; set +a; fi; \
	restart_if_changed() { \
		name="$$1"; image="$$2"; port="$$3"; \
		echo "📥 Pulling $$image..."; \
		docker pull -q "$$image" >/dev/null || return 1; \
		if [ "$$(docker inspect -f '{{.Image}}' "$$name" 2>/dev/null)" = "$$(docker image inspect -f '{{.Id}}' "$$image")" ]; then \
			echo "✅ $$name already runs the latest $$image"; \
			return 0; \
		fi; \
		if [ "$$name" = cliproxyapi ]; then \
			bash "$(CURDIR)/home-manager/services/cliproxyapi/scripts/swap.sh" "$$image"; \
			return; \
		fi; \
		echo "🔄 Restarting $$name..."; \
		systemctl --user restart "$$name.service" || return 1; \
		for _ in $$(seq 1 60); do \
			if curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$$port/"; then \
				echo "✅ $$name is serving on :$$port"; \
				return 0; \
			fi; \
			sleep 1; \
		done; \
		echo "❌ $$name did not come back on :$$port" >&2; \
		return 1; \
	}; \
	restart_if_changed cliproxyapi "$${CLIPROXYAPI_IMAGE:-eceasy/cli-proxy-api:latest@sha256:e82783f73cfa5032d0b8f6c028117574b2d1c2ddca22b3f00aff41708d3e03ac}" 8317 && \
	if [ "$$target_host" = "kyber" ]; then \
		restart_if_changed cpa-manager-plus "$${CPA_MANAGER_PLUS_IMAGE:-seakee/cpa-manager-plus:latest@sha256:48fb5c65b2438575a74a589332f185182889cc30efe438f0e76578885cd14f11}" 18317; \
	fi

.PHONY: systemctl-crabbox
systemctl-crabbox: ## Restart Crabbox PostgreSQL and coordinator systemd user services.
	@echo "🔄 Restarting Crabbox..."
	@if [ "$(DETECTED_HOST)" = "kyber" ] || [ "$(HOST)" = "kyber" ]; then \
		systemctl --user daemon-reload; \
		systemctl --user restart crabbox-postgres.service crabbox.service; \
	else \
		echo "Skipping crabbox.service (host not kyber)"; \
	fi
	@echo "✅ Crabbox restarted"

.PHONY: systemctl-code-syncer
systemctl-code-syncer: ## Restart code-syncer systemd user service.
	@echo "🔄 Restarting code-syncer..."
	@systemctl --user restart code-syncer.service || true
	@echo "✅ code-syncer restarted"

.PHONY: systemctl-docker-postgres
systemctl-docker-postgres: ## Restart docker-postgres systemd user service.
	@if [ "$$(systemctl --user show --property=LoadState --value docker-postgres.service)" = "not-found" ]; then \
		echo "Skipping docker-postgres.service (not installed)"; \
	else \
		systemctl --user restart docker-postgres.service && echo "✅ docker-postgres restarted"; \
	fi

.PHONY: systemctl-dotfiles-updater
systemctl-dotfiles-updater: ## Restart dotfiles-updater systemd user service.
	@echo "🔄 Restarting dotfiles-updater..."
	@systemctl --user restart dotfiles-updater.service || true
	@echo "✅ dotfiles-updater restarted"

.PHONY: systemctl-hermes
systemctl-hermes: ## Restart Hermes gateway, dashboard, and proxy on Kyber.
	@echo "🔄 Restarting Hermes..."
	@if [ "$(DETECTED_HOST)" = "kyber" ] || [ "$(HOST)" = "kyber" ]; then \
		systemctl --user daemon-reload; \
		systemctl --user restart hermes-gateway.service hermes-dashboard.service hermes-dashboard-proxy.service; \
	else \
		echo "Skipping Hermes services (host not kyber)"; \
	fi
	@echo "✅ Hermes restarted"

.PHONY: systemctl-make-updater
systemctl-make-updater: ## Restart make-updater systemd timer and service.
	@echo "🔄 Restarting make-updater..."
	@systemctl --user restart make-updater.timer || true
	@echo "✅ make-updater restarted"

.PHONY: systemctl-neverssl-keepalive
systemctl-neverssl-keepalive: ## Restart neverssl-keepalive systemd timer and service.
	@echo "🔄 Restarting neverssl-keepalive..."
	@systemctl --user restart neverssl-keepalive.timer || true
	@echo "✅ neverssl-keepalive restarted"

.PHONY: systemctl-noctalia-shell
systemctl-noctalia-shell: ## Restart noctalia-shell (quickshell) after Nix rebuild (matic only).
	@echo "🔄 Restarting noctalia-shell..."
	@if [ "$(DETECTED_HOST)" = "matic" ] || [ "$(HOST)" = "matic" ]; then \
		if [ -n "$$WAYLAND_DISPLAY" ]; then \
			pkill -x quickshell || true; \
			sleep 1; \
			nohup noctalia-shell >/dev/null 2>&1 & \
		else \
			echo "Skipping noctalia-shell (WAYLAND_DISPLAY not set)"; \
		fi; \
	else \
		echo "Skipping noctalia-shell (host not matic)"; \
	fi
	@echo "✅ noctalia-shell restarted"

.PHONY: systemctl-obsidian
systemctl-obsidian: ## Restart Obsidian headless systemd user service.
	@echo "🔄 Restarting obsidian..."
	@if [ "$(DETECTED_HOST)" = "kyber" ] || [ "$(HOST)" = "kyber" ]; then \
		systemctl --user daemon-reload; \
		systemctl --user restart obsidian.service; \
	else \
		echo "Skipping obsidian.service (host not kyber)"; \
	fi
	@echo "✅ obsidian restarted"

.PHONY: systemctl-ollama
systemctl-ollama: ## Restart ollama systemd user service.
	@if [ "$$(systemctl --user show --property=LoadState --value ollama.service)" = "not-found" ]; then \
		echo "Skipping ollama.service (not installed)"; \
	else \
		systemctl --user restart ollama.service && echo "✅ ollama restarted"; \
	fi

.PHONY: systemctl-openclaw
systemctl-openclaw: ## Restart OpenClaw gateway systemd user service.
	@echo "🔄 Restarting openclaw..."
	@if [ "$(DETECTED_HOST)" = "kyber" ] || [ "$(HOST)" = "kyber" ]; then \
		systemctl --user restart openclaw-gateway.service; \
	else \
		echo "Skipping openclaw-gateway.service (host not kyber)"; \
	fi
	@echo "✅ openclaw restarted"

.PHONY: systemctl-paperclip
systemctl-paperclip: ## Restart Paperclip systemd user service.
	@echo "🔄 Restarting paperclip..."
	@if [ "$(DETECTED_HOST)" = "kyber" ] || [ "$(HOST)" = "kyber" ]; then \
		systemctl --user restart paperclip.service; \
	else \
		echo "Skipping paperclip.service (host not kyber)"; \
	fi
	@echo "✅ paperclip restarted"

.PHONY: systemctl-roborev
systemctl-roborev: ## Restart roborev systemd user service.
	@echo "🔄 Restarting roborev..."
	@if [ "$(DETECTED_HOST)" = "matic" ] || [ "$(HOST)" = "matic" ] || [ "$(DETECTED_HOST)" = "kyber" ] || [ "$(HOST)" = "kyber" ] || [ "$(DETECTED_HOST)" = "kamino7" ] || [ "$(HOST)" = "kamino7" ]; then \
		systemctl --user daemon-reload; \
		systemctl --user restart roborev.service; \
	else \
		echo "Skipping roborev.service (host not matic, kyber, or kamino7)"; \
	fi
	@echo "✅ roborev restarted"

.PHONY: systemctl-tmux-session-logger
systemctl-tmux-session-logger: ## Restart tmux-session-logger systemd timer and service.
	@echo "🔄 Restarting tmux-session-logger..."
	@systemctl --user restart tmux-session-logger.timer || true
	@echo "✅ tmux-session-logger restarted"

.PHONY: git-submodule-sync
git-submodule-sync: ## Sync and update git submodules.
	@echo "🔁 Syncing and updating git submodules..."
	@git submodule sync --recursive
	@git submodule update --init --recursive
	@echo "✅ Submodules synced and updated"

##@ Shell

.PHONY: shell-test
shell-test: ## Run shell script tests using ShellSpec and fishtape.
	@echo "🧪 Running shell tests..."
	@bash -c "shellspec"
	@$(MAKE) fish-test

.PHONY: shell-test-dev
shell-test-dev: ## Run shell tests inside the Nix dev shell (mirrors CI).
	@echo "🧪 Running shell tests inside the Nix dev shell..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command $(MAKE) shell-test

.PHONY: fish-test
fish-test: ## Run fish function tests using fishtape.
	@echo "🐟 Running fish function tests..."
	@fish_runner=$$(command -v fishtape 2>/dev/null || true); \
	if [ -z "$$fish_runner" ]; then \
	  set -- /nix/store/*-fishtape/bin/fishtape; \
	  if [ -x "$$1" ]; then \
	    fish_runner=$$1; \
	    echo "  fishtape not on PATH, using $$fish_runner"; \
	  else \
	    echo "  fishtape not found, running inside Nix dev shell..."; \
	    $(MAKE) fish-test-dev; \
	    exit $$?; \
	  fi; \
	fi; \
	fish_home=$$(mktemp -d "$${TMPDIR:-/tmp}/fish-test.XXXXXX"); \
	fish_errors=$$(mktemp); \
	fish_errors_filtered=$$(mktemp); \
	trap 'rm -rf "$$fish_home" "$$fish_errors" "$$fish_errors_filtered"' EXIT; \
	mkdir -p "$$fish_home/.config/fish" "$$fish_home/.local/state" "$$fish_home/.local/share"; \
	CAAM_ROTATION_ENABLED= \
	HOME="$$fish_home" \
	XDG_CONFIG_HOME="$$fish_home/.config" \
	XDG_STATE_HOME="$$fish_home/.local/state" \
	XDG_DATA_HOME="$$fish_home/.local/share" \
	"$$fish_runner" spec/fish/*_test.fish 2>"$$fish_errors"; \
	rc=$$?; \
	grep -v -E '^(warning: notify_register_file_descriptor\(\) failed with status 9\.|warning: Universal variable notifications may not be received\.)$$' "$$fish_errors" >"$$fish_errors_filtered" || true; \
	if [ -s "$$fish_errors_filtered" ]; then \
	  echo "fish test stderr (failing):"; cat "$$fish_errors_filtered"; exit 1; \
	fi; \
	exit $$rc

.PHONY: fish-test-dev
fish-test-dev: ## Run fish tests inside the Nix dev shell (mirrors CI).
	@echo "🐟 Running fish function tests inside the Nix dev shell..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command $(MAKE) fish-test

.PHONY: shell-check
shell-check: ## Run ShellCheck on shell scripts.
	@echo "🔍 Running ShellCheck..."
	@{ git ls-files -z '*.sh'; git diff --cached --name-only -z --diff-filter=A -- '*.sh'; } | sort -zu | xargs -0 shellcheck

.PHONY: shell-check-dev
shell-check-dev: ## Run ShellCheck inside the Nix dev shell (mirrors CI).
	@echo "🔍 Running ShellCheck inside the Nix dev shell..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command $(MAKE) shell-check

.PHONY: shell-lint
shell-lint: shell-check ## Lint shell scripts (alias for shell-check).

.PHONY: shell-inline-check
shell-inline-check: ## Fail if any .nix file contains inline shell or Python write*Script* strings.
	@echo "🔍 Checking for inline scripts in Nix files..."
	@bash scripts/check-nix-inline-scripts.sh

##@ Python

.PHONY: python-test
python-test: ## Run Python tests with pytest.
	@echo "🧪 Running Python tests..."
	@uv run --with pytest --no-project pytest tests

.PHONY: python-test-dev
python-test-dev: ## Run Python tests inside the Nix dev shell (mirrors CI).
	@echo "🧪 Running Python tests inside the Nix dev shell..."
	@DEVENV_ROOT=$(CURDIR) $(NIX_ALLOW_UNFREE) $(NIX_EXEC) develop $(NIX_FLAGS) .# --command $(MAKE) python-test

.PHONY: python-lint
python-lint: ## Lint Python files with Ruff.
	@echo "🔍 Linting Python files with Ruff..."
	@uv run --with ruff --no-project ruff check
	@uv run --with ruff --no-project ruff format --check --diff

##@ Nix Tests

.PHONY: nix-test
nix-test: ## Run Nix flake checks (eval, overlay, lib tests).
	@echo "🧪 Running Nix tests via flake checks..."
	@$(NIX_ALLOW_UNFREE) $(NIX_EXEC) flake check --system $(NIX_SYSTEM) --impure $(NIX_FLAGS) --print-build-logs
	@echo "✅ Nix tests passed"

##@ Doppler

.PHONY: doppler-sync
doppler-sync: ## Sync Doppler secrets (dotfiles/prd) to .env file with 0600 permissions.
	@echo "🔐 Syncing Doppler secrets to .env..."
	@set -euo pipefail; \
	umask 077; \
	if [ -z "$${DOPPLER_TOKEN:-}" ] && [ -r "$$HOME/.config/agenix/dotfiles-prd.env" ]; then \
		DOPPLER_TOKEN=$$(sed -n 's/^DOPPLER_TOKEN=//p' "$$HOME/.config/agenix/dotfiles-prd.env" | head -n 1); \
		DOPPLER_TOKEN=$${DOPPLER_TOKEN#\"}; DOPPLER_TOKEN=$${DOPPLER_TOKEN%\"}; \
		export DOPPLER_TOKEN; \
	fi; \
	tmp=$$(mktemp .env.XXXXXX); \
	trap 'rm -f "$$tmp"' EXIT; \
	doppler secrets download --project dotfiles --config prd --format env --no-file \
		| bash scripts/filter-host-env.sh "$(or $(HOST),$(DETECTED_HOST))" > "$$tmp"; \
	chmod 600 "$$tmp"; \
	mv -f "$$tmp" .env; \
	trap - EXIT
	@echo "✅ .env file updated from Doppler (dotfiles/prd)"

.PHONY: doppler-diff
doppler-diff: ## Show secret key drift between Doppler and local .env without printing values.
	@set -euo pipefail; \
	umask 077; \
	if [ -z "$${DOPPLER_TOKEN:-}" ] && [ -r "$$HOME/.config/agenix/dotfiles-prd.env" ]; then \
		DOPPLER_TOKEN=$$(sed -n 's/^DOPPLER_TOKEN=//p' "$$HOME/.config/agenix/dotfiles-prd.env" | head -n 1); \
		DOPPLER_TOKEN=$${DOPPLER_TOKEN#\"}; DOPPLER_TOKEN=$${DOPPLER_TOKEN%\"}; \
		export DOPPLER_TOKEN; \
	fi; \
	tmp=$$(mktemp .env.doppler-diff.XXXXXX); \
	trap 'rm -f "$$tmp"' EXIT; \
	doppler secrets download --project dotfiles --config prd --format env --no-file \
		| bash scripts/filter-host-env.sh "$(or $(HOST),$(DETECTED_HOST))" > "$$tmp"; \
	awk -F= ' \
		FNR == NR { if (/^[A-Za-z_][A-Za-z0-9_]*=/) { k = $$1; remote[k] = substr($$0, index($$0, "=") + 1) } next } \
		/^[A-Za-z_][A-Za-z0-9_]*=/ { k = $$1; localv[k] = substr($$0, index($$0, "=") + 1) } \
		END { \
			for (k in remote) { \
				if (!(k in localv)) print "+ " k " (only in Doppler)"; \
				else if (remote[k] != localv[k]) print "~ " k " (value differs)"; \
			} \
			for (k in localv) { \
				if (!(k in remote)) print "- " k " (only in local .env)"; \
			} \
		} \
	' "$$tmp" .env | sort || true

.PHONY: doppler-upload
doppler-upload: ## Upload .env file to Doppler (dotfiles/prd).
	@echo "🔐 Uploading .env to Doppler..."
	@doppler secrets upload --project dotfiles --config prd .env
	@echo "✅ .env uploaded to Doppler (dotfiles/prd)"
