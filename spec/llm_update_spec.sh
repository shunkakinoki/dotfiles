#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2034,SC2016

Describe 'scripts/llm-update.sh'
SCRIPT="$PWD/scripts/llm-update.sh"

# Parses the generated (fixed-format) config with regexes rather than a YAML
# library: `yq` is the kislyuk jq-dialect build locally and the mikefarah build
# in CI, and no filter is valid in both.
omp_fallback_chain_tails_ok() {
  python3 - "$1" <<'PY'
import re, sys

text = open(sys.argv[1]).read()

roles = dict(re.findall(r'^  (\w+): "([^"]+)"$', re.search(
    r'^modelRoles:\n((?:  .*\n)+)', text, re.M).group(1), re.M))

chains, current = {}, None
for line in re.search(r'^  fallbackChains:\n((?:    .*\n)+)', text, re.M).group(1).splitlines():
    key = re.match(r'^    (\w+):$', line)
    if key:
        current = key.group(1)
        chains[current] = []
        continue
    item = re.match(r'^      - "([^"]+)"$', line)
    if item and current:
        chains[current].append(item.group(1))

base = lambda ref: ref.split("/", 1)[1] if "/" in ref else ref

stranded = []
for role, model in roles.items():
    chain = chains.get(role) or chains.get("default") or []
    if model in chain:
        index = chain.index(model)
    elif base(model) in [base(entry) for entry in chain]:
        index = [base(entry) for entry in chain].index(base(model))
    else:
        continue
    if index == len(chain) - 1 and base(model) != "free":
        stranded.append(f"{role} ({model}) is last in its chain")

if stranded:
    print("\n".join(stranded))
    sys.exit(1)
PY
}

# Every t3-pstack role must resolve to the approved Opus or GPT Sol target,
# and every panel must span both families.
t3_pstack_sheet_ok() {
  python3 - "$1" <<'PY'
import re, sys

allowed = {
    "claude": re.compile(r"^claude-cliproxy/claude-opus-5-6 effort=(high|xhigh)$"),
    "gpt": re.compile(r"^codex-cliproxy/gpt-6\.2-sol reasoningEffort=xhigh$"),
}
expected = {
    "feature, refactoring", "bug-fix", "perf-issue", "hillclimb",
    "judgment and prose", "strongest judgment", "how explorer", "how explainer",
    "why investigators", "why synthesizer", "reflect tooling",
    "reflect judgment, divergent, synthesizer", "arena runners",
    "arena cross-judge pool", "swarm workers", "architect runners",
    "interrogate reviewers",
}
problems, roles = [], []
for line in open(sys.argv[1]).read().splitlines():
    if not line or line.startswith("#") or line.startswith("session hook:"):
        continue
    role, entries = line.split(": ", 1)
    roles.append(role)
    families = set()
    for entry in entries.split(", "):
        family = next((name for name, rx in allowed.items() if rx.match(entry)), None)
        if family is None:
            problems.append(f"unapproved {role}: {entry}")
        families.add(family)
    if re.search(r"runners|pool|reviewers", role) and not {"claude", "gpt"} <= families:
        problems.append(f"single-family panel: {role}")
if sorted(roles) != sorted(expected):
    problems.append(f"roles differ: missing {sorted(expected - set(roles))}, extra or duplicate {sorted(set(r for r in roles if roles.count(r) > 1 or r not in expected))}")
if problems:
    print("\n".join(problems))
    sys.exit(1)
PY
}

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

Describe 'models.json dependency'
It 'references models.json'
When run bash -c "grep 'models.json' '$SCRIPT'"
The output should include 'models.json'
End

It 'exits if models.json is missing'
When run bash -c "grep 'models.json not found' '$SCRIPT'"
The output should include 'ERROR'
End

It 'checks for jq before generating outputs'
When run bash -c "grep 'require_command jq' '$SCRIPT'"
The output should include 'require_command jq'
End
End

Describe 'provider-specific current model aliases'
It 'keeps Antigravity aliases out of the shared model registry'
When run jq -e '.["gemini-flash"] == "gemini-3.8-flash" and has("gemini-pro") == false and has("antigravity-pro") == false and has("antigravity-flash") == false' models.json
The status should be success
The output should equal 'true'
End

It 'removes the retired Gemini Pro model from hydrated catalogs'
When run bash -c "! grep -R -E '__GEMINI_PRO__|gemini-3\\.1-pro-low' config/opencode/opencode.tpl.jsonc config/opencode/opencode.jsonc config/openclaw/openclaw.tpl.json config/openclaw/openclaw.template.json config/omp/models.tpl.yml config/omp/models.yml config/pi/models.tpl.json config/pi/models.json"
The status should be success
End

It 'removes the superseded Codex Spark route'
When run jq -e 'has("gpt-codex") == false' models.json
The status should be success
The output should equal 'true'
End

It 'removes the retired hosted aliases'
When run jq -e 'has("glm") == false and has("gemma") == false' models.json
The status should be success
The output should equal 'true'
End

It 'removes Codex Spark from harness templates'
When run bash -c "! grep -R -E '__GPT_CODEX__|gpt-5\\.3-codex-spark' config/omp/config.tpl.yml config/openclaw/openclaw.tpl.json config/opencode/opencode.tpl.jsonc config/pi/models.tpl.json config/cliproxyapi/config.tpl.yaml"
The status should be success
End
End

Describe 'template processing'
It 'uses sed for substitution'
When run bash -c "grep 'sed' '$SCRIPT'"
The output should include 'sed'
End

It 'defines template-to-output mappings'
When run bash -c "grep 'TEMPLATES' '$SCRIPT'"
The output should include 'TEMPLATES'
End

It 'processes .tpl. template files'
When run bash -c "grep '\.tpl\.' '$SCRIPT'"
The output should include '.tpl.'
End
End

Describe 'mapping coverage'
It 'includes aichat config in template mappings'
When run bash -c "grep 'config/aichat/config.tpl.yaml' '$SCRIPT'"
The output should include 'config/aichat/config.tpl.yaml'
End

