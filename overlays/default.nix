{ inputs }:
[
  inputs.nur.overlays.default
  # Nightly neovim is a source build on Linux cache misses; headless hosts use cached stable.
  (
    final: prev:
    prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin (
      inputs.neovim-nightly-overlay.overlays.default final prev
    )
  )
  inputs.foundry.overlay
  (_: prev: {
    # Current Foundry nightlies link forge and cast against libudev, which the
    # upstream binary derivation does not yet include in its Linux runtime.
    foundry-bin = prev.foundry-bin.overrideAttrs (old: {
      # Upstream still evaluates deprecated stdenv.isLinux in this list.
      nativeBuildInputs =
        with prev;
        [
          pkg-config
          openssl
          xz
          makeWrapper
          installShellFiles
        ]
        ++ lib.optionals stdenv.hostPlatform.isLinux [ autoPatchelfHook ];
      buildInputs =
        (old.buildInputs or [ ]) ++ prev.lib.optionals prev.stdenv.hostPlatform.isLinux [ prev.udev ];
    });
  })
  (
    _: prev:
    prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
      # Ensure neovim-unwrapped exposes a lua attribute for wrapper consumers (e.g., home-manager)
      # Also disable checks on both neovim and neovim-unwrapped: neovim-nightly-overlay
      # sets them to distinct derivations, and programs.neovim / devenv use pkgs.neovim.
      # The nightly functionaltest suite (e.g. treesitter) is flaky on cache miss.
      neovim-unwrapped =
        (prev.neovim-unwrapped.overrideAttrs (oldAttrs: {
          passthru = (oldAttrs.passthru or { }) // {
            lua = prev.lua5_4;
          };
          doCheck = false;
          doInstallCheck = false;
        }))
        // {
          lua = prev.lua5_4;
        };
      neovim = prev.neovim.overrideAttrs (_: {
        doCheck = false;
        doInstallCheck = false;
      });
    }
  )
  (_: prev: {
    # gh-stack 0.3.0's cmd tests spawn git per rebase case and exceed Go's 600s
    # test timeout on loaded hosts, failing every NixOS build that includes it.
    gh-stack = prev.gh-stack.overrideAttrs (_: {
      doCheck = false;
    });
  })
  (_: prev: {
    # Not packaged in nixpkgs.
    gh-pr-artifact = prev.buildGoModule (finalAttrs: {
      pname = "gh-pr-artifact";
      version = "0.5.1";
      src = prev.fetchFromGitHub {
        owner = "github";
        repo = "gh-pr-artifact";
        tag = "v${finalAttrs.version}";
        hash = "sha256-dhGbMOHe7HMd13Tw+r9sNnRVd/uQ0Awl8AHurOLXfho=";
      };
      vendorHash = "sha256-LBa/sMpbPbgMGct6BkKrjWm6QEHM/9PDikChx+ZNSKs=";
      ldflags = [
        "-s"
        "-w"
        "-X main.version=${finalAttrs.version}"
      ];
      meta = {
        description = "GitHub CLI extension for pull request artifacts";
        homepage = "https://github.com/github/gh-pr-artifact";
        license = prev.lib.licenses.mit;
        mainProgram = "gh-pr-artifact";
      };
    });
  })
  (_: prev: {
    # Provide non-deprecated alias so upstream modules using pkgs.system don't emit warnings.
    inherit (prev.stdenv.hostPlatform) system;
  })
  (_: prev: {
    # The orchestration repo pins `bun@1.5.0` and its bootstrap
    # (`scripts/orchestration-bootstrap.ts`) refuses to run without
    # `process.execve`, which the locked nixpkgs-unstable bun (1.3.13) lacks.
    # Every fleet lane shells out to `$HOME/.bun/bin/bun`, so a stale bun fails
    # lane dispatch fleet-wide. Pin the release the repo
    # declares; the derivation only installs the released binary.
    bun = prev.bun.overrideAttrs (
      finalAttrs: old: {
        version = "1.5.0";
        __intentionallyOverridingVersion = true;
        passthru = old.passthru // {
          sources = {
            "aarch64-darwin" = prev.fetchurl {
              url = "https://github.com/oven-sh/bun/releases/download/bun-v${finalAttrs.version}/bun-darwin-aarch64.zip";
              hash = "sha256-8ZTCyXwYzzseVbW+hrzG8x2PthThltomaYbfRAJ+bmc=";
            };
            "aarch64-linux" = prev.fetchurl {
              url = "https://github.com/oven-sh/bun/releases/download/bun-v${finalAttrs.version}/bun-linux-aarch64.zip";
              hash = "sha256-JPAjC8twdHz0iSAZeiK6TgV9Z2NjgaOnZLanf3Bi8Vk=";
            };
            "x86_64-linux" = prev.fetchurl {
              url = "https://github.com/oven-sh/bun/releases/download/bun-v${finalAttrs.version}/bun-linux-x64-baseline.zip";
              hash = "sha256-leV+7L4V1FcLA1O60Onu4zZWyKTlM67oZ3ga2+LacB0=";
            };
          };
        };
        # Nix's glibc loader never searches the host's /usr/lib, so a native
        # Node addon bun dlopens (prebuilt image libraries, for example) cannot
        # find libstdc++ on a non-NixOS host unless the caller exports it, as
        # a non-interactive SSH command does not. Append only the gcc runtime:
        # the full Nix library set would shadow the host glibc for system
        # binaries bun spawns, such as browsers.
        nativeBuildInputs =
          (old.nativeBuildInputs or [ ])
          ++ prev.lib.optionals prev.stdenv.hostPlatform.isLinux [ prev.makeBinaryWrapper ];
        postFixup =
          (old.postFixup or "")
          + prev.lib.optionalString prev.stdenv.hostPlatform.isLinux ''
            wrapProgram $out/bin/bun \
              --suffix LD_LIBRARY_PATH : ${prev.lib.makeLibraryPath [ prev.stdenv.cc.cc.lib ]}
          '';
      }
    );
  })
  (_: prev: {
    # Use the first tagged release that includes --attach on issue and PR commands.
    gh = prev.gh.overrideAttrs (_: {
      pname = "gh";
      version = "2.108.0";
      src = prev.fetchFromGitHub {
        owner = "cli";
        repo = "cli";
        rev = "2f28d66fec4786d7e0fe6e549407932b73435b81";
        hash = "sha256-x5254fQvxAzIS5FBSUizHdm2NUs5A93Whe26XjLUz/U=";
      };
      vendorHash = "sha256-m6SuTNfXLSZvvvwogZZAqsdtcUM79NgnZLjYRVT7fTY=";
      buildPhase = ''
        runHook preBuild
        make GO_LDFLAGS="-s -w -X github.com/cli/cli/v2/internal/build.Date=nixpkgs" GH_VERSION=2.108.0 bin/gh manpages
        runHook postBuild
      '';
    });
  })
  (_: prev: {
    # Fix shellspec wrapper script that breaks when called via symlinks
    shellspec = prev.shellspec.overrideAttrs (oldAttrs: {
      postInstall = (oldAttrs.postInstall or "") + ''
        # Replace the wrapper with one that uses an absolute path
        cat > $out/bin/shellspec << EOF
        #!${prev.bash}/bin/sh
        exec "$out/lib/shellspec/shellspec" "\$@"
        EOF
        chmod +x $out/bin/shellspec
      '';
    });
  })
  inputs.llm-agents.overlays.shared-nixpkgs
  (
    _: prev:
    {
      llm-agents =
        (prev.llm-agents or { })
        // {
          # Keep every managed client and server on the same released protocol.
          herdr = inputs.herdr.packages.${prev.stdenv.hostPlatform.system}.default;
        }
        // prev.lib.optionalAttrs (prev.llm-agents ? bernstein) {
          # bernstein 2.8.2 requires reportlab<5,>=4.0 but nixpkgs now provides
          # reportlab 5.0.0, failing pythonRuntimeDepsCheckHook.
          # https://github.com/numtide/llm-agents.nix
          bernstein = prev.llm-agents.bernstein.overrideAttrs (_: {
            dontCheckRuntimeDeps = true;
          });
        }
        // (
          # t3code 0.1.18 pins one pnpm deps hash, but fetchPnpmDeps resolves
          # platform-specific optional packages, so it only reproduces on the
          # system upstream generated it from. Every x86_64-linux build fails on
          # the fixed-output mismatch; other systems keep the upstream hash.
          # https://github.com/numtide/llm-agents.nix
          let
            pnpmDepsHashes = {
              x86_64-linux = "sha256-ul3f2RUJv1IAAahNXsbMv+61jFeVPOMlS8peDknwl4c=";
            };
            hash = pnpmDepsHashes.${prev.stdenv.hostPlatform.system} or null;
            t3code = prev.llm-agents.t3code.overrideAttrs (
              old:
              prev.lib.optionalAttrs (old ? pnpmDeps) {
                pnpmDeps = old.pnpmDeps.overrideAttrs (_: {
                  outputHash = hash;
                });
              }
            );
          in
          prev.lib.optionalAttrs (hash != null && prev.llm-agents ? t3code) (
            {
              inherit t3code;
            }
            # t3code-desktop is a symlinkJoin over t3code's `desktop` output, so
            # it needs repointing at the repinned build rather than its own fix.
            // prev.lib.optionalAttrs (prev.llm-agents ? t3code-desktop) {
              t3code-desktop = prev.llm-agents.t3code-desktop.overrideAttrs (_: {
                paths = [ t3code.desktop ];
              });
            }
          )
        );
    }
    // prev.lib.optionalAttrs (prev ? vector && prev.stdenv.hostPlatform.isDarwin) {
      # Vector 0.58.0's timing-sensitive check suite is unstable under the
      # Darwin Nix sandbox (exec shutdown, file rotation, and adaptive
      # concurrency tests failed across otherwise-green 2,400+ test runs).
      vector = prev.vector.overrideAttrs (_: {
        doCheck = false;
      });
    }
  )
  inputs.noctalia-shell.overlays.default
  (_: prev: {
    boat-cli = prev.stdenvNoCC.mkDerivation rec {
      pname = "boat-cli";
      version = "1.0.213";
      src = prev.fetchurl {
        url = "https://github.com/ariana-dot-dev/agent-server/releases/download/boat-cli-v${version}/boat-${
          if prev.stdenv.hostPlatform.isDarwin then "darwin" else "linux"
        }-${if prev.stdenv.hostPlatform.isAarch64 then "arm64" else "x64"}";
        sha256 =
          {
            "aarch64-darwin" = "14xpwag9sh4w8rbjsnqjf0w05ynmfzv0bd8awh36qgfllr7fqvgh";
            "aarch64-linux" = "1kfgr3cms0ivs4gqp1w8giia8m3gv1fiiayf4ixz24yfcfsgh6lj";
            "x86_64-linux" = "05h2k7z2kc3wxhj13d6jbya17pla8y86l2y1rjv6901snqqzfgjw";
          }
          .${prev.stdenv.hostPlatform.system};
      };
      dontUnpack = true;
      installPhase = ''
        install -Dm755 "$src" "$out/bin/boat"
      '';
      meta.mainProgram = "boat";
    };

    blacksmith-testbox-cli = prev.stdenvNoCC.mkDerivation rec {
      pname = "blacksmith-testbox-cli";
      version = "0.7.250";
      src = prev.fetchurl {
        url = "https://clireleases.blacksmith.sh/cli/v${version}/${
          if prev.stdenv.hostPlatform.isDarwin then "darwin" else "linux"
        }/${if prev.stdenv.hostPlatform.isAarch64 then "arm64" else "amd64"}/blacksmith";
        sha256 =
          if prev.stdenv.hostPlatform.isLinux && prev.stdenv.hostPlatform.isx86_64 then
            "387f621ce9eb4fa0bd590709309f86115f8f5abcf745119ddf3d1fe6d6ed0b83"
          else if prev.stdenv.hostPlatform.isLinux && prev.stdenv.hostPlatform.isAarch64 then
            "06d3801c793ed2e16066c47d32bc83cc4525b890cf4a33339def181602ed8b75"
          else if prev.stdenv.hostPlatform.isDarwin && prev.stdenv.hostPlatform.isAarch64 then
            "d2ba183d84f52ce2babc8243de96456a40de46d8f477f6382a40e900a66827e3"
          else
            "395a3d7c11f2b3db496e712720c9fb4a99d745bf666bd112847cc93877cd6da2";
      };
      dontUnpack = true;
      installPhase = ''
        install -Dm755 $src $out/bin/blacksmith
      '';
      meta.mainProgram = "blacksmith";
    };

    crabbox = prev.stdenvNoCC.mkDerivation rec {
      pname = "crabbox";
      # crabbox hold: 0.72+ static-host sync fails with rsync exit 127 (staged --rsync-path receiver); unpin once fixed upstream
      version = "0.70.0";
      src = prev.fetchurl {
        url = "https://github.com/openclaw/crabbox/releases/download/v${version}/crabbox_${version}_${
          if prev.stdenv.hostPlatform.isDarwin then "darwin" else "linux"
        }_${if prev.stdenv.hostPlatform.isAarch64 then "arm64" else "amd64"}.tar.gz";
        sha256 =
          if prev.stdenv.hostPlatform.isLinux && prev.stdenv.hostPlatform.isx86_64 then
            "3fe2cbaf9b6b6573b8416b285fb2eb8755a466b7f1c42a387266fc79304c7892"
          else if prev.stdenv.hostPlatform.isLinux && prev.stdenv.hostPlatform.isAarch64 then
            "75820218b2d7c12c88a3bfa5dd610973577953e529386f7ee84d19ad9d749b85"
          else if prev.stdenv.hostPlatform.isDarwin && prev.stdenv.hostPlatform.isAarch64 then
            "4f70e5ae4fe16f7f3562b5b4cdf137dadbdfb763ed6ff94404e67e91b9d8ada0"
          else
            "9184ce858f507662c1e97fb164d45ce7d973d50962cc84b1c3c9e1ebe7f71654";
      };
      sourceRoot = ".";
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        install -Dm755 crabbox $out/bin/crabbox
        ${prev.lib.optionalString (prev.stdenv.hostPlatform.isDarwin && prev.stdenv.hostPlatform.isAarch64)
          ''
            install -Dm755 crabbox-apple-vm-helper $out/bin/crabbox-apple-vm-helper
          ''
        }
      '';
      meta.mainProgram = "crabbox";
    };

    dashboard-linter = prev.stdenvNoCC.mkDerivation rec {
      pname = "dashboard-linter";
      version = "0.5.2";
      src = prev.fetchurl {
        url = "https://github.com/grafana/dashboard-linter/releases/download/v${version}/dashboard-linter_${version}_${
          if prev.stdenv.hostPlatform.isDarwin then "darwin" else "linux"
        }_${if prev.stdenv.hostPlatform.isAarch64 then "arm64" else "amd64"}.tar.gz";
        sha256 =
          {
            "aarch64-darwin" = "5650f91773b0fa96a0f9ad7cd778853f0848b63cfd80f30e467dcc22cc468af7";
            "x86_64-darwin" = "8b9f8e243ceadbab57f324044f160a2465dca661a20c69d4ffbd4c39783271d9";
            "aarch64-linux" = "7dae2f1882dc1dcedd9d65a54115b4d9a579579d8f7a4667b169fcb8508487b3";
            "x86_64-linux" = "108004b1020eac3f578752d3245def9180ea08667fe25d54a09a422039b13aab";
          }
          .${prev.stdenv.hostPlatform.system};
      };
      sourceRoot = ".";
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        install -Dm755 dashboard-linter $out/bin/dashboard-linter
      '';
      meta = {
        description = "Linter for Grafana dashboards";
        homepage = "https://github.com/grafana/dashboard-linter";
        license = prev.lib.licenses.asl20;
        mainProgram = "dashboard-linter";
      };
    };

    devin = prev.stdenvNoCC.mkDerivation rec {
      pname = "devin";
      version = "3000.18.13";
      src = prev.fetchurl {
        url = "https://static.devin.ai/cli/${version}/devin-${version}-${
          if prev.stdenv.hostPlatform.isAarch64 then "aarch64" else "x86_64"
        }-${if prev.stdenv.hostPlatform.isDarwin then "apple-darwin" else "unknown-linux"}.tar.gz";
        sha256 =
          {
            "aarch64-darwin" = "c917e3f7e070fa4166ef56caef1797e8298e40003c747079a639c97dbb26440a";
            "x86_64-darwin" = "3641e2a8815b182fecbfb0ad172456d35bcaf33e87122e754c7aef116d32d30b";
            "aarch64-linux" = "b21fd1d1fb0f00bdc05adb81cd9e0ef535e96ae35ca8a3f7ade008b7391b400f";
            "x86_64-linux" = "1edcb419fd3b1327624c2458d7d08db653a7619a6b57831076a7fe6c89f3589d";
          }
          .${prev.stdenv.hostPlatform.system};
      };
      sourceRoot = ".";
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        install -Dm755 bin/devin $out/bin/devin
        mkdir -p $out/share
        cp -r share/devin $out/share/devin
      '';
      meta.mainProgram = "devin";
    };

    # vercel-labs/fx agent harness; nixpkgs `fx` is an unrelated JSON viewer.
    fx-harness = prev.stdenvNoCC.mkDerivation rec {
      pname = "fx";
      version = "0.0.21";
      src = prev.fetchurl {
        url = "https://github.com/vercel-labs/fx/releases/download/v${version}/fx-${
          if prev.stdenv.hostPlatform.isDarwin then "macos" else "linux"
        }-${if prev.stdenv.hostPlatform.isAarch64 then "aarch64" else "x86_64"}.tar.gz";
        sha256 =
          {
            "aarch64-darwin" = "a1f799cb78d43198de20aa1eca492fdbcc9a291dbfa24b2a183a2f80fa81d3eb";
            "x86_64-darwin" = "5b839e25648152e8d434f834e93652a48e1c6ab0dd8be6ee838b6212f7097997";
            "aarch64-linux" = "4577b9ee7bdd052a4ff77301b7205ddf39fad1ad7060a1535e9a9b18ef015bfa";
            "x86_64-linux" = "60aed37d851e524c262187e4b7a3403ed6a85581f0dbf735a1f71b01467a22b1";
          }
          .${prev.stdenv.hostPlatform.system};
      };
      sourceRoot = ".";
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        install -Dm755 fx $out/bin/fx
      '';
      meta.mainProgram = "fx";
    };

    moshi-hook = prev.stdenv.mkDerivation rec {
      pname = "moshi-hook";
      version = "0.4.94";
      src = prev.fetchurl {
        url = "https://cdn.getmoshi.app/hook/v${version}/moshi-hook_${
          if prev.stdenv.hostPlatform.isDarwin then "Darwin" else "Linux"
        }_${if prev.stdenv.hostPlatform.isAarch64 then "arm64" else "x86_64"}.tar.gz";
        sha256 =
          if prev.stdenv.hostPlatform.isLinux && prev.stdenv.hostPlatform.isx86_64 then
            "283ddce90f9e9fcf0bd92e0d6551aeeaf71d059eadaee3e89c9ea7aa318edbc7"
          else if prev.stdenv.hostPlatform.isLinux && prev.stdenv.hostPlatform.isAarch64 then
            "fdcfc2f89a4731a071b4af803d9eb9ab05e92849577b24b047c2547d2e63a1db"
          else if prev.stdenv.hostPlatform.isDarwin && prev.stdenv.hostPlatform.isAarch64 then
            "8e2fad1121c1df98c8cf51090375d7ddacceca6a8a7c1a5571a73fd1158692d1"
          else
            "2e918bd539cbd617493ee2a52b9c9e033196ab35e7a0744a72bc170f8d1d1c62";
      };
      sourceRoot = ".";
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        install -Dm755 moshi-hook $out/bin/moshi-hook
        ln -s moshi-hook $out/bin/moshi
      '';
    };

    # Namespace's devbox CLI, not the unrelated Jetify devbox in nixpkgs.
    namespace-devbox = prev.stdenvNoCC.mkDerivation rec {
      pname = "namespace-devbox";
      version = "0.0.216";
      src = prev.fetchurl {
        url = "https://get.namespace.so/packages/devbox/v${version}/devbox_${version}_${
          if prev.stdenv.hostPlatform.isDarwin then "darwin" else "linux"
        }_${if prev.stdenv.hostPlatform.isAarch64 then "arm64" else "amd64"}.tar.gz";
        sha256 =
          if prev.stdenv.hostPlatform.isLinux && prev.stdenv.hostPlatform.isx86_64 then
            "c34d23f406dd6f8d5deb90b765196186d49f5ef00606b5a07f7d5bfe8f322704"
          else if prev.stdenv.hostPlatform.isLinux && prev.stdenv.hostPlatform.isAarch64 then
            "4735dcfc27c98da8db7c57a28e2b52eab7355c4d9fbf8f308a55fc0db893536f"
          else if prev.stdenv.hostPlatform.isDarwin && prev.stdenv.hostPlatform.isAarch64 then
            "e2160c65e071994f892fa6b7790da8ad57112559911a06c69c5503a2f3c2619b"
          else
            "698498d68adcad03ae26a45a94b8c5d0e76a84289e1f6efed638e8ad7bc468d4";
      };
      sourceRoot = ".";
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        install -Dm755 devbox $out/bin/devbox
      '';
      meta.mainProgram = "devbox";
    };
  })
  (final: prev: {
    nightlyPkgs = import inputs.nixpkgs-nightly {
      inherit (prev) system config;
      overlays = [ ];
    };
    # deno 2.6.10 on nixpkgs-unstable has broken check phase (integration_tests vs integration_test)
    # atuin 18.26.0 (sync.mode = "upload", atuinsh/atuin#4850) has landed on nixpkgs master
    # while nixpkgs-unstable is still on 18.24.8. Both are in the binary cache.
    inherit (final.nightlyPkgs) atuin deno;
  })
]
