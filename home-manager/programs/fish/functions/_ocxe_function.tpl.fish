function _ocxe_function --description "Run OpenCode with a free-form prompt"
  # Run OpenCode with a free-form prompt (spaces allowed)
  # Usage: ocxe [<prompt words...>]

  if test (count $argv) -gt 0; and contains -- "$argv[1]" --resume -r --continue -c
    if test (count $argv) -gt 1
      OPENCODE_CONFIG_CONTENT='{"model":"shunkakinoki/__DEEPSEEK_FLASH__"}' opencode --session "$argv[2]"
    else
      OPENCODE_CONFIG_CONTENT='{"model":"shunkakinoki/__DEEPSEEK_FLASH__"}' opencode --continue
    end
  else if test (count $argv) -eq 0
    OPENCODE_CONFIG_CONTENT='{"model":"shunkakinoki/__DEEPSEEK_FLASH__"}' opencode
  else
    set -l prompt (string join " " -- $argv)
    opencode run "$prompt" -m 'shunkakinoki/__DEEPSEEK_FLASH__'
  end
end