It 'includes pi settings in template mappings'
When run bash -c "grep 'config/pi/settings.tpl.json' '$SCRIPT'"
The output should include 'config/pi/settings.tpl.json'
End

It 'includes the pi fallback chain in template mappings'
When run bash -c "grep 'config/pi/fallback.tpl.json' '$SCRIPT'"
The output should include 'config/pi/fallback.tpl.json'
End

It 'includes llm default model in template mappings'
When run bash -c "grep 'config/llm/default_model.tpl.txt' '$SCRIPT'"
The output should include 'config/llm/default_model.tpl.txt'
End

It 'includes fish wrapper templates in template mappings'
When run bash -c "grep '_ocxe_function.tpl.fish' '$SCRIPT' && grep '_pixe_function.tpl.fish' '$SCRIPT' && grep '_pixel_function.tpl.fish' '$SCRIPT'"
The output should include '_ocxe_function.tpl.fish'
The output should include '_pixe_function.tpl.fish'
The output should include '_pixel_function.tpl.fish'
End

It 'includes OMP model registry in template mappings'
When run bash -c "grep 'config/omp/models.tpl.yml' '$SCRIPT'"
The output should include 'config/omp/models.tpl.yml'
End

It 'routes every t3-pstack role to an approved model'
When call t3_pstack_sheet_ok config/claude/t3-pstack-models.md
The status should be success
End

It 'includes Claude model env in template mappings'
When run bash -c "grep 'config/claude/settings.tpl.json' '$SCRIPT'"
The output should include 'config/claude/settings.tpl.json'
End
End

Describe 'generated fish wrapper outputs'
Parameters:dynamic
for file in $(git ls-files 'home-manager/programs/fish/functions/*.tpl.fish'); do
  output_file=${file/.tpl/}
  %data "$file" "$output_file"
done
End

It 'has a generated fish wrapper sibling: $2'
The path "$2" should be exist
End

It 'keeps generated fish wrappers non-empty: $2'
When run bash -c "[ -s '$2' ]"
The status should be success
End

It 'resolves placeholders in generated fish wrappers: $2'
When run bash -c "! grep -Eq '__[A-Z0-9_]+__' '$2'"
The status should be success
End
End

Describe 'generated Antigravity settings'
It 'keeps the native Flash ID on the authenticated Antigravity backend'
When run jq -e '.model == "gemini-3.8-flash" and has("modelProvider") == false' config/antigravity/settings.tpl.json
The status should be success
The output should equal 'true'
End

It 'generates the concrete model without forcing API-key authentication'
When run jq -e '.model == "gemini-3.8-flash" and has("modelProvider") == false' config/antigravity/settings.json
The status should be success
The output should equal 'true'
End

It 'keeps headless Antigravity review tool allows'
When run jq -e '.permissions.allow | (index("read_file(*)") != null) and (index("command(pwd)") != null) and (index("command(wc)") != null) and (index("command(ls)") != null) and (index("command(cat)") != null) and (index("command(head)") != null) and (index("command(tail)") != null) and (index("command(stat)") != null) and (index("command(file)") != null) and (index("command(git)") != null)' config/antigravity/settings.tpl.json
The status should be success
The output should equal 'true'
End
End

Describe 'generated Factory settings'
It 'pins Droid to its built-in DeepSeek Flash model and keeps CLIProxy customs'
When run jq -e '.sessionDefaultSettings.model == "__DEEPSEEK_FLASH_0731__" and (.customModels | length) == 4 and any(.customModels[]; .id == "custom:__DEEPSEEK_FLASH__-0" and .baseUrl == "https://cliproxy.shunkakinoki.com/v1") and any(.customModels[]; .id == "custom:__GPT_LUNA__-1" and .model == "__GPT_LUNA__" and .baseUrl == "https://cliproxy.shunkakinoki.com/v1") and any(.customModels[]; .id == "custom:free-2" and .model == "free" and .baseUrl == "https://cliproxy.shunkakinoki.com/v1") and any(.customModels[]; .id == "custom:__DEEPSEEK_FLASH_UNCENSORED__-3" and .model == "__DEEPSEEK_FLASH_UNCENSORED__" and .baseUrl == "https://cliproxy.shunkakinoki.com/v1")' config/factory/settings.tpl.json
The status should be success
The output should equal 'true'
End
End

Describe 'OpenCode runtime fallback'
It 'uses GPT-OSS 120B as the explicit default and code-reviewer model'
When run bash -c "sed -E '/^[[:space:]]*\\/\\//d' config/opencode/opencode.jsonc | jq -e '.model == {providerID: \"shunkakinoki\", model: \"openai-gpt-oss-120b\"} and .agents[\"code-reviewer\"].model == {providerID: \"shunkakinoki\", model: \"openai-gpt-oss-120b\"}' >/dev/null"
The status should be success
End

It 'defaults prompt cache keys off for CLIProxy providers and enables them per non-bulk model'
When run bash -c "sed -E '/^[[:space:]]*\\/\\//d' config/opencode/opencode.jsonc | jq -e '.providers.shunkakinoki.compatibility.supportsPromptCacheKey == false and .providers.cliproxyapi.compatibility.supportsPromptCacheKey == false and .providers.shunkakinoki.models[\"gpt-6-luna\"].compatibility.supportsPromptCacheKey == true and .providers.shunkakinoki.models[\"claude-opus-5-6\"].compatibility == {supportsPromptCacheKey: true, cacheFormat: \"anthropic\"} and .providers.shunkakinoki.models[\"openai-gpt-oss-120b\"].compatibility == null' >/dev/null"
The status should be success
End

It 'uses GPT-OSS 20B for the title agent model'
When run bash -c "sed -E '/^[[:space:]]*\\/\\//d' config/opencode/opencode.jsonc | jq -e '.agents.title.model == {providerID: \"shunkakinoki\", model: \"openai-gpt-oss-20b\"}' >/dev/null"
The status should be success
End

It 'pins the audited OpenCode runtime fallback plugin release'
When run bash -c "grep -q '\"opencode-runtime-fallback@0.2.3\"' config/opencode/opencode.jsonc"
The status should be success
End

