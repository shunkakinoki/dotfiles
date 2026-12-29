#!/usr/bin/env bash
# llm-update.sh — Propagate models.json, models.bulks.json, and models.free.json into tool configs via template substitution.
# Template files (.tpl.*) contain __PLACEHOLDER__ tokens that get sed-replaced
# with concrete model IDs, display names, and nondot variants from models.json and models.bulks.json.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODELS="$ROOT/models.json"
BULK_MODELS="$ROOT/models.bulks.json"
FREE_MODELS="$ROOT/models.free.json"
CUSTOM_PRICING="$ROOT/config/tokscale/custom-pricing.json"

[[ -f $MODELS ]] || {
  echo "ERROR: models.json not found" >&2
  exit 1
}
[[ -f $BULK_MODELS ]] || {
  echo "ERROR: models.bulks.json not found" >&2
  exit 1
}
[[ -f $FREE_MODELS ]] || {
  echo "ERROR: models.free.json not found" >&2
  exit 1
}

require_command() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "ERROR: required command '$cmd' not found" >&2
    exit 1
  }
}

require_command jq
require_command sed
require_command mktemp
require_command mv
require_command awk

add_model_override() {
  local key="$1"
  local suffix="$2"
  local value="$3"
  local placeholder
  placeholder="__$(echo "${key}-${suffix}" | tr 'a-z-' 'A-Z_')__"
  sed_args+=(-e "s|${placeholder}|${value}|g")
}

# jq function: derive display name from a model ID
# claude-opus-4.6 → "Claude Opus 4.6", claude-sonnet-4.5-20250929 → "Claude Sonnet 4.5"
# shellcheck disable=SC2016
JQ_PRETTY='def pretty:
  gsub("-20[0-9]{6}$";"") | gsub("-preview$";"") |
  split("-") |
  reduce .[] as $s ([];
    if ($s | test("^[0-9]+$")) and length > 0 and (last | test("^[0-9]"))
    then .[:-1] + [last + "." + $s]
    else . + [$s] end) |
  map(if   . == "claude" then "Claude"
      elif . == "gpt"    then "GPT"
      elif . == "gemini"  then "Gemini"
      elif test("^[0-9]") then .
      else (.[0:1] | ascii_upcase) + .[1:] end) |
  join(" ");'

# Verify models.json and models.bulks.json have no overlapping keys
duplicate_keys="$(
  jq -rn --slurpfile core "$MODELS" --slurpfile bulk "$BULK_MODELS" '
    [($core[0] | keys[]) as $k | select($bulk[0] | has($k)) | $k] | join(", ")
  '
)" || {
  echo "ERROR: failed to parse models.json or models.bulks.json" >&2
  exit 1
}
if [[ -n $duplicate_keys ]]; then
  echo "ERROR: duplicate model keys in models.json and models.bulks.json: $duplicate_keys" >&2
  exit 1
fi

# Build sed args from models.json and models.bulks.json
# Order: PRETTY, NONDOT, then base — longer patterns must be replaced first
sed_args=()
model_rows="$(
  jq -r "$JQ_PRETTY"'
    to_entries[] |
    [.key, .value, (.value | pretty), (.value | gsub("\\.";"-"))] |
    @tsv' "$MODELS" "$BULK_MODELS"
)" || {
  echo "ERROR: failed to parse models.json or models.bulks.json" >&2
  exit 1
}

[[ -n $model_rows ]] || {
  echo "ERROR: no model rows generated from $MODELS" >&2
  exit 1
}

# Keep the shared registry canonical while deriving the CLIProxy Antigravity
# thinking tiers from its one model entry. The upstream catalog uses the
# `-low`, `-medium`, `-high`, and `-xhigh` suffixes; the family alias is an
# additional entry pointing to the high tier so T3 requests for gemini-4-neon
# remain valid.
if ! neon_model="$(jq -er '."gemini-neon" // empty' "$MODELS")" || [[ -z $neon_model ]]; then
  echo "ERROR: models.json must define a non-empty gemini-neon model" >&2
  exit 1
fi
case "$neon_model" in
*[!A-Za-z0-9._-]*)
  echo "ERROR: gemini-neon contains unsupported characters" >&2
  exit 1
  ;;
esac

