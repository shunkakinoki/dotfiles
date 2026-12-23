# Disk cleanup

Home Manager installs a fifteen-minute user timer on Linux and a five-minute
launchd agent on macOS. A scheduler never starts a second instance of its
running cleanup service.

## Repository-owned storage

On a managed Linux host, install an executable adapter at
`~/.config/disk-cleanup/reclaim` (or under `XDG_CONFIG_HOME`). The adapter
changes into the machine's canonical checkout and executes its native
reclamation command. Keep real repository names and paths in this untracked,
machine-local adapter. Controller hosts must select their native
controller-safe mode.

The host cleaner replaces itself with that adapter before inspecting or
deleting any storage. The native owner retains its own pressure thresholds,
retention policy, install leases, worktree custody, and host lock. Existing
native scheduled or pressure-triggered passes enter the same owner and lock.
A failing adapter propagates its exit status; it never falls back to a second
cleanup implementation.

```mermaid
flowchart TD
    H[Host timer: every 15 minutes] --> A{Linux native adapter installed?}
    A -->|yes| N[Native reclaimer and host lock]
    E[Existing native schedule and pressure triggers] --> N
    N --> P[Native storage policy and lifecycle checks]
    A -->|no| S[Standalone cache and scratch cleaner]
    M[macOS launchd: every 5 minutes] --> S
```

## Standalone hosts

Without a Linux native adapter, the standalone cleaner reclaims caches idle
for one day and generated scratch idle for one hour. The user Turbo cache uses
the one-day window, while generic CI Turbo cache directories and stale
CI remote-base-debt probe directories use the one-hour scratch window.
Abandoned CI run state (`tmp.*` directories holding both `candidate.patch` and
`main.patch`, or renamed to `tmp.*.reaping.*`) goes after three idle hours;
other `mktemp` directories are kept. The CI launcher records its PID in
`owner.pid` inside the directory, and the state is kept while that process
exists or when the file is missing or malformed. Only renamed directories may
lack the file. State with a Git checkout below its root is kept too. The cleaner
checks process arguments and working directories against both the configured
and the symlink-resolved path, preserves dirty or unpushed worktrees and local
environment files, and leaves Herdr worktree retirement to its owner. A
standalone CI clone is kept while any of its branches, tags, or stashes holds a
commit on no remote branch; a linked worktree is judged by its own `HEAD`.
Apart from the launcher in `owner.pid`, a process that references a directory
only through its environment is not detected, including a child that outlives
its launcher.
macOS refreshes its `lsof` working-directory inventory before every candidate
and keeps a candidate when that inventory is unavailable.

Worktree roots are filtered first with one query per repository for commits on
no remote branch, then with cheap local checks. Trees that pass still go through
every check, and a failed or timed-out git query keeps the tree. Codex checkouts
are covered both directly under the root and one directory deeper.

The Bun install cache is measured at most once every six hours, and when it is
over 4 GiB `bun pm cache prune` removes entries older than seven days. The
attempt is recorded before it starts, as the modification time of
`~/.local/state/disk-cleanup/bun-cache-check` (or under `XDG_STATE_HOME`), so a
failed or interrupted attempt is also retried after six hours. A missing or
future-dated marker makes the check due at once; delete the marker to force it.
If the marker cannot be written, the cache is measured on every pass and the
pass exits 1.

Session databases, transcripts, and shell-history backups are never deleted
based on age. Docker cleanup uses Docker's own unused-state pruning; it never
removes volumes or runtime containerd/CRI objects.

One-off host recovery belongs outside this recurring service. Changing a
host's native policy belongs in its owning repository rather than in the
adapter or this standalone cleaner.