It 'generates the Surplus-first OpenCode fallback chain'
When run bash -c "jq -e '.model == null and .retry_on_errors == [401,404,429,500,502,503,504,524] and .retryable_error_patterns == [\"unknown provider for model\",\"Model is unavailable\"] and .max_fallback_attempts == 9 and .fallback_models == [\"shunkakinoki/gemma-4-26b-a4b-it\",\"shunkakinoki/gemma-4-31b\",\"shunkakinoki/openai-gpt-oss-120b\",\"shunkakinoki/openai-gpt-oss-safeguard-20b\",\"shunkakinoki/openai-gpt-oss-20b\",\"shunkakinoki/qwen3-coder-next\",\"shunkakinoki/nvidia-nemotron-3-super-120b\",\"shunkakinoki/qwen3-235b-a22b-2507\",\"shunkakinoki/qwen3-next-80b-a3b-instruct\"]' config/opencode/opencode-fallback.jsonc >/dev/null"
The status should be success
End

It 'registers the Surplus /min99 bulk pool and keeps GPT-OSS 120B off unfloored Surplus'
When run bash -c "jq -e '.[\"gpt-oss-120b\"] == \"openai-gpt-oss-120b\" and .[\"qwen-27b\"] == \"qwen-3-8-27b\" and .[\"gemini-flash-lite\"] == \"gemini-3.1-flash-lite\" and .[\"gemma-4-31b-it\"] == \"gemma-4-31b-it\" and .[\"gemma-26b\"] == \"gemma-4-26b-a4b-it\" and .[\"qwen3-next-80b-a3b-instruct\"] == \"qwen3-next-80b-a3b-instruct\" and .[\"nvidia-nemotron-3-super-120b\"] == \"nvidia-nemotron-3-super-120b\"' models.bulks.json >/dev/null && bulk=\$(sed -n '/name: \"surplus-bulk\"/,/name: \"surplus-bulk-min98\"/p' config/cliproxyapi/config.template.yaml) && grep -Fq 'base-url: \"https://api.surplusintelligence.ai/min99/v1\"' <<<\"\$bulk\" && for id in openai-gpt-oss-120b openai-gpt-oss-20b gemma-4-31b gemma-4-31b-it gemma-4-26b-a4b-it mistral-5-nano mistral-5-flash hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b qwen3-next-80b-a3b-instruct nvidia-nemotron-3-super-120b deepseek-v3.2 qwen-3-8-27b nvidia-nemotron-nano-12b-v2 openai-gpt-oss-safeguard-120b palmyra-vision-7b; do grep -A 1 \"name: \\\"\$id\\\"\" <<<\"\$bulk\" | grep -Fq 'alias: \"surplus-bulk\"' || exit 1; grep -A 1 \"name: \\\"\$id\\\"\" <<<\"\$bulk\" | grep -Fq \"alias: \\\"\$id\\\"\" || exit 1; done && for id in gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1017 glm-5.3-flash qwen3-coder-30b-a3b-instruct; do grep -A 1 \"name: \\\"\$id\\\"\" <<<\"\$bulk\" | grep -Fq \"alias: \\\"\$id\\\"\" || exit 1; done && ! grep -Fq 'name: \"deepseek-v4.1-flash\"' <<<\"\$bulk\" && ! awk '/^  - name: \"surplus\"\$/ { in_section=1; next } in_section && /^  - name: / { in_section=0 } in_section && index(\$0, \"openai-gpt-oss-120b\") { found=1 } END { exit !found }' config/cliproxyapi/config.template.yaml"
The status should be success
End

check_surplus_catalogs() {
  python3 - <<'PY'
import json, re
from pathlib import Path

bulk = set(json.loads(Path("models.bulks.json").read_text()).values())
core = set(json.loads(Path("models.json").read_text()).values())
known = bulk | core
pi = {m["id"]: m for m in json.loads(Path("config/pi/models.json").read_text())["providers"]["cliproxyapi"]["models"]}
prices = json.loads(Path("config/tokscale/custom-pricing.json").read_text())["models"]
config = Path("config/opencode/opencode.jsonc").read_text()
providers = json.loads(re.sub(r"(?m)^\s*//.*$", "", config))["providers"]
tools = {
    "glm-5.4",
    "glm-4.5-air",
    "qwen3-coder",
    "devstral-2-123b",
    "gpt-6-luna",
    "gpt-5.6-luna",
    "gemini-3-5-flash-lite",
    "qwen3-next-80b-a3b-instruct",
    "nvidia-nemotron-3-super-120b",
    "gemma-4-e2b",
    "mistral-5-nano",
    "mistral-5-flash",
    "hy4-flash",
    "nvidia-nemotron-3-5-lightning-30b-a3b",
}
multimodal_models = {"gpt-6-luna", "gpt-5.6-luna", "gemini-3-5-flash-lite", "gemma-4-e2b", "mistral-5-nano", "mistral-5-flash", "hy4-flash"}
for model in tools | {"qwen3-coder-next", "deepseek-v3.1", "qwen3-coder-30b-a3b-instruct"}:
    assert model in known, model
    entry, rate = pi[model], prices[model]
    for provider in ("cliproxyapi", "shunkakinoki"):
        client = providers[provider]["models"][model]
        assert client["capabilities"]["tools"] == (model in tools), model
        if model == "glm-5.4":
            inputs = ["text", "image", "video"]
        elif model in multimodal_models:
            inputs = ["text", "image"]
        else:
            inputs = ["text"]
        assert client["capabilities"]["input"] == inputs, model
        assert entry["input"] == [kind for kind in inputs if kind != "video"], model
        assert client["limit"] == {"context": entry["contextWindow"], "output": entry["maxTokens"]}, model
        cost = client["cost"][0]
        assert cost["input"] == entry["cost"]["input"] == rate["input_cost_per_million_tokens"], model
        assert cost["output"] == entry["cost"]["output"] == rate["output_cost_per_million_tokens"], model
        assert cost["cache"]["read"] == entry["cost"]["cacheRead"] == rate["cache_read_input_token_cost_per_million_tokens"], model
        assert cost["cache"]["write"] == entry["cost"]["cacheWrite"] == rate["cache_creation_input_token_cost_per_million_tokens"], model

expected_contexts = {
    "openai-gpt-oss-20b": 128000,
    "openai-gpt-oss-safeguard-20b": 128000,
    "openai-gpt-oss-120b": 128000,
    "qwen3-next-80b-a3b-instruct": 256000,
    "nvidia-nemotron-3-super-120b": 256000,
    "qwen3-coder-30b-a3b-instruct": 256000,
    "qwen3-coder": 256000,
    "devstral-2-123b": 256000,
    "gemini-3-flash-preview": 256000,
    "qwen3.6-27b": 256000,
    "gemma-4-31b": 256000,
    "gemma-4-31b-it": 262144,
    "gemma-4-26b-a4b-it": 262144,
    "gemma-4-e2b": 128000,
    "mistral-5-nano": 1048576,
    "mistral-5-flash": 1048576,
    "hy4-flash": 1048576,
    "nvidia-nemotron-3-5-lightning-30b-a3b": 1000000,
    "gemini-3.1-flash-lite": 1000000,
    "gemini-3-5-flash-lite": 1000000,
    "gpt-6-luna": 1050000,
    "gpt-5.6-luna": 1050000,
}
for model, ctx in expected_contexts.items():
    assert model in known, f"missing in model catalogs: {model}"
    assert model in pi, f"missing in pi models.json: {model}"
    assert pi[model]["contextWindow"] == ctx, (model, pi[model]["contextWindow"], ctx)
    assert model in prices, f"missing in tokscale custom-pricing.json: {model}"
    for provider in ("cliproxyapi", "shunkakinoki"):
        assert model in providers[provider]["models"], f"missing in opencode {provider}: {model}"
for eol_model in ("glm-5.3-flash",):
    assert eol_model not in bulk, f"EOL {eol_model} still in models.bulks.json"
for provider in ("cliproxyapi", "shunkakinoki"):
    n30 = providers[provider]["models"]["nvidia-nemotron-3-nano-30b-a3b"]
    assert n30["capabilities"] == {"tools": True, "input": ["text"], "output": ["text"]}, (provider, n30)
    assert n30["limit"] == {"context": 131072, "output": 32768}, (provider, n30)
    assert n30["cost"] == [{"input": 0.06, "output": 0.24, "cache": {"read": 0.012, "write": 0.06}}], (provider, n30)
PY
}