neon_aliases_file="$(mktemp)"
surplus_min98_file="$(mktemp)"
surplus_min97_file="$(mktemp)"
surplus_min96_file="$(mktemp)"
surplus_untrusted_file="$(mktemp)"
surplus_untrusted_min98_file="$(mktemp)"
surplus_untrusted_min97_file="$(mktemp)"
surplus_untrusted_min96_file="$(mktemp)"
trap 'rm -f "$neon_aliases_file" "$surplus_min98_file" "$surplus_min97_file" "$surplus_min96_file" "$surplus_untrusted_file" "$surplus_untrusted_min98_file" "$surplus_untrusted_min97_file" "$surplus_untrusted_min96_file"' EXIT
neon_display="$(printf '%s\n' "${neon_model#gemini-}" | awk -F- '{ for (i = 1; i <= NF; i++) $i = toupper(substr($i, 1, 1)) substr($i, 2); OFS = " "; print }')"
neon_display="Gemini ${neon_display}"
for tier in low medium high xhigh; do
  tier_model="${neon_model}-${tier}"
  tier_alias="$tier_model"
  case "$tier" in
  low) tier_title="Low" ;;
  medium) tier_title="Medium" ;;
  high) tier_title="High" ;;
  xhigh) tier_title="XHigh" ;;
  esac
  tier_display="${neon_display} (${tier_title})"
  printf '    - name: "%s"\n      alias: "%s"\n      display-name: "%s"\n      force-mapping: true\n' \
    "$tier_model" "$tier_alias" "$tier_display" >>"$neon_aliases_file"
done
printf '    - name: "%s-high"\n      alias: "%s"\n      display-name: "%s"\n      force-mapping: true\n' \
  "$neon_model" "$neon_model" "$neon_display" >>"$neon_aliases_file"

while IFS=$'\t' read -r key value pretty nondot; do
  [[ -n $key ]] || continue
  placeholder="__$(echo "$key" | tr 'a-z-' 'A-Z_')__"
  sed_args+=(-e "s|${placeholder%__}_PRETTY__|${pretty}|g")
  sed_args+=(-e "s|${placeholder%__}_NONDOT__|${nondot}|g")
  sed_args+=(-e "s|${placeholder}|${value}|g")
done <<<"$model_rows"

# Time-limited free campaign models: key "foo" fills __FREE_FOO__.
free_rows="$(jq -r 'to_entries[] | [.key, .value] | @tsv' "$FREE_MODELS")" || {
  echo "ERROR: failed to parse models.free.json" >&2
  exit 1
}
while IFS=$'\t' read -r key value; do
  [[ -n $key ]] || continue
  sed_args+=(-e "s|__FREE_$(echo "$key" | tr 'a-z-' 'A-Z_')__|${value}|g")
done <<<"$free_rows"

# Provider-specific upstream slugs that intentionally differ from the canonical
# alias stored in models.json.
add_model_override "gpt-image" "openrouter" "openai/gpt-5.4-image-2"
add_model_override "gpt-luna" "openrouter" "openai/gpt-6-luna"
add_model_override "claude-haiku" "openrouter" "anthropic/claude-haiku-5.5"
# Ollama and NVIDIA still use their unversioned upstream IDs.
add_model_override "deepseek-flash" "unversioned" "deepseek-v4.1-flash"
# The OpenRouter account has no deepseek preset; call the public model id.
add_model_override "deepseek-flash" "openrouter" "deepseek/deepseek-v4.1-flash"
add_model_override "deepseek-flash" "0731" "deepseek-v4-flash-0731"
# OpenCode Zen has no v4.1 id; its flash model is served as deepseek-v4-flash.
add_model_override "deepseek-flash" "zen" "deepseek-v4-flash"
# Surplus accepts both uncensored DeepSeek upstream IDs.
add_model_override "deepseek-flash-uncensored" "surplus" "deepseek-v4-1-flash-1017-uncensored"

