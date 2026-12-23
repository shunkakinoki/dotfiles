# shellcheck shell=bash

Describe 'boundless-gate concurrency proxy'
It 'passes all FIFO semaphore, streaming, abort, and 429 integration tests'
When run node --test "$PWD/home-manager/services/cliproxyapi/scripts/boundless-gate.test.mjs"
The status should be success
The output should include 'pass 4'
The output should include 'fail 0'
End
End