It 'aligns Surplus chat and coding models across Pi, both OpenCode providers and Tokscale'
When call check_surplus_catalogs
The status should be success
End

check_opencode_new_surplus_metadata() {
  python3 - <<'PY'
import json, re
from pathlib import Path

pi = {m["id"]: m for m in json.loads(Path("config/pi/models.json").read_text())["providers"]["cliproxyapi"]["models"]}
prices = json.loads(Path("config/tokscale/custom-pricing.json").read_text())["models"]
providers = json.loads(re.sub(r"(?m)^\s*//.*$", "", Path("config/opencode/opencode.jsonc").read_text()))["providers"]
for provider in ("cliproxyapi", "shunkakinoki"):
    for model in ("gemma-4-31b", "mistral-5-nano", "mistral-5-flash", "hy4-flash", "nvidia-nemotron-3-5-lightning-30b-a3b", "qwen-3-8-27b", "deepseek-v3.2", "qwen3.6-27b", "palmyra-vision-7b"):
        entry, rate = pi[model], prices[model]
        client = providers[provider]["models"][model]
        assert client["capabilities"] == {"tools": True, "input": entry["input"], "output": ["text"]}, (provider, model, client)
        assert client["limit"] == {"context": entry["contextWindow"], "output": entry["maxTokens"]}, (provider, model, client)
        cost = client["cost"][0]
        assert cost["input"] == entry["cost"]["input"] == rate["input_cost_per_million_tokens"], (provider, model, cost)
        assert cost["output"] == entry["cost"]["output"] == rate["output_cost_per_million_tokens"], (provider, model, cost)
        assert cost["cache"]["read"] == entry["cost"]["cacheRead"] == rate["cache_read_input_token_cost_per_million_tokens"], (provider, model, cost)
        assert cost["cache"]["write"] == entry["cost"]["cacheWrite"] == rate.get("cache_creation_input_token_cost_per_million_tokens", 0), (provider, model, cost)
PY
}

It 'preserves capabilities, limits and costs in OpenCode for qwen-3-8-27b and sibling Surplus models'
When call check_opencode_new_surplus_metadata
The status should be success
End

It 'generates the CLIProxyAPI DeepSeek Flash model'
When run bash -c "awk '/\"cliproxyapi\"/,/\"lmstudio\"/ { if (index(\$0, \"deepseek-v4.1-flash\")) found=1 } END { exit !found }' config/opencode/opencode.jsonc"
The status should be success
End

It 'exposes the uncensored DeepSeek alias in the model catalogs'
When run bash -c "grep -q 'deepseek-v4.1-flash-uncensored' config/opencode/opencode.jsonc && jq -e '.models.providers.cliproxy.models | any(.id == \"deepseek-v4.1-flash-uncensored\")' config/openclaw/openclaw.template.json >/dev/null && grep -q 'id: deepseek-v4.1-flash-uncensored' config/omp/models.yml && jq -e '.providers.cliproxyapi.models | any(.id == \"deepseek-v4.1-flash-uncensored\")' config/pi/models.json >/dev/null && jq -e '.customModels | any(.model == \"deepseek-v4.1-flash-uncensored\")' config/factory/settings.json >/dev/null && grep -q 'name: deepseek-v4.1-flash-uncensored' config/aichat/config.yaml && grep -q 'model_name: deepseek-v4.1-flash-uncensored' config/llm/extra-openai-models.yaml"
The status should be success
End

