# Branch archive

Home Manager installs an hourly user timer on Linux and an hourly launchd agent
on macOS. It keeps `git branch --list` and `git config --list` in each checkout
under `~/ghq/*/*/*` and `~/dotfiles` below T3's 1,000,000-byte Git output cap,
which otherwise fails T3 workspace preparation. A `.git` directory without a
`HEAD` is skipped; a repository Git cannot read fails the run after the others
are archived.

A local branch is archived when no worktree has it checked out, its tip commit
is older than `BRANCH_ARCHIVE_AGE_DAYS` (default 3), and it is not `main` or
`master`. The tip moves to `refs/archive/heads/<name>/<sha>`, so no commits are
lost. `branch.<name>` config sections whose branch no longer exists are
appended verbatim to `.git/archived-branch-config` and removed from
`.git/config` in a single rewrite under Git's `config.lock`.

A branch whose tip commit is missing from the checkout is kept and counted in
the log. The service never downloads objects from a partial clone's remote.

Restore a branch:

```bash
git update-ref refs/heads/<name> refs/archive/heads/<name>/<sha>
```

Then copy its section from `.git/archived-branch-config` back into
`.git/config` if it needs its upstream or merge-base settings.

## Development

```bash
shellspec spec/branch_archive_spec.sh
```
