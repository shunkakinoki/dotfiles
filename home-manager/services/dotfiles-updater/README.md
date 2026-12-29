# Deployment freshness

The three-hour updater requires a clean `main` checkout that can fast-forward to
`origin/main`. A feature branch, tracked edits, or unpublished/divergent commits
produce a nonzero exit and remain intact. The updater never resets the checkout
or resolves development work automatically. The one exception is
`generated/hooks/moshi`: moshi-hook output that hosts never edit by hand. When
it is the only changed path, the updater restores it to HEAD and continues.

The updater installs its selected revision with `make install`, then syncs
dotagents. Only successful completion of both steps, with the selected HEAD still
present, advances `~/.local/state/dotfiles-updater/installed-commit` (or the same
path under XDG_STATE_HOME). When something else moves the checkout during an
install, such as an editor's automatic pull, the updater starts over on the new
revision, repeating its branch, signature and disk checks. Once a run is an hour old it instead ends with
the marker unchanged, and the next run installs the new revision. Failed installs
and syncs are attempted on a later run.
The marker records installation completion; it does not certify live service health.

On executor hosts, automated updates defer below 42 GiB free on the root
filesystem. From 42 GiB to just under 64 GiB, the updater checks the activation
closure with offline `nix path-info --recursive`. A trusted builder can supply
the exact closure for the target commit with `nix copy`. If the closure is
missing, the updater first builds it with one Nix job on two cores. It stops
after 40 minutes or if free space falls below 42 GiB or cannot be read.
A stopped build defers installation and leaves the marker unchanged. A failed
build fails the run. At 64 GiB or more, the normal install can build locally.

When local builds are disabled for installation, a resident activation closure
alone does not guarantee that Home Manager can install its packages. For legacy
`nix-env` profiles, the updater first installs the generation's `home-path`
into a temporary profile seeded from the current one. This realizes the separate
`user-environment.drv` with `max-jobs = 0` before Home Manager changes the live
generation. If Nix cannot start a build, the updater defers before `make install`
and keeps the previous marker. Free enough space for a normal install or make
a compatible remote builder available before retrying. Other profile errors fail
the run. JSON profiles use `nix profile` and skip this legacy check.

When the updater reports a blocked checkout, preserve the branch, tracked edits,
and untracked files in their owning worktree or backup before restoring a clean
deployment checkout. Do not reset or clean somebody else's work. Run deployment
again after resolving the ownership issue, and verify the marker and services.

On macOS, a switch can reload the updater's own launch agent. The updater runs as
a child that outlives that reload and holds
`~/Library/Caches/dotfiles-updater.lock`, so it finishes the install and a second
run cannot overlap it.

On Linux, inspect the user service's `Result` and `ExecMainStatus`, not just the
timer's active state. On macOS, inspect only the launch agent's state and exit-code
fields; avoid dumping inherited environment values. CLIProxy image refresh remains
best-effort and logs its own failures separately from installation freshness.
