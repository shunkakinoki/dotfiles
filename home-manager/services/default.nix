{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  audioPriority = ./audio-priority;
  brewUpgrader = import ./brew-upgrader { inherit pkgs; };
  caam = import ./caam;
  cass = import ./cass { inherit pkgs; };
  ciBoxWarm = ./ci-box-warm;
  cliproxyapi = import ./cliproxyapi;
  cpaManagerPlus = ./cpa-manager-plus;
  codeSyncer = import ./code-syncer { inherit pkgs; };
  crabbox = ./crabbox;
  diskCleanup = ./disk-cleanup;
  docker = ./docker;
  bwrapApparmor = ./bwrap-apparmor;
  firewall = ./firewall;
  dockerPostgres = ./docker-postgres;
  dotfilesUpdater = import ./dotfiles-updater { inherit inputs pkgs; };
  herdr = ./herdr;
  hermes = ./hermes;
  k3s = ./k3s;
  keydApplicationMapper = ./keyd-application-mapper;
  makeUpdater = import ./make-updater { inherit pkgs; };
  # mempalaceExporter = import ./mempalace-exporter { inherit pkgs; };
  moshiHook = ./moshi-hook;
  neversslKeepalive = import ./neverssl-keepalive { inherit pkgs; };
  nightShift = import ./night-shift { inherit pkgs; };
  obsidian = import ./obsidian { inherit config pkgs inputs; };
  ollama = ./ollama;
  qmd = ./qmd;
  openclaw = ./openclaw;
  opencodeHistoryArchive = ./opencode-history-archive;
  paperclip = ./paperclip;
  photoBoothExport = import ./photo-booth-export { inherit pkgs; };
  reasonix = ./reasonix;
  roborev = ./roborev;
  screenshotClipboard = import ./screenshot-clipboard { inherit pkgs; };
  sshAgent = ./ssh-agent;
  t3Connect = import ./t3-connect { inherit config inputs pkgs; };
  tmuxSessionLogger = import ./tmux-session-logger { inherit pkgs; };
  tokscale = ./tokscale;
  tracesAgentUploads = ./traces-agent-uploads;
in
[
  audioPriority
  brewUpgrader
  caam
  cass
  ciBoxWarm
  cliproxyapi
  cpaManagerPlus
  codeSyncer
  crabbox
  diskCleanup
  docker
  dockerPostgres
  bwrapApparmor
  firewall
  dotfilesUpdater
  herdr
  hermes
  k3s
  keydApplicationMapper
  makeUpdater
  # mempalaceExporter
  moshiHook
  neversslKeepalive
  nightShift
  obsidian
  ollama
  qmd
  openclaw
  opencodeHistoryArchive
  paperclip
  photoBoothExport
  reasonix
  roborev
  screenshotClipboard
  sshAgent
  t3Connect
  tmuxSessionLogger
  tokscale
  tracesAgentUploads
]
