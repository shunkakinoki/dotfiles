#!/usr/bin/env bash

Describe 'Media generation catalogs'

It 'allows only the approved image models in default-first order'
When run jq -se 'length == 1 and .[0] == ["openai/gpt-5.4-image-2"]' models.image.json
The status should be success
The output should equal 'true'
End

It 'allows only the approved video models in default-first order'
When run jq -se 'length == 1 and .[0] == ["x-ai/grok-imagine-video-1.5-lite", "x-ai/grok-imagine-video-1.5", "bytedance/seedance-2.0-fast", "alibaba/wan-3.0", "black-forest-labs/flux-3-1-video", "minimax/hailuo-3-max", "google/veo-3.1-fast", "google/veo-3.1", "google/veo-3.1-lite"]' models.video.json
The status should be success
The output should equal 'true'
End

End
