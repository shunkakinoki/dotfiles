{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  audioPriority = ./audio-priority;
  branchArchive = ./branch-archive;
  brewUpgrader = ./brew-upgrader;
  caam = import ./caam;
  cass = ./cass;
  ciBoxWarm = ./ci-box-warm;
  cliproxyapi = import ./cliproxyapi;
  cpaManagerPlus = ./cpa-manager-plus;
  codeSyncer = ./code-syncer;
  crabbox = ./crabbox;
  diskCleanup = ./disk-cleanup;
  docker = ./docker;
  bwrapApparmor = ./bwrap-apparmor;
  firewall = ./firewall;
  freellmapi = ./freellmapi;
  dockerPostgres = ./docker-postgres;
  dotfilesUpdater = ./dotfiles-updater;
  herdr = ./herdr;
  hermes = ./hermes;
  k3s = ./k3s;
  kamino7TestPostgres = ./kamino7-test-postgres;
  keydApplicationMapper = ./keyd-application-mapper;
  makeUpdater = ./make-updater;
  # mempalaceExporter = ./mempalace-exporter;
  moshiHook = ./moshi-hook;
  neversslKeepalive = ./neverssl-keepalive;
  nightShift = ./night-shift;
  obsidian = import ./obsidian { inherit config pkgs inputs; };
  ollama = ./ollama;
  qmd = ./qmd;
  openclaw = ./openclaw;
  opencodeHistoryArchive = ./opencode-history-archive;
  photoBoothExport = import ./photo-booth-export { inherit pkgs; };
  reasonix = ./reasonix;
  roborev = ./roborev;
  screenshotClipboard = ./screenshot-clipboard;
  sshAgent = ./ssh-agent;
  t3Connect = import ./t3-connect { inherit config inputs pkgs; };
  tmuxSessionLogger = ./tmux-session-logger;
  tokscale = ./tokscale;
  traceSecretScrub = ./trace-secret-scrub;
  tracesAgentUploads = ./traces-agent-uploads;
in
[
  audioPriority
  branchArchive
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
  freellmapi
  dotfilesUpdater
  herdr
  hermes
  k3s
  kamino7TestPostgres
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
  photoBoothExport
  reasonix
  roborev
  screenshotClipboard
  sshAgent
  t3Connect
  tmuxSessionLogger
  tokscale
  traceSecretScrub
  tracesAgentUploads
]