# Template → output pairs
declare -A TEMPLATES=(
  ["config/aichat/config.tpl.yaml"]=config/aichat/config.yaml
  ["config/antigravity/settings.tpl.json"]=config/antigravity/settings.json
  ["config/claude/settings.tpl.json"]=config/claude/settings.json
  ["config/claude/t3-pstack-models.tpl.md"]=config/claude/t3-pstack-models.md
  ["config/llm/default_model.tpl.txt"]=config/llm/default_model.txt
  ["config/openclaw/openclaw.tpl.json"]=config/openclaw/openclaw.template.json
  ["config/opencode/opencode.tpl.jsonc"]=config/opencode/opencode.jsonc
  ["config/opencode/opencode-fallback.tpl.jsonc"]=config/opencode/opencode-fallback.jsonc
  ["config/llm/extra-openai-models.tpl.yaml"]=config/llm/extra-openai-models.yaml
  ["config/codex/config.tpl.toml"]=config/codex/config.toml
  ["config/codex/profiles/cliproxy.config.tpl.toml"]=config/codex/profiles/cliproxy.config.toml
  ["config/codex/profiles/cliproxy-astra.config.tpl.toml"]=config/codex/profiles/cliproxy-astra.config.toml
  ["config/codex/profiles/cliproxy-sol.config.tpl.toml"]=config/codex/profiles/cliproxy-sol.config.toml
  ["config/codex/profiles/cliproxy-luna.config.tpl.toml"]=config/codex/profiles/cliproxy-luna.config.toml
  ["config/codex/profiles/qwen-local.config.tpl.toml"]=config/codex/profiles/qwen-local.config.toml
  ["config/cliproxyapi/config.tpl.yaml"]=config/cliproxyapi/config.template.yaml
  ["config/dsh/settings.tpl.yaml"]=config/dsh/settings.yaml
  ["config/reasonix/config.tpl.toml"]=config/reasonix/config.toml
  ["config/handy/settings_store.tpl.json"]=config/handy/settings_store.template.json
  ["config/factory/settings.tpl.json"]=config/factory/settings.json
  ["config/hermes/config.tpl.yaml"]=config/hermes/config.template.yaml
  ["config/omp/config.tpl.yml"]=config/omp/config.yml
  ["config/omp/models.tpl.yml"]=config/omp/models.yml
  ["config/pi/models.tpl.json"]=config/pi/models.json
  ["config/pi/settings.tpl.json"]=config/pi/settings.json
  ["config/pi/fallback.tpl.json"]=config/pi/fallback.json
  ["config/t3code/server-settings.tpl.json"]=config/t3code/server-settings.json
  ["home-manager/programs/fish/functions/_coxe_function.tpl.fish"]=home-manager/programs/fish/functions/_coxe_function.fish
  ["home-manager/programs/fish/functions/_coxeh_function.tpl.fish"]=home-manager/programs/fish/functions/_coxeh_function.fish
  ["home-manager/programs/fish/functions/_coxel_function.tpl.fish"]=home-manager/programs/fish/functions/_coxel_function.fish
  ["home-manager/programs/fish/functions/_coxelh_function.tpl.fish"]=home-manager/programs/fish/functions/_coxelh_function.fish
  ["home-manager/programs/fish/functions/_ocxe_function.tpl.fish"]=home-manager/programs/fish/functions/_ocxe_function.fish
  ["home-manager/programs/fish/functions/_ocxel_function.tpl.fish"]=home-manager/programs/fish/functions/_ocxel_function.fish
  ["home-manager/programs/fish/functions/_ocxeh_function.tpl.fish"]=home-manager/programs/fish/functions/_ocxeh_function.fish
  ["home-manager/programs/fish/functions/_ocxelh_function.tpl.fish"]=home-manager/programs/fish/functions/_ocxelh_function.fish
  ["home-manager/programs/fish/functions/_pixe_function.tpl.fish"]=home-manager/programs/fish/functions/_pixe_function.fish
  ["home-manager/programs/fish/functions/_pixel_function.tpl.fish"]=home-manager/programs/fish/functions/_pixel_function.fish
  ["home-manager/programs/fish/functions/_pixelh_function.tpl.fish"]=home-manager/programs/fish/functions/_pixelh_function.fish
  ["home-manager/programs/fish/functions/_pixeh_function.tpl.fish"]=home-manager/programs/fish/functions/_pixeh_function.fish
)

echo "Updating tool configs from $MODELS ..."
echo

