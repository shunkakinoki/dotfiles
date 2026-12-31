#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'sync-rtk-rewrite.sh'
It 'shared rtk-rewrite.sh exists and is executable'
The path "$PWD/config/shared/hooks/rtk-rewrite.sh" should be executable
End
End
