# shellcheck shell=bash

Describe 'surplus-gate capacity failover proxy'
It 'passes all trust isolation, failover, cooldown, streaming, and hot-reload integration tests'
When run node --test "$PWD/home-manager/services/cliproxyapi/scripts/surplus-gate.test.mjs"
The status should be success
The output should include 'pass 8'
The output should include 'fail 0'
End
End
