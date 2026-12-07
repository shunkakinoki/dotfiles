# Exclude commands containing inline API keys, tokens, or Doppler secret fetches
# from Fish's persistent history file.
function fish_should_add_to_history
    set -l cmd $argv[1]
    if string match -q -r '(?i)(API_KEY|TOKEN|SECRET|PASSWORD)=\S+' -- "$cmd"
        return 1
    end
    if string match -q -r '(sk-or-v1-[0-9a-fA-F]{16,}|sk-ant-|dp\.(st|pt|ct|sa|audit|cli)\.|Authorization:\s*Bearer\s+\S+)' -- "$cmd"
        return 1
    end
    if string match -q -r '(^|\s)doppler\s+.*secrets\b' -- "$cmd"
        return 1
    end
    return 0
end
