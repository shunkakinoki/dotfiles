{
  pkgs,
  inputs,
  isRunner ? false,
}:
let
  inherit (inputs.host) isDesktop isDev;
  includeOptionalPackages = builtins.getEnv "NIX_INCLUDE_OPTIONAL_PACKAGES" == "1";
  llamaCppVulkan = (pkgs.llama-cpp.override { vulkanSupport = true; }).overrideAttrs (
    old:
    let
      # Without a complete source tree, ggml's nested CMake build downloads Shaderc in the sandbox.
      archives = pkgs.lib.mapAttrs (_: source: pkgs.fetchurl source) (
        pkgs.lib.importJSON "${old.src}/ggml/src/ggml-vulkan/cmake/shaderc/sources.json"
      );
      shadercSources = pkgs.runCommand "ggml-vulkan-shaderc-sources" { } ''
        unpack() {
          mkdir -p "$2"
          tar -xzf "$1" --strip-components=1 -C "$2"
        }
        unpack ${archives.shaderc} "$out"
        unpack ${archives.glslang} "$out/third_party/glslang"
        unpack ${archives.spirv-tools} "$out/third_party/spirv-tools"
        unpack ${archives.spirv-headers} "$out/third_party/spirv-headers"
      '';
    in
    {
      nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.python3 ];
      cmakeFlags = old.cmakeFlags ++ [
        (pkgs.lib.cmakeFeature "GGML_VULKAN_SHADERC_SOURCE_DIR" "${shadercSources}")
      ];
    }
  );
  # Lean and Elixir LS both install a top-level LICENSE; strip Lean's copy so
  # Home Manager's shared package environment can link both tools.
  lean4WithoutTopLevelLicense = pkgs.symlinkJoin {
    name = "lean4-without-top-level-license";
    paths = [ pkgs.lean4 ];
    postBuild = "rm -f $out/LICENSE";
  };
