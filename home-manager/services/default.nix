{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  crabbox = ./crabbox;
in
[
  ./audio-priority
  ./branch-archive
  ./brew-upgrader
  ./ci-box-warm
  (import ./cliproxyapi)
  ./cpa-manager-plus
  ./code-syncer
  crabbox
  ./disk-cleanup
  ./docker
  ./docker-postgres
  ./bwrap-apparmor
  ./firewall
  ./dotfiles-doppler-sync
  ./dotfiles-updater
  ./herdr
  ./hermes
  ./k3s
  ./kamino7-test-postgres
  ./keyd-application-mapper
  ./make-updater
  ./moshi-hook
  ./neverssl-keepalive
  ./night-shift
  (import ./obsidian { inherit config pkgs inputs; })
  ./qmd
  ./openclaw
  ./opencode-history-archive
  (import ./photo-booth-export { inherit pkgs; })
  ./roborev
  ./screenshot-clipboard
  ./ssh-agent
  (import ./t3-connect { inherit config inputs pkgs; })
  ./tokscale
  ./trace-secret-scrub
  ./traces-agent-uploads
]