It 'renders T3 Code favorites and model selections from models.json'
When run bash -c "jq -e '([.favorites[].model, .defaultModelSelection.model, .fallbackModelSelection.model, .textGenerationModelSelection.model, .reviewGuideModelSelection.model] | all(test(\"__[A-Z0-9_]+__\")))' config/t3code/server-settings.tpl.json >/dev/null && jq -e --slurpfile m models.json '(.favorites | any(.provider == \"opencode\" and .model == (\"shunkakinoki/\" + \$m[0][\"deepseek-flash-uncensored\"]))) and (.favorites | any(.provider == \"claude-cliproxy\" and .model == \$m[0][\"claude-opus\"])) and (.favorites | any(.provider == \"codex-cliproxy\" and .model == \$m[0][\"gpt-astra\"])) and (.favorites | any(.provider == \"claude-cliproxy\" and .model == \$m[0][\"claude-fable\"])) and (.favorites | any(.provider == \"antigravity\" and .model == \$m[0][\"gemini-neon\"])) and .defaultModelSelection == {instanceId: \"codex\", model: \$m[0][\"gpt-astra\"]} and .fallbackModelSelection.model == \$m[0][\"gpt-sol\"] and .textGenerationModelSelection.model == \$m[0][\"gpt-luna\"] and .reviewGuideModelSelection.model == \$m[0][\"gpt-sol\"]' config/t3code/server-settings.json >/dev/null"
The status should be success
End

It 'generates the OMP free default role'
When run bash -c "grep 'default: \"cliproxyapi/free\"' config/omp/config.yml"
The output should include 'cliproxyapi/free'
End

It 'routes every OMP role through remote CLIProxyAPI'
When run bash -c "sed -n '/^modelRoles:/,/^# ====/p' config/omp/config.yml | grep -E '^  (default|smol|slow|vision|plan|commit|task):' | grep -v 'cliproxyapi/' || true"
The output should equal ''
End

It 'keeps CLIProxyAPI as the primary OMP model source'
When run bash -c "grep -A2 'enabledModels:' config/omp/config.yml | grep 'cliproxyapi/\*'"
The output should include 'cliproxyapi/*'
End

It 'enables OMP OpenRouter models alongside CLIProxyAPI'
When run bash -c "grep -A2 'enabledModels:' config/omp/config.yml"
The output should include 'cliproxyapi/*'
The output should include 'openrouter/*'
End

It 'uses the free-tier CLIProxy fallback chain for OMP'
When run bash -c "sed -n '/^  fallbackChains:/,/^  fallbackRevertPolicy/p' config/omp/config.yml"
The output should include 'cliproxyapi/deepseek-v4.1-flash-1017'
The output should include 'cliproxyapi/free'
The output should not include 'openai-codex/'
End

It 'keeps the OMP model registry placeholder in the template'
When run bash -c "grep 'id: __DEEPSEEK_FLASH__' config/omp/models.tpl.yml"
The output should include '__DEEPSEEK_FLASH__'
End
End

Describe 'runtime model fallback'
It 'keeps Pi OpenRouter discovery enabled'
When run bash -c "jq -e '(.enabledModels | index(\"openrouter/**\") != null) and (.enabledModels | index(\"openrouter-preset/**\") == null)' config/pi/settings.json >/dev/null && jq -e '(.enabledModels | index(\"openrouter/**\") != null) and (.enabledModels | index(\"openrouter-preset/**\") == null)' config/pi/settings.tpl.json >/dev/null"
The status should be success
End

It 'points Pi cliproxyapi at remote CLIProxy'
When run bash -c "jq -e '.providers.cliproxyapi.baseUrl == \"https://cliproxy.shunkakinoki.com/v1\"' config/pi/models.json >/dev/null && jq -e '.providers.cliproxyapi.baseUrl == \"https://cliproxy.shunkakinoki.com/v1\"' config/pi/models.tpl.json >/dev/null"
The status should be success
End

It 'generates the Surplus-first CLIProxy Pi fallback chain'
When run bash -c "jq -e '.enabled == true and .retry_on_errors == [401,404,429,500,502,503,504,524] and .max_fallback_attempts == 9 and .fallback_models == [\"cliproxyapi/gemma-4-26b-a4b-it\",\"cliproxyapi/gemma-4-31b\",\"cliproxyapi/openai-gpt-oss-120b\",\"cliproxyapi/openai-gpt-oss-safeguard-20b\",\"cliproxyapi/openai-gpt-oss-20b\",\"cliproxyapi/qwen3-coder-next\",\"cliproxyapi/nvidia-nemotron-3-super-120b\",\"cliproxyapi/qwen3-235b-a22b-2507\",\"cliproxyapi/qwen3-next-80b-a3b-instruct\"]' config/pi/fallback.json >/dev/null"
The status should be success
End

It 'resolves every Pi fallback model against the Pi registry'
# pi.modelRegistry.find(provider, id) returns undefined for anything missing
# here, which would cool the whole chain down as "unavailable" at runtime.
When run bash -c "known=\$(jq -r '.providers | to_entries[] | .key as \$p | .value.models[] | \"\(\$p)/\(.id)\"' config/pi/models.json) && jq -r '.fallback_models[]' config/pi/fallback.json | while IFS= read -r ref; do printf '%s\n' \"\$known\" | grep -Fxq \"\$ref\" || { echo \"unresolvable: \$ref\"; exit 1; }; done"
The status should be success
End

It 'keeps the Pi policy schema within the OpenCode schema'
When run bash -c "pi=\$(jq -Sc 'keys' config/pi/fallback.json) && jq -Se --argjson pi \"\$pi\" '(keys - \$pi) == [\"timeout_seconds\"]' config/opencode/opencode-fallback.jsonc >/dev/null"
The status should be success
End

It 'omits the OpenCode-only timeout knob a Pi extension cannot honor'
When run bash -c "! grep -q 'timeout_seconds' config/pi/fallback.json && ! grep -qE '^\s+timeout_seconds' config/pi/fallback.ts"
The status should be success
End

It 'ships the Pi fallback as a single self-contained extension'
When run bash -c "grep -q 'export default function piRuntimeFallback' config/pi/fallback.ts && grep -q '\".pi/agent/extensions/fallback.ts\"' config/pi/default.nix && [ ! -e config/shared/fallback ]"
The status should be success
End