in
with pkgs;
[
  inputs.agenix.packages.${stdenv.hostPlatform.system}.default
  pkgs.nur.repos.charmbracelet.crush
  _1password-cli
  act
  age
  aichat
  # angle-grinder # nixpkgs build fails: JEMALLOC_OVERRIDE points at a missing libjemalloc; re-enable once fixed upstream
  argocd
  ast-grep
  atk
  boat-cli
  awscli2
  bandwhich
  bat
  blacksmith-testbox-cli
  pkgs.llm-agents.bernstein
  broot
  buildkite-cli
  bun
  choose
  cmatrix
  cloudflared
  copybara
  croc
  curl
  curlie
  dasel
  delta
  devin
  difftastic
  dnsutils
  direnv
  doggo
  doppler
  duf
  dust
  entr
  eza
  fastfetch
  fd
  foundry-bin
  fswatch
  fx-harness
  fzf-make
  gh
  gh-dash
  git
  git-absorb
  git-annex
  gitleaks
  glance
  glow
  gnumake
  gomi
  go-task
  (google-cloud-sdk.withExtraComponents [
    google-cloud-sdk.components.gke-gcloud-auth-plugin
  ])
  gping
  grc
  gron
  pkgs.llm-agents.herdr
  pkgs.llm-agents.herdr-core
  pkgs.llm-agents.muse-code
  hexyl
  htop
  httpie
  hyperfine
  iperf3
  jnv
  jq
  jujutsu
  just
  k6
  lean4WithoutTopLevelLicense
  lefthook
  llm
  lnav
  lsof
  mariadb
  mise
  mkcert
  mosh
  mtr
  namespace-devbox
  navi
  ncdu
  nmap
  oha
  # opentelemetry-collector-contrib # nixpkgs build fails under Go 1.27 (cockroachdb/swiss); re-enable once fixed upstream
  pingu
  pnpm
  postgresql_18
  process-compose
  procs
  rclone
  restic
  ripgrep
  sccache
  sd
  shellcheck
  shellspec
  sops
  speedtest-cli
  sqlite
  tealdeer
  termshark
  tesseract
  tig
  tlaplus
  tmuxinator
  tokei
  tree
  tree-sitter
  trippy
  turso-cli
  unzip
  uv
  watchexec
  websocat
  wget
  yarn
  yazi
  yq
  zellij
  zoxide
]
# Optional packages: skip on CI runners (disk pressure / LTO OOM on macos-latest)
# and by default to keep builds independent of registry availability.
++ lib.optionals (!isRunner && includeOptionalPackages) [
  pkgs.llm-agents.antigravity-cli
  pkgs.llm-agents.prime-agent
  vector
]
++ lib.optionals (stdenv.hostPlatform.isDarwin || isDesktop) [
  clipse
  input-leap
]
++ lib.optionals stdenv.hostPlatform.isDarwin [
  darwin.trash
]
++ lib.optionals (stdenv.hostPlatform.system == "x86_64-linux") [
  # libbpf-sys fails to compile for aarch64-linux and Hydra has no cached build.
  (below.overrideAttrs (old: {
    # Clang 22+ rejects implicit conversions between the kernel's CO-RE layouts.
    patches =
      (old.patches or [ ])
      ++ lib.optional (old.version == "0.11.0") (fetchpatch {
        url = "https://github.com/facebookincubator/below/commit/1fa6d036eb8fb9acd3a79c2eb393f1e2f5bd9448.patch";
        hash = "sha256-CdlF+oE9gH3plg6K+UHwUj289Cf7EQt/OPe2iyAA08o=";
      });
  }))
]
++ lib.optionals stdenv.hostPlatform.isLinux [
  atop
  binutils
  bubblewrap
  cmake
  crabbox
  moshi-hook
  collectd
  ffmpeg
  gcc
  glib
  gtk3
  keychain
  libiconv
  libsecret
  lld
  nspr
  nss
  openssl
  openssl.dev
  pkg-config
  psmisc
  qemu
  socat
  stdenv.cc.cc.lib
  tailscale
  trashy
  zlib
]
++ lib.optionals (stdenv.hostPlatform.isLinux && !isRunner) [
  (if isDesktop then llamaCppVulkan else llama-cpp)
]
++ lib.optionals (stdenv.hostPlatform.system != "aarch64-linux") [
  qwen-code
]
++ lib.optionals stdenv.hostPlatform.isLinux [ alsa-lib ]
++ lib.optionals (stdenv.hostPlatform.isLinux && isDesktop) [
  _1password-gui
  baobab
  blueman
  brightnessctl
  celluloid
  cheese
  chromium
  pkgs.llm-agents.claude-desktop
  clickup
  cliphist
  code-cursor
  discord
  eog
  evince
  eww
  file-roller
  fwupd
  gedit
  ghostscript
  ghostty
  github-desktop
  gnome-calculator
  gnome-calendar
  gnome-clocks
  gnome-connections
  gnome-control-center
  gnome-disk-utility
  gnome-font-viewer
  gnome-power-manager
  gnome-system-monitor
  gnome-text-editor
  gnome-tweaks
  gnome-weather
  google-chrome
  grim
  gthumb
  hyprpicker
  hyprshell
  hyprshot
  hyprsunset
  imagemagick
  libnotify
  linux-wallpaperengine
  loupe
  mermaid-cli
  mpv
  nautilus
  networkmanagerapplet
  nwg-drawer
  obsidian
  pavucontrol
  playerctl
  polari
  powertop
  seahorse
  shotwell
  signal-desktop
  slack
  slurp
  swappy
  pkgs.llm-agents.t3code-desktop
  tectonic
  telegram-desktop
  totem
  v4l-utils
  vlc
  pkgs.nightlyPkgs.vscode
  wf-recorder
  wl-clip-persist
  wl-clipboard
  wtype
  xclip
  xdg-desktop-portal-gtk
  xdg-utils
  yubikey-manager
  yubioath-flutter
  yt-dlp
]
++ lib.optionals isDev [
  gopls
  lua-language-server
  nil
  typescript-language-server
  pyright
]
