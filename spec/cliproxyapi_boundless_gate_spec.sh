# shellcheck shell=bash

Describe 'boundless-gate concurrency proxy'
It 'passes all queue order, start rate, streaming, abort, and refusal integration tests'
When run node --test "$PWD/home-manager/services/cliproxyapi/scripts/boundless-gate.test.mjs"
The status should be success
The output should include 'pass 19'
The output should include 'fail 0'
End
End