It 'never leaves an OMP role on the last entry of the chain it inherits'
# OMP resolves candidates positionally, by exact selector then by base selector
# (provider stripped), so a role matching either way at the tail gets none.
When call omp_fallback_chain_tails_ok config/omp/config.yml
The status should be success
End

It 'uses OMP native retry fallback chains instead of an extension'
When run bash -c "[ ! -e config/omp/fallback.ts ] && [ ! -e config/omp/fallback.json ] && grep -q 'modelFallback: true' config/omp/config.yml && grep -q 'fallbackRevertPolicy: \"cooldown-expiry\"' config/omp/config.yml"
The status should be success
End
End

Describe 'CLIProxyAPI routing'
It 'hydrates the OMP remote CLIProxyAPI catalog without the retired model'
When run bash -c "grep -q 'baseUrl: https://cliproxy.shunkakinoki.com/v1' config/omp/models.yml && grep -q 'auth: apiKey' config/omp/models.yml && grep -q 'type: openai-models-list' config/omp/models.yml && grep -q 'id: deepseek-v4.1-flash' config/omp/models.yml && grep -q 'id: free' config/omp/models.yml && ! grep -q 'id: gemma-4-31b-it' config/omp/models.yml && ! grep -q 'id: glm-4.7' config/omp/models.yml && ! grep -q '__DEEPSEEK_FLASH__' config/omp/models.yml"
The status should be success
End

It 'generates the DeepSeek Flash route in CliProxy'
When run bash -c "awk '/name: \"opencode\"/,/name: \"verboo\"/ { if (\$0 ~ /name: \"deepseek-v4-flash\"/) found=1 } END { exit !found }' config/cliproxyapi/config.template.yaml"
The status should be success
End

It 'keeps paid DeepSeek models off OpenRouter while retaining the OpenCode Go route in CliProxy'
When run bash -c "for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  section=\$(sed -n '/^  - name: \"openrouter\"/,/^  - name: \"z-ai\"/p' \"\$file\")
  ! grep -E '^[[:space:]]*-[[:space:]]*name:' <<<\"\$section\" | grep -qi deepseek || exit 1
  awk '/^  - name: \"opencode\"/,/^  - name: \"ollama-cloud\"/ { if (\$0 ~ /alias: \"deepseek-v4\\.1-flash\"/) found=1 } END { exit !found }' \"\$file\" || exit 1
done"
The status should be success
End

It 'maps the OpenRouter free tiers and isolated router fallback to the canonical alias'
When run bash -c "section=\$(sed -n '/name: \"openrouter-free\"/,/name: \"z-ai\"/p' config/cliproxyapi/config.template.yaml); grep -q 'name: \"nvidia/nemotron-3-ultra-550b-a55b:free\"' <<<\"\$section\" && grep -q 'name: \"openrouter/free\"' <<<\"\$section\" && grep -q 'alias: \"free\"' <<<\"\$section\""
The status should be success
End

It 'does not expose a main alias through OpenCode or CLIProxy'
When run bash -c "! grep -q '\"main\": {' config/opencode/opencode.jsonc && ! grep -q 'alias: \"main\"' config/cliproxyapi/config.template.yaml"
The status should be success
End

It 'hydrates the versioned Aliyun DeepSeek model behind the canonical alias'
When run bash -c "section=\$(sed -n '/name: \"aliyun\"/,/name: \"opencode\"/p' config/cliproxyapi/config.template.yaml); grep -q 'name: \"deepseek-v4-flash-0731\"' <<<\"\$section\" && grep -q 'alias: \"deepseek-v4.1-flash\"' <<<\"\$section\""
The status should be success
End

It 'keeps the uncensored Morph route first and OpenCode last in the DeepSeek provider chain'
When run bash -c "grep -A 2 'name: \"morph-deepseek\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 304' && grep -A 2 'name: \"surplus-bulk\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 305' && grep -A 2 'name: \"surplus-bulk-min98\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 304' && ! grep -Fq 'name: \"surplus-bulk-min95\"' config/cliproxyapi/config.template.yaml && ! grep -Fq 'name: \"surplus-deepseek-min95\"' config/cliproxyapi/config.template.yaml && grep -A 2 'name: \"surplus-deepseek\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 301' && grep -A 2 'name: \"opencode\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 90' && grep -A 2 'name: \"aliyun\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 200' && grep -A 2 'name: \"verboo\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 150' && grep -A 2 'name: \"openrouter\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 100' && grep -A 2 'name: \"surplus\"' config/cliproxyapi/config.template.yaml | grep -q 'priority: 150'"
The status should be success
End

It 'hydrates every free campaign model from models.free.json'
When run bash -c "! grep -E '^      - name: \"(stealth/|[^_\"]*-free\")' config/cliproxyapi/config.tpl.yaml && jq -r '.[]' models.free.json | while IFS= read -r id; do grep -Fq \"name: \\\"\$id\\\"\" config/cliproxyapi/config.template.yaml || grep -Fq \"alias: \\\"\$id\\\"\" config/cliproxyapi/config.template.yaml || { echo \"missing: \$id\"; exit 1; }; done"
The status should be success
End

It 'hydrates every bulk model from models.bulks.json and keeps keys disjoint from models.json'
When run bash -c "jq -en --slurpfile core models.json --slurpfile bulk models.bulks.json '[(\$core[0] | keys[]) as \$k | select(\$bulk[0] | has(\$k)) | \$k] | length == 0' >/dev/null && jq -r '.[]' models.bulks.json | while IFS= read -r id; do grep -Fq \"name: \\\"\$id\\\"\" config/cliproxyapi/config.template.yaml || grep -Fq \"alias: \\\"\$id\\\"\" config/cliproxyapi/config.template.yaml || { echo \"missing bulk model: \$id\"; exit 1; }; done"
The status should be success
End