for src in "${!TEMPLATES[@]}"; do
  dst="${TEMPLATES[$src]}"
  [[ -f "$ROOT/$src" ]] || {
    echo "SKIP: $src"
    continue
  }

  tmp=$(mktemp "$ROOT/.llm-update.XXXXXX")
  if ! sed "${sed_args[@]}" "$ROOT/$src" >"$tmp"; then
    rm -f "$tmp"
    echo "ERROR: sed failed for $src" >&2
    exit 1
  fi
  if [[ $src == "config/cliproxyapi/config.tpl.yaml" ]] && grep -Eq "__SURPLUS_BULK_(MIN9[678]|UNTRUSTED(_MIN9[678])?)_MODELS__" "$tmp"; then
    [[ -f $CUSTOM_PRICING ]] || {
      rm -f "$tmp"
      echo "ERROR: custom-pricing.json not found at $CUSTOM_PRICING" >&2
      exit 1
    }
    # Derive /min98 and /min97 step-down models automatically from the exact
    # /min99 bulk models (surplus-bulk + surplus-bulk-cooled) and
    # config/tokscale/custom-pricing.json:
    #   agent_blended (98% input @ 50% cache read + 2% output) <= $1.00 / 1B
    #   AND 0%-cache worst case (98% input + 2% output) <= $1.50 / 1B.
    min99_exact_models="$(
      awk '
        /^  - name: "surplus-bulk"$/ || /^  - name: "surplus-bulk-cooled"$/ { in_blk = 1; next }
        /^  - name: / { in_blk = 0 }
        in_blk && /^      - name: "/ {
          line = $0
          sub(/^      - name: "/, "", line)
          sub(/".*$/, "", line)
          last_name = line
          next
        }
        in_blk && /^        alias: "/ {
          line = $0
          sub(/^        alias: "/, "", line)
          sub(/".*$/, "", line)
          if (line == last_name && !seen[line]++) print line
        }
      ' "$tmp"
    )"
    untrusted_min99_models="$(
      jq -r --slurpfile core "$MODELS" '
        [($core[0]["gpt-luna"] // empty), "gpt-5.6-luna", ($core[0]["deepseek-flash"] // empty), "deepseek-v4.1-flash", "deepseek-v4.1-flash-1214", "deepseek-v4-flash", "glm-5.3-flash", .[]]
        | reduce .[] as $id ([]; if ($id | length) > 0 and (index($id) == null) then . + [$id] else . end)
        | .[]
      ' "$BULK_MODELS"
    )"
    # shellcheck disable=SC2016
    render_surplus_floor_models() {
      local min_pct="$1"
      local out_file="$2"
      local eligible exact_eligible
      eligible="$(
        printf '%s
' "$min99_exact_models" | jq -R -r --slurpfile pricing "$CUSTOM_PRICING" --argjson min_pct "$min_pct" '
          select(length > 0) as $id |
          ($pricing[0].models[$id] // empty) as $r |
          select($r != null) |
          ((100 - $min_pct) * 10) as $scale |
          ($r.input_cost_per_million_tokens | tonumber) as $in |
          ($r.output_cost_per_million_tokens | tonumber) as $out |
          (($r.cache_read_input_token_cost_per_million_tokens // $r.input_cost_per_million_tokens) | tonumber) as $cr |
          ((((0.98 * (0.5 * $in + 0.5 * $cr)) + (0.02 * $out)) * $scale) <= 1.0000001) as $ok_blended |
          ((((0.98 * $in) + (0.02 * $out)) * $scale) <= 1.5000001) as $ok_zero_cache |
          select($ok_blended and $ok_zero_cache) |
          $id
        '
      )"
      exact_eligible="$(
        printf '%s
' "$min99_exact_models" | jq -R -r --slurpfile pricing "$CUSTOM_PRICING" --slurpfile core "$MODELS" --argjson min_pct "$min_pct" '
          select(length > 0) as $id |
          ($core[0]["gpt-luna"] // "") as $gpt_luna |
          ($core[0]["deepseek-flash"] // "") as $deepseek_flash |
          (($min_pct == 98) and ($id == $gpt_luna or $id == "gpt-5.6-luna" or $id == $deepseek_flash or $id == "deepseek-v4.1-flash-1214" or $id == "glm-4.7" or $id == "glm-4.7-flash" or $id == "gemini-3.1-flash-lite" or $id == "gemma-4-26b-a4b-it" or $id == "gemma-4-31b-it" or $id == "qwen3-235b-a22b-2507" or $id == "gemma-3-27b-it" or $id == "openai-gpt-oss-safeguard-20b")) as $min98_fallback |
          (($min_pct == 97) and ($id == $gpt_luna or $id == "gpt-5.6-luna" or $id == "deepseek-v4.1-flash-1214" or $id == "glm-4.7-flash" or $id == "gemma-4-26b-a4b-it" or $id == "gemma-4-31b-it" or $id == "qwen3-235b-a22b-2507" or $id == "gemma-3-27b-it" or $id == "openai-gpt-oss-safeguard-20b")) as $min97_fallback |
          if ($min98_fallback or $min97_fallback) then
            $id
          else
            ($pricing[0].models[$id] // empty) as $r |
            select($r != null) |
            ((100 - $min_pct) * 10) as $scale |
            ($r.input_cost_per_million_tokens | tonumber) as $in |
            ($r.output_cost_per_million_tokens | tonumber) as $out |
            (($r.cache_read_input_token_cost_per_million_tokens // $r.input_cost_per_million_tokens) | tonumber) as $cr |
            ((((0.98 * (0.5 * $in + 0.5 * $cr)) + (0.02 * $out)) * $scale) <= 1.0000001) as $ok_blended |
            ((((0.98 * $in) + (0.02 * $out)) * $scale) <= 1.5000001) as $ok_zero_cache |
            select($ok_blended and $ok_zero_cache) |
            $id
          end
        '
      )"
      : >"$out_file"
      if [[ -z $eligible && -z $exact_eligible ]]; then
        printf '    models: []
' >"$out_file"
        return 0
      fi
      printf '    models:
' >"$out_file"
      while IFS= read -r mid; do
        [[ -n $mid ]] || continue
        printf '      - name: "%s"
        alias: "surplus-bulk"
' "$mid" >>"$out_file"
      done <<<"$eligible"
      while IFS= read -r mid; do
        [[ -n $mid ]] || continue
        printf '      - name: "%s"
        alias: "%s"
' "$mid" "$mid" >>"$out_file"
      done <<<"$exact_eligible"
    }
    # shellcheck disable=SC2016
    render_surplus_untrusted_models() {
      local min_pct="$1"
      local out_file="$2"
      local eligible
      if [[ $min_pct -ge 99 ]]; then
        eligible="$untrusted_min99_models"
      else
        eligible="$(
          printf '%s
' "$untrusted_min99_models" | jq -R -r --slurpfile pricing "$CUSTOM_PRICING" --slurpfile core "$MODELS" --argjson min_pct "$min_pct" '
            select(length > 0) as $id |
            ($core[0]["gpt-luna"] // "") as $gpt_luna |
            ($core[0]["deepseek-flash"] // "") as $deepseek_flash |
            (($min_pct == 98) and ($id == $gpt_luna or $id == "gpt-5.6-luna" or $id == $deepseek_flash or $id == "deepseek-v4.1-flash" or $id == "deepseek-v4.1-flash-1214" or $id == "deepseek-v4-flash" or $id == "glm-4.7-flash" or $id == "gemma-4-26b-a4b-it" or $id == "gemma-4-31b-it" or $id == "qwen3-235b-a22b-2507" or $id == "gemma-3-27b-it" or $id == "openai-gpt-oss-safeguard-20b")) as $min98_fallback |
            (($min_pct == 97) and ($id == "deepseek-v4.1-flash-1017" or $id == "deepseek-v4.1-flash" or $id == "deepseek-v4.1-flash-1214" or $id == "glm-4.7-flash" or $id == "gemma-4-26b-a4b-it" or $id == "gemma-4-31b-it" or $id == "qwen3-235b-a22b-2507" or $id == "gemma-3-27b-it" or $id == "openai-gpt-oss-safeguard-20b")) as $min97_fallback |
            ($pricing[0].models[$id] // null) as $r |
            if ($min98_fallback or $min97_fallback) then
              $id
            else
              select($r != null) |
              ((100 - $min_pct) * 10) as $scale |
              ($r.input_cost_per_million_tokens | tonumber) as $in |
              ($r.output_cost_per_million_tokens | tonumber) as $out |
              (($r.cache_read_input_token_cost_per_million_tokens // $r.input_cost_per_million_tokens) | tonumber) as $cr |
              ((((0.98 * (0.5 * $in + 0.5 * $cr)) + (0.02 * $out)) * $scale) <= 1.0000001) as $ok_blended |
              ((((0.98 * $in) + (0.02 * $out)) * $scale) <= 1.5000001) as $ok_zero_cache |
              select($ok_blended and $ok_zero_cache) |
              $id
            end
          '
        )"
      fi
      : >"$out_file"
      if [[ -z $eligible ]]; then
        printf '    models: []
' >"$out_file"
        return 0
      fi
      printf '    models:
' >"$out_file"
      while IFS= read -r mid; do
        [[ -n $mid ]] || continue
        printf '      - name: "%s"
        alias: "untrusted/%s"
        force-mapping: true
' "$mid" "$mid" >>"$out_file"
      done <<<"$eligible"
    }
    render_surplus_floor_models 98 "$surplus_min98_file"
    render_surplus_floor_models 97 "$surplus_min97_file"
    render_surplus_floor_models 96 "$surplus_min96_file"
    render_surplus_untrusted_models 99 "$surplus_untrusted_file"
    render_surplus_untrusted_models 98 "$surplus_untrusted_min98_file"
    render_surplus_untrusted_models 97 "$surplus_untrusted_min97_file"
    render_surplus_untrusted_models 96 "$surplus_untrusted_min96_file"
  fi
  expanded_tmp="$(mktemp "$ROOT/.llm-update.XXXXXX")"
  if ! awk \
    -v marker='__GEMINI_NEON_ANTIGRAVITY_ALIASES__' -v block="$neon_aliases_file" \
    -v m98='__SURPLUS_BULK_MIN98_MODELS__' -v b98="$surplus_min98_file" \
    -v m97='__SURPLUS_BULK_MIN97_MODELS__' -v b97="$surplus_min97_file" \
    -v m96='__SURPLUS_BULK_MIN96_MODELS__' -v b96="$surplus_min96_file" \
    -v mu99='__SURPLUS_BULK_UNTRUSTED_MODELS__' -v bu99="$surplus_untrusted_file" \
    -v mu98='__SURPLUS_BULK_UNTRUSTED_MIN98_MODELS__' -v bu98="$surplus_untrusted_min98_file" \
    -v mu97='__SURPLUS_BULK_UNTRUSTED_MIN97_MODELS__' -v bu97="$surplus_untrusted_min97_file" \
    -v mu96='__SURPLUS_BULK_UNTRUSTED_MIN96_MODELS__' -v bu96="$surplus_untrusted_min96_file" '
    index($0, m98) {
      while ((getline line < b98) > 0) print line
      close(b98)
      next
    }
    index($0, m97) {
      while ((getline line < b97) > 0) print line
      close(b97)
      next
    }
    index($0, m96) {
      while ((getline line < b96) > 0) print line
      close(b96)
      next
    }
    index($0, mu99) {
      while ((getline line < bu99) > 0) print line
      close(bu99)
      next
    }
    index($0, mu98) {
      while ((getline line < bu98) > 0) print line
      close(bu98)
      next
    }
    index($0, mu97) {
      while ((getline line < bu97) > 0) print line
      close(bu97)
      next
    }
    index($0, mu96) {
      while ((getline line < bu96) > 0) print line
      close(bu96)
      next
    }
    index($0, marker) {
      prefix = substr($0, 1, index($0, marker) - 1)
      sub(/[[:space:]]+$/, "", prefix)
      if (prefix != "") print prefix
      while ((getline line < block) > 0) print line
      close(block)
      next
    }
    { print }
  ' "$tmp" >"$expanded_tmp"; then
    rm -f "$tmp" "$expanded_tmp"
    echo "ERROR: awk expansion failed for $src" >&2
    exit 1
  fi
  mv -f "$expanded_tmp" "$tmp"
  if awk 'index($0, "__GEMINI_NEON_ANTIGRAVITY_ALIASES__") || index($0, "__SURPLUS_BULK_MIN98_MODELS__") || index($0, "__SURPLUS_BULK_MIN97_MODELS__") || index($0, "__SURPLUS_BULK_MIN96_MODELS__") || index($0, "__SURPLUS_BULK_UNTRUSTED_MODELS__") || index($0, "__SURPLUS_BULK_UNTRUSTED_MIN98_MODELS__") || index($0, "__SURPLUS_BULK_UNTRUSTED_MIN97_MODELS__") || index($0, "__SURPLUS_BULK_UNTRUSTED_MIN96_MODELS__") { found = 1; exit } END { exit !found }' "$tmp"; then
    rm -f "$tmp"
    echo "ERROR: unexpanded dynamic placeholder remained in $dst" >&2
    exit 1
  fi
  if ! mv -f "$tmp" "$ROOT/$dst"; then
    rm -f "$tmp"
    echo "ERROR: failed to update $dst" >&2
    exit 1
  fi
  echo "OK: $dst"
done

# Guarantee that every exact text/LLM model registered in surplus-bulk /
# surplus-bulk-cooled is callable via both pi (cliproxyapi provider) and
# opencode (shunkakinoki + cliproxyapi providers).
if [[ -f "$ROOT/config/cliproxyapi/config.template.yaml" ]]; then
  surplus_bulk_text_models="$(
    awk '
      /^  - name: "surplus-bulk"$/ || /^  - name: "surplus-bulk-cooled"$/ { in_blk = 1; next }
      /^  - name: / { in_blk = 0 }
      in_blk && /^      - name: "/ {
        line = $0
        sub(/^      - name: "/, "", line)
        sub(/".*$/, "", line)
        last_name = line
        next
      }
      in_blk && /^        alias: "/ {
        line = $0
        sub(/^        alias: "/, "", line)
        sub(/".*$/, "", line)
        if (line == last_name && !seen[line]++) print line
      }
    ' "$ROOT/config/cliproxyapi/config.template.yaml" |
      awk '!/^(voxtral|whisper|tts|embed|flux)-/'
  )"

  if [[ -n $surplus_bulk_text_models && -f "$ROOT/config/pi/models.json" ]]; then
    pi_tmp="$(mktemp "$ROOT/.llm-update.XXXXXX")"
    pricing_arg=()
    if [[ -f $CUSTOM_PRICING ]]; then
      pricing_arg=(--slurpfile pricing "$CUSTOM_PRICING")
    else
      pricing_arg=(--argjson pricing '[{"models":{}}]')
    fi
    # shellcheck disable=SC2016
    if jq --arg models "$surplus_bulk_text_models" "${pricing_arg[@]}" "$JQ_PRETTY"'
      ($models | split("\n") | map(select(length > 0))) as $ids |
      ([.providers.cliproxyapi.models[]?.id]) as $existing |
      ($ids | map(select(. as $id | ($existing | index($id)) == null))) as $missing |
      if ($missing | length) == 0 then .
      else
        .providers.cliproxyapi.models += [
          $missing[] as $id |
          ($pricing[0].models[$id] // {}) as $p |
          {
            id: $id,
            name: ($id | pretty),
            api: "openai-completions",
            reasoning: false,
            input: ["text"],
            cost: {
              input: ($p.input_cost_per_million_tokens // 0),
              output: ($p.output_cost_per_million_tokens // 0),
              cacheRead: ($p.cache_read_input_token_cost_per_million_tokens // 0),
              cacheWrite: ($p.cache_creation_input_token_cost_per_million_tokens // 0)
            },
            contextWindow: 128000,
            maxTokens: 8192,
            compat: {
              supportsDeveloperRole: false,
              supportsReasoningEffort: false,
              supportsStore: false,
              maxTokensField: "max_tokens"
            }
          }
        ]
      end
    ' "$ROOT/config/pi/models.json" >"$pi_tmp"; then
      mv -f "$pi_tmp" "$ROOT/config/pi/models.json"
    else
      rm -f "$pi_tmp"
      echo "ERROR: failed to sync surplus-bulk models into config/pi/models.json" >&2
      exit 1
    fi
  fi

  if [[ -n $surplus_bulk_text_models && -f "$ROOT/config/opencode/opencode.jsonc" ]]; then
    oc_missing="$(
      jq -rn --arg models "$surplus_bulk_text_models" --slurpfile oc <(sed '/^[[:space:]]*\/\//d' "$ROOT/config/opencode/opencode.jsonc") '
        ($models | split("\n") | map(select(length > 0))) as $ids |
        ($oc[0].providers // {}) as $p |
        [
          $ids[] as $id |
          select((($p.shunkakinoki.models // {}) | has($id) | not) or (($p.cliproxyapi.models // {}) | has($id) | not)) |
          $id
        ] | join(", ")
      '
    )"
    if [[ -n $oc_missing ]]; then
      echo "ERROR: surplus-bulk text models missing from config/opencode/opencode.tpl.jsonc: $oc_missing" >&2
      exit 1
    fi
  fi
fi

echo
echo "All configs updated."
