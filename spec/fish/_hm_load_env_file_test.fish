set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_hm_load_env_file.fish

set -x HM_PRINT_ENV_FILE (status dirname)/../../home-manager/modules/dotenv/print-env-file.sh

set tmpdir (mktemp -d)

# ── KEY=VALUE ──────────────────────────────────────────────
printf "FOO=bar\n" > $tmpdir/t.env
set -x DOTFILES_ENV_FILE $tmpdir/t.env
_hm_load_env_file
@test "parses KEY=VALUE" $FOO = bar

# ── double-quoted value ────────────────────────────────────
printf 'QVAL="hello world"\n' > $tmpdir/t.env
set -x DOTFILES_ENV_FILE $tmpdir/t.env
_hm_load_env_file
@test "strips double quotes" $QVAL = "hello world"

# ── single-quoted value ────────────────────────────────────
printf "SVAL='single quoted'\n" > $tmpdir/t.env
set -x DOTFILES_ENV_FILE $tmpdir/t.env
_hm_load_env_file
@test "strips single quotes" $SVAL = "single quoted"

# ── export prefix ─────────────────────────────────────────
printf "export EXPKEY=expval\n" > $tmpdir/t.env
set -x DOTFILES_ENV_FILE $tmpdir/t.env
_hm_load_env_file
@test "strips export prefix" $EXPKEY = expval

# ── comment and blank lines ───────────────────────────────
printf "# comment\n\nBARK=baz\n" > $tmpdir/t.env
set -x DOTFILES_ENV_FILE $tmpdir/t.env
_hm_load_env_file
@test "skips comments" $BARK = baz

# ── filtered OpenRouter keys ──────────────────────────────
set -e OPENROUTER_API_KEY OPENROUTER_BYOK_API_KEY OPENROUTER_BILLING_MANAGEMENT_KEY
printf "CLIPROXY_API_KEY=cp-val\nOPENROUTER_API_KEY=sk-or\nOPENROUTER_BYOK_API_KEY=sk-byok\nOPENROUTER_BILLING_MANAGEMENT_KEY=sk-mgmt\n" > $tmpdir/t.env
set -x DOTFILES_ENV_FILE $tmpdir/t.env
_hm_load_env_file
@test "exports normal keys alongside filtered OpenRouter keys" $CLIPROXY_API_KEY = cp-val
@test "filters OPENROUTER_API_KEY" (set -q OPENROUTER_API_KEY; echo $status) = 1
@test "filters OPENROUTER_BYOK_API_KEY" (set -q OPENROUTER_BYOK_API_KEY; echo $status) = 1
@test "filters OPENROUTER_BILLING_MANAGEMENT_KEY" (set -q OPENROUTER_BILLING_MANAGEMENT_KEY; echo $status) = 1

# ── filtered bot-account credentials ───────────────────────
set -e BOT_ACCOUNT_SERVICE_01_PASSWORD
printf "CLIPROXY_API_KEY=cp-val\nBOT_ACCOUNT_SERVICE_01_PASSWORD=bot-password\n" > $tmpdir/t.env
set -x DOTFILES_ENV_FILE $tmpdir/t.env
_hm_load_env_file
@test "filters BOT_ACCOUNT_* mailbox credentials" (set -q BOT_ACCOUNT_SERVICE_01_PASSWORD; echo $status) = 1

# ── missing env file ───────────────────────────────────────
set -e DOTFILES_ENV_FILE
set -x HOME $tmpdir
@test "returns 0 when no file" (_hm_load_env_file; echo done) = done

rm -rf $tmpdir
