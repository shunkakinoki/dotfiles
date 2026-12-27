#!/usr/bin/env bash
# Hydrate roborev config from .env secrets
# ROBOREV_REPOS: comma-separated list of repos (e.g. "org/repo1,org/repo2")
# shellcheck source=/dev/null
set -euo pipefail
umask 077

CONFIG_DIR="${HOME}/.roborev"
CONFIG="${CONFIG_DIR}/config.toml"
TEMPLATE="@template@"
ENV_FILE="${HOME}/dotfiles/.env"

if [ -f "$ENV_FILE" ]; then
  set -a
  . "$ENV_FILE"
  set +a
fi

ROBOREV_REPOS="${ROBOREV_REPOS:-}"
ROBOREV_CI_ENABLED="@ciEnabled@"
ROBOREV_MAX_WORKERS="@maxWorkers@"
ROBOREV_GITHUB_APP="@githubApp@"
if [ -z "$ROBOREV_REPOS" ] && [ -n "${ROBOREV_CI_REPOS:-}" ]; then
  ROBOREV_REPOS="$ROBOREV_CI_REPOS"
  echo "Warning: ROBOREV_CI_REPOS is deprecated; rename it to ROBOREV_REPOS" >&2
fi

if [ -z "$ROBOREV_REPOS" ] && [ "$ROBOREV_CI_ENABLED" = "true" ]; then
  echo "Warning: ROBOREV_REPOS not set, skipping roborev hydration" >&2
  exit 0
fi

# Build TOML array from comma-separated list
IFS=',' read -ra REPOS <<<"$ROBOREV_REPOS"
VALID_REPOS=()
TOML_REPOS=""
for value in "${REPOS[@]}"; do
  repo="$(echo "$value" | xargs)"
  owner="${repo%%/*}"
  name="${repo#*/}"
  if [[ ! $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
    [ "$owner" = "." ] || [ "$owner" = ".." ] ||
    [ "$name" = "." ] || [ "$name" = ".." ]; then
    echo "Warning: ignoring invalid RoboRev repository: $repo" >&2
    continue
  fi
  if [ "${#VALID_REPOS[@]}" -gt 0 ]; then
    TOML_REPOS+=", "
  fi
  TOML_REPOS+="\"${repo}\""
  VALID_REPOS+=("$repo")
done

if [ "${#VALID_REPOS[@]}" -eq 0 ] && [ "$ROBOREV_CI_ENABLED" = "true" ]; then
  echo "Warning: ROBOREV_REPOS contains no valid repositories, skipping roborev hydration" >&2
  exit 0
fi

# A running daemon may retain its poller after a config reload. Keep its repo
# list empty on hosts that only process local reviews.
CI_TOML_REPOS=""
if [ "$ROBOREV_CI_ENABLED" = "true" ]; then
  CI_TOML_REPOS="$TOML_REPOS"
fi

install -d -m 700 "$CONFIG_DIR"

TMP_CONFIG="$(mktemp "${CONFIG_DIR}/.config.toml.XXXXXX")"
trap 'rm -f "$TMP_CONFIG"' EXIT
@sed@ \
  -e "s/^max_workers = .*$/max_workers = ${ROBOREV_MAX_WORKERS}/" \
  -e "s/^enabled = true$/enabled = ${ROBOREV_CI_ENABLED}/" \
  -e "s|\"__ROBOREV_REPOS__\"|${CI_TOML_REPOS}|g" \
  "$TEMPLATE" >"$TMP_CONFIG"
chmod 600 "$TMP_CONFIG"

# The fleet provides no ambient gh or git credentials, so without its App the
# CI poller cannot read pull requests or post reviews.
if [ "$ROBOREV_CI_ENABLED" = "true" ] && [ -n "$ROBOREV_GITHUB_APP" ]; then
  app_id_var="GH_FLEET_APP_${ROBOREV_GITHUB_APP}_ID"
  installation_id_var="GH_FLEET_APP_${ROBOREV_GITHUB_APP}_INSTALLATION_ID"
  private_key_var="GH_FLEET_APP_${ROBOREV_GITHUB_APP}_PRIVATE_KEY_B64"
  app_id="${!app_id_var:-}"
  installation_id="${!installation_id_var:-}"
  if [[ $app_id =~ ^[0-9]+$ ]] && [[ $installation_id =~ ^[0-9]+$ ]] && [ -n "${!private_key_var:-}" ]; then
    KEY_FILE="${CONFIG_DIR}/github-app.pem"
    TMP_KEY="$(mktemp "${CONFIG_DIR}/.github-app.pem.XXXXXX")"
    trap 'rm -f "$TMP_CONFIG" "$TMP_KEY"' EXIT
    printf '%s' "${!private_key_var}" | @base64@ -d >"$TMP_KEY"
    chmod 600 "$TMP_KEY"
    mv -f "$TMP_KEY" "$KEY_FILE"
    trap 'rm -f "$TMP_CONFIG"' EXIT
    hydrated="$(
      while IFS= read -r line; do
        printf '%s\n' "$line"
        if [ "$line" = "[ci]" ]; then
          printf 'github_app_id = %s\n' "$app_id"
          printf 'github_app_installation_id = %s\n' "$installation_id"
          printf 'github_app_private_key = "%s"\n' "$KEY_FILE"
        fi
      done <"$TMP_CONFIG"
    )"
    printf '%s\n' "$hydrated" >"$TMP_CONFIG"
  else
    echo "Warning: GitHub App ${ROBOREV_GITHUB_APP} credentials missing from .env; RoboRev CI has no GitHub auth" >&2
  fi
fi

chmod 600 "$TMP_CONFIG"
mv -f "$TMP_CONFIG" "$CONFIG"
trap - EXIT

echo "Generated roborev config at $CONFIG" >&2

if [ "$ROBOREV_CI_ENABLED" != "true" ]; then
  exit 0
fi

ROBOREV_BIN="${HOME}/.local/bin/roborev"
if [ ! -x "$ROBOREV_BIN" ]; then
  echo "Warning: RoboRev binary not found; skipping Git hook installation" >&2
  exit 0
fi

for repo in "${VALID_REPOS[@]}"; do
  repo_path="${HOME}/ghq/github.com/${repo}"
  if [ ! -d "$repo_path" ]; then
    echo "Warning: RoboRev repository checkout not found: $repo_path" >&2
    continue
  fi

  if ! (
    cd "$repo_path"
    "$ROBOREV_BIN" install-hook --binary "$ROBOREV_BIN"
  ); then
    echo "Warning: failed to install RoboRev Git hook in $repo_path" >&2
  fi
done