It 'only exposes the routed models through the compatibility aliases'
When run bash -c "allowed=\$(jq -r '.[\"gpt-luna\"], .[\"gemini-flash\"], .[\"deepseek-flash\"], .[\"deepseek-flash-uncensored\"], .[\"gemini-neon\"], (.[\"gemini-neon\"] + (\"-low\", \"-medium\", \"-high\", \"-xhigh\"))' models.json; jq -r '.[]' models.bulks.json; jq -r '.[]' models.free.json; printf '%s\n' surplus-bulk deepseek-v4-flash deepseek-v4.1-flash deepseek-v4.1-flash-1214 priority:free claude-haiku claude-haiku-5-5 qwen4-35b-a3b glm-5.3-flash mimo-v2.6-flash inkling-2-mini inkling-2-mini-pi kimi-k3.1-pro ergo); while IFS= read -r alias; do base=\"\${alias#untrusted/}\"; [ \"\$alias\" = free ] || printf '%s\n' \"\$allowed\" | grep -Fxq \"\$alias\" || { [ \"\$alias\" != \"\$base\" ] && printf '%s\n' \"\$allowed\" | grep -Fxq \"\$base\"; } || { echo \"unexpected alias: \$alias\"; exit 1; }; done < <(sed -n 's/^[[:space:]]*alias: \"\\(.*\\)\"/\\1/p' config/cliproxyapi/config.template.yaml)"
The status should be success
End
End

Describe 'Codex subagent defaults'
It 'keeps the subagent model as a placeholder in the template'
When run bash -c "sed -n '/^\[agents\]/,/^\[/p' config/codex/config.tpl.toml | grep 'default_subagent_model'"
The output should include '__GPT_LUNA__'
End

It 'hydrates the subagent model from models.json'
When run bash -c "sed -n '/^\[agents\]/,/^\[/p' config/codex/config.toml | grep 'default_subagent_model'"
The output should include 'gpt-6-luna'
The output should not include '__GPT_LUNA__'
End

It 'enables the agents section'
When run bash -c "sed -n '/^\[agents\]/,/^\[/p' config/codex/config.toml | grep 'enabled'"
The output should include 'enabled = true'
End

It 'uses only the canonical per-session concurrency setting'
When run bash -c "for file in config/codex/config.tpl.toml config/codex/config.toml; do agents=\$(sed -n '/^\[agents\]/,/^\[/p' \"\$file\"); test \"\$(printf '%s\n' \"\$agents\" | grep -Ec '^(max_threads|max_concurrent_threads_per_session) = ')\" -eq 1 && printf '%s\n' \"\$agents\" | grep -qx 'max_concurrent_threads_per_session = 300' || exit 1; done"
The status should be success
End

It 'runs subagents at max reasoning effort'
When run bash -c "sed -n '/^\[agents\]/,/^\[/p' config/codex/config.toml | grep 'default_subagent_reasoning_effort'"
The output should include 'max'
End

It 'omits the unrecognized reasoning effort allowlist'
When run bash -c "for file in config/codex/config.tpl.toml config/codex/config.toml; do ! grep -q '^enabled-reasoning-efforts[[:space:]]*=' \"\$file\" || exit 1; done"
The status should be success
End
End

Describe 'Claude model hydration'
It 'keeps Claude model IDs as placeholders in the template'
When run bash -c "grep -c '__CLAUDE_' config/claude/settings.tpl.json"
The output should eq '4'
End

It 'hydrates the subagent and alias pins from models.json'
When run jq -c '.env | [.CLAUDE_CODE_SUBAGENT_MODEL, .ANTHROPIC_DEFAULT_OPUS_MODEL, .ANTHROPIC_DEFAULT_SONNET_MODEL, .ANTHROPIC_DEFAULT_HAIKU_MODEL]' config/claude/settings.json
The output should eq '["claude-opus-5-6","claude-opus-5-6","claude-sonnet-5-6","claude-sonnet-5-6"]'
End

It 'preserves the MemPalace chunk cap in the template and generated settings'
When run bash -c "for file in config/claude/settings.tpl.json config/claude/settings.json; do jq -e '.env.MEMPALACE_MAX_CHUNKS_PER_FILE == \"300\"' \"\$file\" >/dev/null || exit 1; done"
The status should be success
End

It 'keeps the subagent prompt cache TTL at one hour in the template and generated settings'
When run bash -c "for file in config/claude/settings.tpl.json config/claude/settings.json; do jq -e '.subagentPromptCacheTtl == \"1h\"' \"\$file\" >/dev/null || exit 1; done"
The status should be success
End

It 'keeps model IDs out of the Moshi hook fragment'
When run bash -c "! grep -Eq 'ANTHROPIC_DEFAULT_|CLAUDE_CODE_SUBAGENT_MODEL' generated/hooks/moshi/claude/settings.json"
The status should be success
End
End

Describe 'Codex feature flags'
It 'omits unrecognized, deprecated, and removed feature flags'
When run bash -c "removed='apply_patch_freeform apps_mcp_path_override builtin_mcp child_agents_md codex_git_commit enable_fanout external_migration general_analytics js_repl js_repl_tools_only multi_agent personality plugin_hooks realtime_conversation remote_compaction_v2 remote_control responses_websocket_response_processed shell_zsh_fork skill_env_var_dependency_prompt terminal_resize_reflow tool_search tool_search_always_defer_mcp_tools unavailable_dummy_tools undo voice_transcription workspace_owner_usage_nudge'; for file in config/codex/config.tpl.toml config/codex/config.toml; do features=\$(sed -n '/^\[features\]$/,/^\[/p' \"\$file\"); for flag in \$removed; do ! printf '%s\n' \"\$features\" | grep -q \"^\${flag}[[:space:]]*=\" || exit 1; done; done"
The status should be success
End
End

