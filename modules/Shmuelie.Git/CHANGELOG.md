# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

## [0.13.1] - 2026-12-27

### Added
- Wired canonical `HelpUri` and `Get-Help -Online` to published DocFX cmdlet reference pages across all exported commands. (#526)

## [0.13.0] - 2026-12-16

### Added
- Extend the bundled `WorktreePredictor` PSReadLine command predictor to provide
  AST-aware, case-insensitive substring suggestions for:
  - `Set-Repository` (`-Name` and `-Org`), `Update-AllWorktrees`
    (`-Organization`, `-Name`, `-Exclude`, including comma-separated lists), and
    `Repair-RepositoryLayout` (`-Organization`, `-Name`), discovering
    `<root>/<org>/<repo>` directories without invoking Git, qualifying ambiguous
    `Set-Repository` names as `org/name`, and invalidating caches on
    `New-Repository`, `Repair-RepositoryLayout`, and `Update-WorktreePrediction -Force`.
  - `Move-Worktree`, `Lock-Worktree`, `Unlock-Worktree`, and `Get-WorktreePath`
    (worktree branch names), plus `Set-Branch` and `Remove-Branch` (checkoutable
    local branch names, failing closed for `-CreateNew`, `-Track`, `-Remote`,
    and explicit `-Path`).

## [0.12.2] - 2026-12-11

### Changed
- Reduce redundant `git` subprocess spawns in core `Shmuelie.Git` read and
  branch/stash commands:
  - `Get-GitStatusSummary` combines `rev-parse` probes into a single invocation,
    reads `[remote "origin"]` URLs and empty-stash checks directly from
    `$gitCommonDir` (falling back to `git` for `insteadOf`/`includeIf`/non-empty
    stashes/reftables), and reuses `$gitDir` for in-progress rebase branch reads.
  - `Get-Branch` computes ahead/behind/gone tracking counts in `O(1)` via
    `git for-each-ref %(upstream:track,nobracket)` instead of spawning
    `git rev-list --left-right --count` per tracked branch, while preserving
    case-sensitive upstream matching and `GIT_NO_LAZY_FETCH=1`.
  - `Resolve-GitRepositoryPath -AllowBare` combines worktree and bare checks
    into one `rev-parse` invocation, `Get-Worktrees` runs
    `git worktree list --porcelain` directly before falling back to validation
    on failure, and multi-step `Invoke-Git` callers (`Save-GitStash`,
    `Set-Branch`, `Remove-Branch`, `Get-GitTag`) reuse their validated
    repository path.
  - `Update-Worktrees` inspects `.git` operation sentinels directly instead of
    calling `Get-GitStatusSummary` + duplicate `git status --porcelain` per
    behind worktree, and reuses validated paths in `Restore-WorktreeUpdateStash`.
  - `Update-AllWorktrees` enumerates repository directories via
    `[IO.Directory]::EnumerateDirectories` and pre-discovers signed-in `gh`
    accounts once in the parent instead of per parallel worker.
  - `Set-Repository` enumerates directories via
    `[IO.Directory]::EnumerateDirectories` and validates all candidate worktrees
    against a single `git worktree list --porcelain -z` call instead of `N`
    per-worktree calls.
  - `Find-StaleBranch` defers `Get-Worktrees` until after remote ref filtering
    and reuses `git remote get-url` for `-IncludePrStatus`.
  - Native `git` tab completion fetches branches, remote branches, and tags in a
    single `git for-each-ref` call instead of 2–4 separate `git` invocations.

## [0.12.1] - 2026-12-10

### Fixed
- Replace `Shmuelie.Git`'s `PowerShell.OnIdle` engine event subscription with
  `LocationChangedAction` delegation, lazy TTL cache refresh in
  `WorktreeCommandPredictor.GetSuggestion`, and cache invalidation on worktree
  and branch mutations (plus `Update-WorktreePrediction -Force`), avoiding the
  PowerShell `RunspaceBase.Pulse()` ThreadPool race crash. (#406)

## [0.12.0] - 2026-10-26

### Added
- `Set-Repository -Branch` and `-Worktree` offer repository-aware local tab
  completion, including nested and detached worktree roots, safely quoted
  literal values, and no unrelated filesystem fallback. (#375, #376)

### Changed
- `Set-Repository` without an explicit selector prefers the locally known
  default-branch worktree, then Git's primary worktree, instead of rejecting
  every multi-worktree repository. Explicit selection and fail-closed handling
  of ambiguous targets are preserved; no `main` branch name is assumed. (#374)

## [0.11.0] - 2026-10-22

### Added
- `Set-Repository` navigates to existing local repositories by name and optional
  organization, using `-Root` or `$env:SOURCE_REPOS`. Exact branch/worktree
  selection resolves ambiguity without assuming a default branch; local literal
  completion, validation, `-WhatIf` and `-Confirm` never change repository contents. (#368)

## [0.10.4] - 2026-10-09

### Fixed
- `Get-GitStatusSummary` and `Get-Worktrees` report the original worktree branch
  during a paused rebase instead of `HEAD` or `(detached)`. The worktree's
  `Detached` flag continues to reflect Git's actual HEAD state; unrelated
  detached worktrees and in-progress merges retain their branch identity. (#349)

## [0.10.3] - 2026-09-22

### Fixed
- Worktree predictor suggestions preserve branch names as one literal PowerShell
  argument, including apostrophes, dollar signs and other shell-sensitive or
  numeric-looking names. Existing-worktree and checkoutable-branch suggestions
  retain typed commands, flags, casing, substring matching and ordinary bare
  branch names. (#266)
- Native Git tab completion inserts shell-sensitive filenames and refs as one
  literal PowerShell argument, preserving spaces, apostrophes, dollar signs and
  backticks without evaluation. Display names, simple completions, options and
  existing Git status parsing are unchanged. (#264)

## [0.10.2] - 2026-09-18

### Fixed
- `Repair-RepositoryLayout` skips occupied standalone-clone destinations without
  changing either path. Exact-path renames no longer nest a clone inside an
  existing directory while reporting the wrong resulting root. (#265)
- `Get-GitStatusSummary` includes tracked type changes in the existing index and
  working-tree modification counts, so `HasChanges` and status displays no longer
  report a clean tree when only file types have changed. (#267)
- Predictor cleanup now identifies the module's idle subscriber by its action-job
  association instead of confusing job and subscription IDs. Removal and force
  re-import release only module-owned subscriptions, jobs and predictor binaries,
  preserving unrelated handlers and caller-owned predictor registrations. (#262)
- `Update-Worktrees` restores only the stash object created for that update,
  retaining unrelated existing stashes. A successful no-op stash push (such as
  submodule-only dirt) now skips the worktree with `StashFailed` rather than
  applying or dropping an unrelated stash. Restoration conflicts and unexpected
  stack changes retain stash entries for manual resolution. (#263)

## [0.10.1] - 2026-09-16

### Fixed
- Git worktree completion respects `Add-Worktree -Path` and its repository
  aliases instead of suggesting branches from the caller's repository.
  Unresolved explicit paths do not fall back to the caller or execute expressions.
  `Set-Worktree`, `Move-Worktree` and `Remove-Worktree` resolve existing exact target
  paths in the target's own repository, including pipeline input; branch selection
  is validated after binding. Removal and branch cleanup stay in that repository.
  Deleted/prunable targets still require caller repository context. (#252)
- `Update-AllWorktrees -ChangedOnly` defaults to wrapping multiline details,
  preserving full identities, paths and diagnostics at narrow terminal widths.
  The original `AllWorktreesChangedResult` table remains explicitly selectable;
  output objects and update behavior are unchanged. (#203)

## [0.10.0] - 2026-09-11

### Changed
- **Breaking:** `Remove-Worktree` deletes its backing local branch by default after successful
  worktree removal, retaining the existing `git branch -D` behavior for unmerged
  branches. Use `-KeepBranch` to preserve it. `-RemoveBranch` remains compatible,
  including an explicit false value that keeps the branch; enabling both switches
  is rejected. High-impact confirmation gates worktree removal and branch deletion
  separately, and `-WhatIf` previews both without mutation. Detached worktrees and
  failed removals never delete a branch; `-Force` retains its existing Git semantics.
- **Breaking:** `New-Worktree` and `Add-Worktree` now enter the successfully
  created worktree by default, including with an explicit source `-Path`.
  Add `-NoSetLocation` to scripts that need to preserve the caller's directory.
  `-SetLocation` remains temporarily supported, and explicit
  `-SetLocation:$false` still opts out. The two switches cannot be combined,
  even when explicitly false. Failed creation, `-WhatIf` and declined
  confirmation do not change location. (#167)

## [0.9.0] - 2026-09-10

### Added
- Added `Restore-GitStash` for native `git stash pop`, defaulting to the newest
  entry with optional exact `stash@{n}` selection, repository path pipeline input,
  and `-WhatIf`/`-Confirm`. Native failures are surfaced without fallback or
  conflict resolution, leaving the stash available after apply failures. Piped
  stash objects require an explicit selector rather than silently ignoring their
  object identity and popping the newest entry.
- Added `Restore-Items` for explicit literal file/directory selections. Defaults
  to restoring only unstaged working-tree changes from the index; `-IncludeIndex`
  restores both index and working tree from HEAD. `-Source` overrides the source,
  with high-impact `-WhatIf`/`-Confirm` protection and refusal of selected conflicts.
- Added `Save-GitStash` for `git stash push` with `-KeepIndex`,
  `-IncludeUntracked`, `-All`, literal `-Message` arguments and pipeline repository
  paths. Honors `-WhatIf`/`-Confirm` and returns the stable stash commit ID only
  when a successful push changes `refs/stash`; no legacy command or alias is exported.
- `Set-Config` sets a literal local, global or system git configuration value
  through the shared native runner, preserving empty strings, quotes and leading
  dashes. Supports repository path input, `-WhatIf` and `-Confirm`, reports git
  errors, and permits global/system configuration outside a repository.
- Added `Remove-Branch` for explicitly named local or remote branch deletion,
  with high-impact confirmation, `-WhatIf`, local-only `-Force`, validated refs,
  and explicit configured remote selection (`-RemoteName`, default `origin`).
- Added `Set-Branch` to switch local branches, create at HEAD with `-CreateNew`,
  or create a local branch with a remote upstream using `-Track`. Supports
  repository paths, `-WhatIf`/`-Confirm`, and explicit `-Force` to discard local
  changes without resetting existing branches or bypassing worktree protection.
- `Get-Branch` lists local and cached remote-tracking refs as typed `GitBranch`
  objects using machine-readable git output, with current-branch state,
  upstream/ahead/behind information and symbolic targets. Supports repository
  path pipeline input and local/remote filtering without fetching or changing
  the current directory. Implicit partial-clone object fetches are disabled
  in child git processes.
- `Update-Worktrees -ChangedOnly` returns only `Updated`, `Removed`, `Failed`,
  and `StashFailed` worktree results, matching `Update-AllWorktrees`. Default
  output and update behavior are unchanged; WhatIf previews, warnings, and
  errors remain visible.
- Added `Get-GitTag` for typed, read-only local tag discovery with exact/wildcard
  name filters, repository path input, annotated/lightweight metadata, full tag
  annotations, offset-preserving dates, and correctly peeled commit/blob/tree
  targets (including nested tags).

## [0.8.2] - 2026-09-08

### Fixed
- Shared git execution for fetch and worktree creation/maintenance now resolves
  the native executable, preserves literal arguments and the PowerShell working
  directory, and disables interactive credential/editor prompts. Redirected
  streams are drained concurrently without changing the caller's environment.

## [0.8.1] - 2026-08-27

### Fixed
- The bundled worktree predictor path is now constructed with multi-segment
  `Join-Path` (`'bin' 'WorktreePredictor.dll'`) instead of a hard-coded
  backslash (`'bin\WorktreePredictor.dll'`), so the predictor is found
  correctly on Linux and macOS. (Fixes #155.)
- `Get-GitStatusSummary` now reports the branch name for an empty repository
  (unborn branch) instead of the literal `No commits yet on <branch>` phrase.
- `Find-StaleBranch` now surfaces a clear error and classifies nothing when
  `git ls-remote` fails (e.g. an unreachable remote), rather than treating the
  empty remote ref set as proof that every local branch is stale.
- `Update-Worktrees -CheckRemote` now warns and leaves `NoUpstream` worktrees
  unclassified when `git ls-remote` fails, instead of marking them all
  `Removed` from the empty ref set.
- `Update-AllWorktrees -GitHubAccountResolver` no longer fails with a
  ForEach-Object -Parallel binding error. The resolver now runs in the parent
  runspace and its results are merged into a per-repository `GitHubAccountMap`
  passed to each worker; caller-supplied `-GitHubAccountMap` entries still take
  precedence and the parallel reactive fallback is preserved.

## [0.8.0] - 2026-08-27

### Added
- `Update-AllWorktrees -ChangedOnly` emits one compact row per updated,
  removed, or failed worktree while retaining organization/repository context.
- Added compact default table views for repository-level
  `AllWorktreesUpdateResult` objects and flattened
  `AllWorktreesChangedResult` rows.

## [0.7.0] - 2026-08-25

### Added
- Added `Update-AllWorktrees` to discover repositories under a configurable root
  and update each repository in parallel with org/repo tagging and filters.
- Added `Move-Worktree` to move linked worktrees by branch name or path while
  refusing the main/root worktree and surfacing `git worktree move` failures.

## [0.6.0] - 2026-08-21

### Added
- Added consistent `-Path` repository targeting to Git status, worktree, sync,
  stale-branch, and worktree-update helpers so callers can operate on another
  repository without changing the current location.
- `New-Worktree` and `Add-Worktree` now accept `-WorktreePath` to place the
  created worktree at an explicit destination while preserving the conventional
  sibling path when omitted.

### Changed
- Register the bundled worktree predictor without eagerly importing PSReadLine,
  preserving predictor behavior while reducing cold import overhead.

### Fixed
- `Update-Worktrees` now reports behind worktrees with in-progress git
  operations as `InProgress` and skips stash/fast-forward handling so rebases,
  merges, cherry-picks, reverts, and bisects are left untouched.

## [0.5.0] - 2026-08-20

### Added
- Added `Remove-StaleWorktree` and `Repair-Worktree` for `git worktree prune`
  and `git worktree repair` maintenance workflows.
- `Remove-Worktree` and `Set-Worktree` now accept `-Path` and `Path` pipeline
  input, allowing detached, prunable, and non-standard-location worktrees to be
  addressed by their real filesystem path.
- `Lock-Worktree` and `Unlock-Worktree` wrap `git worktree lock` and
  `git worktree unlock` by branch name, with optional lock reasons.
- `Get-Worktrees` now surfaces the remaining `git worktree list --porcelain`
  state on each object: `Bare`, `Detached`, `Locked`/`LockReason`, and
  `Prunable`/`PrunableReason`. Existing `Path`/`Commit`/`Branch` behavior is
  unchanged.

### Changed
- `Remove-Worktree` and `Set-Worktree` now resolve branch names through
  `Get-Worktrees` instead of reconstructing a conventional sibling path.

## [0.4.0] - 2026-08-20

### Added
- Added direct test coverage for the core worktree cmdlets.
- Added test coverage for `Update-Worktrees` current, no-upstream, and clean
  fast-forward result statuses.

### Fixed
- `Find-StaleBranch` no longer reports never-pushed local branches by default;
  use `-IncludeNeverPushed` to include local-only branches intentionally.

## [0.3.0] - 2026-08-14

### Added
- `Sync-GitRemote` is now GitHub-account-aware. When more than one account is
  signed in to the `gh` CLI for a remote's host — github.com or a GitHub
  Enterprise host — the fetch for that remote runs with the account that can
  access it. A per-account token is acquired with `gh auth token` and injected
  into the git child process environment only, so the globally-active `gh`
  account is never changed and concurrent fetches never cross-contaminate
  credentials. New `-GitHubAccountMap` (host/owner → account) and
  `-GitHubAccountResolver` (scriptblock) parameters choose the account, with a
  reactive fallback that tries the active account and retries the remaining
  signed-in accounts on an auth failure (caching the winner for the session).
  `-NoGitHubAccountResolve` opts out. It is a graceful no-op — identical to
  plain `git fetch` — when `gh` is absent, only one account is signed in for the
  host, the host is not one `gh` manages, or `gh auth token` fails.
- `Update-Worktrees` gains matching `-GitHubAccountMap`,
  `-GitHubAccountResolver`, and `-NoGitHubAccountResolve` parameters, forwarded
  to `Sync-GitRemote`.

### Fixed
- `Get-GitStatusSummary -Path` now fails fast when the target path cannot be
  entered and only calls `Pop-Location` after a successful `Push-Location`, so a
  bad path cannot corrupt the caller's location stack.
- `Update-Worktrees` now serializes dirty worktrees that need `git stash`
  push/pop while still fast-forwarding clean worktrees in parallel, preventing
  concurrent workers from popping each other's shared repository stash.
- `Repair-RepositoryLayout` now uses the platform path separator when converting
  nested git branch names into directories and when checking whether the current
  directory is inside a repository or worktree.
- `Add-Worktree` now requires a non-empty `-BranchName`, failing during parameter
  binding instead of attempting to create a worktree with an empty branch name.
- `Format-GitStatusSegment` now renders diverged upstream relations in the same
  down-then-up, space-separated order as `Get-GitStatusSummary.StatusString`
  (for example, `↓4 ↑1`).
- The bundled worktree predictor now drains `git` stdout and stderr concurrently
  and kills timed-out `git` processes, preventing stderr pipe deadlocks from
  permanently disabling cache refreshes.
- `Sync-GitRemote` now returns `Updated` results for fast-forwarded refs.
- Git tab completion now offers the destination path for renamed/copied files
  and preserves non-ASCII paths in `git status --porcelain` completions.
- `Sync-GitRemote` now parses fetch output with a stable C locale so result
  classification does not depend on the caller's git localization.

## [0.2.0] - 2026-08-12

### Added
- `Format-GitStatusSegment` — render a `GitStatusSummary` (from
  `Get-GitStatusSummary`) as a colored posh-git-style prompt segment
  (`[branch|OP ↑A↓B +A ~M -D | +A ~M -D !C]`). Emits an ANSI-colored string via
  `$PSStyle` (capturable/testable), branch color reflecting upstream state.
  `-ShowChangeCounts:$false` renders only the branch, operation, and ahead/behind
  relation (for large repos where counting working-tree changes is expensive).

### Fixed
- `Get-GitStatusSummary` no longer hard-codes Windows path separators, so it works
  on Linux/macOS. Git-reported paths are only normalized to backslashes on Windows,
  and in-progress operation detection (rebase, merge, revert, cherry-pick, bisect)
  now resolves its `.git` sentinel files cross-platform instead of always returning
  `$null` for `Operation` off Windows.
- The bundled worktree predictor's background cache refresh is now thread-safe: the
  `refreshing` guard uses an atomic compare-and-exchange (instead of a non-atomic
  check-then-set that allowed overlapping refreshes) and the cache timestamp is
  published atomically, and the guard is released even if scheduling the refresh
  fails. Background refresh failures are now traced instead of silently swallowed.
- The worktree predictor's identifier is defined once and shared between
  registration and cleanup, so it can no longer leak across a module reload if the
  two copies drifted.
- `Find-StaleBranch -IncludePrStatus` now validates the branch name and the Azure
  DevOps org/project/repo before passing them to `az`, preventing command injection
  via `cmd.exe` metacharacters in those names when `az` resolves to `az.cmd`
  (CVE-2024-1874 class). Unsafe names skip the PR lookup with a warning.

## [0.1.0] - 2026-08-05

### Added
- Initial `Shmuelie.Git`: git repository, worktree, status, completion, and
  PSReadLine prediction helpers, including `New-Repository`, the worktree
  lifecycle cmdlets, `Update-Worktrees`, `Find-StaleBranch`,
  `Get-GitStatusSummary`, and a bundled worktree predictor.

### Fixed
- `Get-Worktrees` no longer stores a `$null` path for a worktree whose directory
  was deleted manually. It now keeps the git-reported path when the directory no
  longer resolves, so `Get-RootWorktree` and callers behave correctly for stale
  worktrees.
- `Find-StaleBranch` now throws a clear error when run outside a git repository
  instead of silently returning nothing (it checked no exit code and redirected
  the git error away).
- The bundled worktree predictor is cleaned up on module removal even when it was
  already registered from an earlier import; the module now captures the existing
  predictor handle so `OnRemove` can unload it.
