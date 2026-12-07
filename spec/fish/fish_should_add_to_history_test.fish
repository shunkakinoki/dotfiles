set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/fish_should_add_to_history.fish

set or_tok (string join "" "sk-or-v1-" "a1b2c3d4e5f6a7b8c9d0")
set dp_tok (string join "" "dp.st." "prd.aB9kLm2PqR7vXy4Wz1Cd8Ef3Gh6Jk0Mn5")

@test "allows normal git commands" (fish_should_add_to_history "git status"; echo $status) = 0
@test "blocks inline API key assignments" (fish_should_add_to_history "OPENROUTER_API_KEY=secret echo hi"; echo $status) = 1
@test "blocks inline token assignments" (fish_should_add_to_history "export DOPPLER_TOKEN=abc"; echo $status) = 1
@test "blocks bare OpenRouter keys" (fish_should_add_to_history "echo $or_tok"; echo $status) = 1
@test "blocks bare Doppler service tokens" (fish_should_add_to_history "echo $dp_tok"; echo $status) = 1
@test "blocks doppler secrets commands" (fish_should_add_to_history "doppler secrets download --project dotfiles --config prd"; echo $status) = 1
set bearer_hdr (string join " " "Authorization:" "Bearer" "dummyvalue123")
@test "blocks bearer authorization headers" (fish_should_add_to_history "curl -H '$bearer_hdr' https://example.com"; echo $status) = 1
