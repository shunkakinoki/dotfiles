{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  name = "Shun Kakinoki";
  email = "39187513+shunkakinoki@users.noreply.github.com";
  # Agents running as root rewrite `git config --global user.*`, and on a
  # single-user Nix install that write goes through the Home Manager symlink
  # into the store file. The environment outranks every config file, so
  # commits keep this identity whatever an agent writes.
  identity = {
    GIT_AUTHOR_NAME = name;
    GIT_AUTHOR_EMAIL = email;
    GIT_COMMITTER_NAME = name;
    GIT_COMMITTER_EMAIL = email;
  };
in
{
  home.sessionVariables = identity;
  systemd.user.sessionVariables = lib.mkIf pkgs.stdenv.hostPlatform.isLinux identity;

  programs = {
    git = {
      enable = true;
      lfs = {
        enable = true;
      };
      includes = [
        # Include GitAlias - update with: scripts/update-gitalias.sh
        { path = "${./gitalias.txt}"; }
      ];
      settings = {
        user = {
          inherit name email;
        };
        core = {
          editor = "nvim -c \"stopinsert\"";
          compression = -1;
          autocrlf = "input";
          whitespace = "trailing-space,space-before-tab";
          precomposeunicode = true;
          ignorecase = false;
          notesRef = "refs/notes/ai";
          untrackedCache = true;
          # Disable global git fsmonitor--daemon on both Linux and macOS:
          # Linux exhausts inotify watches across worktrees, and macOS spawns
          # a persistent 8-thread daemon per ephemeral worktree that outlives
          # the checkout and fans out FSEvents across hundreds of daemons.
          # Enable per-repo locally on a single primary checkout if needed.
          fsmonitor = false;
        }
        // lib.optionalAttrs (inputs.host.isMatic or false) {
          # Git does not flush loose objects or refs by default, and matic loses
          # power without warning. A ref the disk never received comes back as an
          # empty file, and one empty ref makes every later fetch fail with
          # "bad object".
          fsync = "committed,reference";
        };
        feature = {
          manyFiles = true;
        };
        color = {
          diff = "auto";
          status = "auto";
          branch = "auto";
          ui = true;
        };
        advice = {
          addEmptyPathspec = false;
        };
        apply = {
          whitespace = "nowarn";
        };
        help = {
          autocorrect = 1;
        };
        grep = {
          extendRegexp = true;
          lineNumber = true;
        };
        push = {
          autoSetupRemote = true;
          default = "simple";
        };
        submodule = {
          fetchJobs = 4;
        };
        log = {
          showSignature = false;
        };
        format = {
          signOff = true;
        };
        rerere = {
          enabled = true;
        };
        pull = {
          ff = "only";
        };
        transfer = {
          fsckObjects = true;
        };
        fetch = {
          fsckObjects = true;
        };
        receive = {
          fsckObjects = true;
        };
        "protocol \"file\"" = {
          allow = "user";
        };
        init = {
          defaultBranch = "main";
        };
        delta = {
          navigate = true;
          dark = true;
        };
        merge = {
          conflictStyle = "zdiff3";
        };
        notes = {
          displayRef = "refs/notes/ai";
        };
        "remote \"origin\"" = {
          fetch = "+refs/notes/*:refs/notes/*";
        };
      }
      // lib.optionalAttrs (inputs.host.isKyber or false) {
        # T3 Code fills a new worktree with one checkout worker per core unless
        # this is set. Many cores on one slow disk then stall everything else
        # that uses the disk.
        checkout.workers = 2;
      };
      signing = {
        # Hosts without the imported key cannot sign, and gpg then fails every commit.
        signByDefault = lib.mkDefault (config.home.activation ? importGpgKey);
        key = "shunkakinoki@gmail.com";
        format = "openpgp";
      };
      ignores = lib.splitString "\n" (builtins.readFile ./.gitignore.global);
    };
    delta = {
      enable = true;
      enableGitIntegration = true;
    };
  };
}
