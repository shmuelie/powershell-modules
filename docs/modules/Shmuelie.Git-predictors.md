---
title: Shmuelie.Git Command Predictor
description: Reference for WorktreePredictor, the compiled PSReadLine command predictor bundled with Shmuelie.Git.
---

# Shmuelie.Git Command Predictor

`Shmuelie.Git` bundles a compiled PSReadLine command predictor (`WorktreePredictor.dll`) that suggests Git worktree branches, checkoutable local branches, local repository names, and organization names across `Shmuelie.Git` commands.

**Module:** [Shmuelie.Git](Shmuelie.Git.md) · **Assembly:** `bin/WorktreePredictor.dll` · **Source:** [`modules/Shmuelie.Git/Predictor/WorktreePredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Git/Predictor/WorktreePredictor.cs)

## Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `Worktree` |
| Subsystem GUID | `a1b2c3d4-e5f6-7890-abcd-ef1234567890` |
| Assembly | `bin/WorktreePredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine and `git`) |

## Targeted Commands and Parameter Slots

| Command Family | Commands | Targeted Slots / Parameters |
|---|---|---|
| **Worktree branches** | `Set-Worktree` (`cw`), `Remove-Worktree` (`rw`), `Move-Worktree`, `Lock-Worktree`, `Unlock-Worktree`, `Get-WorktreePath` | `-BranchName` / positional branch slot (suppressed when exact target `-Path` is supplied) |
| **Checkoutable local branches** | `Add-Worktree`, `Set-Branch`, `Remove-Branch` | `-BranchName` / `-Name` / positional branch slot (filters out branches already checked out in worktrees for `Add-Worktree`) |
| **Local repositories & organizations** | `Set-Repository`, `Update-AllWorktrees`, `Repair-RepositoryLayout` | `-Name`, `-Org` / `-Organization`, `-Exclude` (honors `-Root` override when supplied) |

## Matching and Quoting Rules

- **Matching:** Case-insensitive substring matching with AST-based parameter slot resolution that understands PowerShell common parameters, `ShouldProcess` parameters, and parameter aliases.
- **Quoting:** Formats branch, repository, and organization names as safe PowerShell literal arguments (single-quoting values with spaces or shell metacharacters so untrusted ref names can never execute code).

## Data Sources, Caching, and Refresh

- **Local read-only sources:** Runs read-only local Git commands (`git worktree list --porcelain`, `git for-each-ref`) for the active repository and scans the local repository root (`$env:SOURCE_REPOS` or explicit `-Root`) for `<org>/<repo>` directories. Never fetches remotes or mutates repository state.
- **Refresh triggers:** Refreshed asynchronously on filesystem location changes (`LocationChangedAction` calling `WorktreeCommandPredictor.UpdateWorkingDirectory(...)`), on explicit `Update-WorktreePrediction` calls, and after worktree/branch mutations.
- **Thread safety:** Uses immutable snapshots and atomic refresh guards (`Interlocked`) with no `PowerShell.OnIdle` hooks.

## Lifecycle

- Registered automatically on `Import-Module Shmuelie.Git` when `bin/WorktreePredictor.dll` exists and no `Worktree` predictor is already registered.
- Detaches the `LocationChangedAction` delegate and removes the module-owned predictor registration cleanly on `Remove-Module Shmuelie.Git`.