Describe 'Codex named profile model hydration'
It 'propagates independent Astra, Sol, and Luna selections into the named profiles'
FIXTURE="$(mktemp -d)"
mkdir -p "$FIXTURE/scripts" "$FIXTURE/config/codex/profiles"
cp -f "$SCRIPT" "$FIXTURE/scripts/llm-update.sh"
cp -f config/codex/profiles/*.tpl.toml "$FIXTURE/config/codex/profiles/"
jq '.["gpt-astra"] = "astra-fixture" | .["gpt-sol"] = "sol-fixture" | .["gpt-luna"] = "luna-fixture"' models.json >"$FIXTURE/models.json"
cp -f models.bulks.json "$FIXTURE/models.bulks.json"
cp -f models.free.json "$FIXTURE/models.free.json"
When run bash -c 'bash "$1/scripts/llm-update.sh" >/dev/null && for profile in cliproxy-astra cliproxy-sol cliproxy-luna cliproxy; do grep "^model = " "$1/config/codex/profiles/$profile.config.toml"; done' _ "$FIXTURE"
The status should be success
The line 1 should eq 'model = "astra-fixture"'
The line 2 should eq 'model = "sol-fixture"'
The line 3 should eq 'model = "luna-fixture"'
The line 4 should eq 'model = "luna-fixture"'
End
End

Describe 'jq pretty-printing'
It 'defines a jq pretty function for model names'
When run bash -c "grep 'def pretty' '$SCRIPT'"
The output should include 'def pretty'
End

It 'capitalizes Claude model names'
When run bash -c "grep 'Claude' '$SCRIPT'"
The output should include 'Claude'
End
End

Describe 'placeholder generation'
It 'converts keys to uppercase placeholders'
When run bash -c "grep 'placeholder=' '$SCRIPT'"
The output should include '__'
End

It 'generates PRETTY variant placeholders'
When run bash -c "grep '_PRETTY__' '$SCRIPT'"
The output should include '_PRETTY__'
End

It 'generates NONDOT variant placeholders'
When run bash -c "grep '_NONDOT__' '$SCRIPT'"
The output should include '_NONDOT__'
End

It 'supports provider-specific override placeholders'
When run bash -c "grep 'add_model_override' '$SCRIPT'"
The output should include 'add_model_override'
The output should include 'gpt-image'
The output should include 'openrouter'
The output should include 'deepseek-flash'
The output should include '0731'
The output should include 'zen'
End
End

Describe 'provider-specific override resolution'
setup_provider_override_fixture() {
  TEMP_ROOT=$(mktemp -d)

  mkdir -p "$TEMP_ROOT/scripts" "$TEMP_ROOT/config/cliproxyapi"
  cp -f "$SCRIPT" "$TEMP_ROOT/scripts/llm-update.sh"
  cp -f "$PWD/models.json" "$TEMP_ROOT/models.json"
  cp -f "$PWD/models.bulks.json" "$TEMP_ROOT/models.bulks.json"
  cp -f "$PWD/models.free.json" "$TEMP_ROOT/models.free.json"

  cat >"$TEMP_ROOT/config/cliproxyapi/config.tpl.yaml" <<'EOF'
openai-compatibility:
  - name: "openrouter"
    models:
      - name: "__GPT_IMAGE_OPENROUTER__"
        alias: "__GPT_IMAGE__"
EOF
}

cleanup_provider_override_fixture() {
  rm -rf "$TEMP_ROOT"
}

Before 'setup_provider_override_fixture'
After 'cleanup_provider_override_fixture'

It 'replaces provider-specific placeholders in generated configs'
When run bash -c "cd '$TEMP_ROOT' && bash scripts/llm-update.sh >/dev/null && cat config/cliproxyapi/config.template.yaml"
The output should include 'openai/gpt-5.4-image-2'
The output should include 'gpt-image-2'
The output should not include '__GPT_IMAGE_OPENROUTER__'
End
End

Describe 'failure handling'
setup_failure_fixture() {
  TEMP_ROOT=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  TARGET="$TEMP_ROOT/home-manager/programs/fish/functions/_pixelh_function.fish"

  mkdir -p "$TEMP_ROOT/scripts" "$(dirname "$TARGET")"
  cp -f "$SCRIPT" "$TEMP_ROOT/scripts/llm-update.sh"
  cp -f "$PWD/models.json" "$TEMP_ROOT/models.json"
  cp -f "$PWD/models.bulks.json" "$TEMP_ROOT/models.bulks.json"
  cp -f "$PWD/models.free.json" "$TEMP_ROOT/models.free.json"
  cp -f "$PWD/home-manager/programs/fish/functions/_pixelh_function.tpl.fish" "$TEMP_ROOT/home-manager/programs/fish/functions/_pixelh_function.tpl.fish"
  printf 'sentinel\n' >"$TARGET"

  cat >"$MOCK_BIN/jq" <<'EOF'
#!/usr/bin/env bash
echo "mock jq failure" >&2
exit 127
EOF
  chmod +x "$MOCK_BIN/jq"

  REAL_BIN_DIRS=$(
    for cmd in bash dirname mktemp mv sed tr awk paste; do
      dirname "$(command -v "$cmd")"
    done | awk '!seen[$0]++ { printf "%s%s", sep, $0; sep=":" }'
  )
}

cleanup_failure_fixture() {
  rm -rf "$TEMP_ROOT" "$MOCK_BIN"
}

Before 'setup_failure_fixture'
After 'cleanup_failure_fixture'

It 'fails fast when jq is unavailable'
When run bash -c "PATH='$MOCK_BIN:$REAL_BIN_DIRS' bash '$TEMP_ROOT/scripts/llm-update.sh' >/dev/null 2>&1"
The status should not be success
End

It 'preserves generated outputs when jq is unavailable'
When run bash -c "PATH='$MOCK_BIN:$REAL_BIN_DIRS' bash '$TEMP_ROOT/scripts/llm-update.sh' >/dev/null 2>&1 || true; cat '$TARGET'"
The output should equal 'sentinel'
End

It 'fails cleanly when models.bulks.json is missing'
rm -f "$TEMP_ROOT/models.bulks.json"
When run bash "$TEMP_ROOT/scripts/llm-update.sh"
The status should be failure
The stderr should include 'models.bulks.json not found'
End

It 'fails cleanly when models.bulks.json duplicates a key from models.json'
jq '. + {"gpt-luna": "duplicate-model"}' "$PWD/models.bulks.json" >"$TEMP_ROOT/models.bulks.json"
When run bash "$TEMP_ROOT/scripts/llm-update.sh"
The status should be failure
The stderr should include 'duplicate model keys'
The stderr should include 'gpt-luna'
End
End

End
