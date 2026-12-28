---
title: Shmuelie.Git
description: PowerShell helpers for Git repositories, worktrees, status summaries, stale branches, tab completion, and PSReadLine prediction.
---

# Shmuelie.Git

Git repository, worktree, status, completion, and PSReadLine prediction helpers.

**Version:** 0.13.1 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Git/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Git/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Git
Import-Module Shmuelie.Git
```

## Highlights

- `New-Repository` clones into a standard `<root>/<org>/<repo>/<branch>` layout.
- `Set-Repository` navigates by repository name, preferring its default-branch
  worktree and then its primary worktree, with exact branch/worktree overrides
  and repository-aware local tab completion.
- Worktree lifecycle: `New-Worktree`, `Add-Worktree`, `Set-Worktree`,
  `Remove-Worktree`, `Update-Worktrees`.
- `Get-GitStatusSummary` returns a typed status object.
- `Get-Branch` and `Get-GitTag` inspect local refs as typed objects without fetching.
- `Set-Branch` and `Remove-Branch` make branch changes explicit and support confirmation.
- `Save-GitStash` and `Restore-GitStash` save and restore changes using native Git semantics.
- `Restore-Items` preserves staged changes unless `-IncludeIndex` is specified.
- `Set-Config` writes literal local, global or system settings with confirmation.
- `Update-Worktrees -ChangedOnly` limits output to actionable worktree results.
- A bundled `WorktreePredictor.dll` suggests worktree branches, checkoutable
  local branches, and local repository/organization names for `Shmuelie.Git`
  commands (`Set-Worktree`, `Remove-Worktree`, `Move-Worktree`, `Lock-Worktree`,
  `Unlock-Worktree`, `Get-WorktreePath`, `Add-Worktree`, `Set-Branch`,
  `Remove-Branch`, `Set-Repository`, `Update-AllWorktrees`, and
  `Repair-RepositoryLayout`) using substring matching.

## Worktree navigation

`New-Worktree` and `Add-Worktree` now enter the created worktree by default,
like `New-Repository`, even with an explicit `-Path`.
Add `-NoSetLocation` to scripts that must stay in the caller's directory.
The temporary compatibility switch `-SetLocation` still works; explicit
`-SetLocation:$false` still stays put and can be replaced with `-NoSetLocation`.
Do not combine the two switches, even when false. Failed creation and `-WhatIf`
never change location.

`Add-Worktree` branch completion uses the source `-Path` (or its repository
aliases), not an unrelated caller repository. The `-Path` parameter on
`Set-Worktree`, `Move-Worktree` and `Remove-Worktree` instead selects an exact
registered worktree root: existing targets resolve in their own repository.
Branch-name selection stays caller-scoped and cannot be combined with target
`-Path`; deleted/prunable targets still require caller repository context.
Completion does not execute path expressions, fetch remotes or change location.

## Removing worktrees: migration

`Remove-Worktree` now removes the backing local branch after successful worktree
removal by default. This retains its previous `git branch -D` cleanup semantics,
including deletion of unmerged branches. Add `-KeepBranch` to scripts that
previously omitted `-RemoveBranch` in order to preserve unfinished work.
Existing `-RemoveBranch` calls still work, and `-RemoveBranch:$false` still keeps
the branch. Enabling both `-KeepBranch` and `-RemoveBranch` is rejected.

Worktree removal and branch deletion have separate high-impact confirmations;
`-Confirm:$false` is the explicit unattended opt-in. `-WhatIf` previews the planned
operations and changes neither resource. Detached worktrees never delete branches,
failed or declined worktree removal preserves the branch, and no remote branch
is deleted. `-Force` keeps its existing single-`--force` worktree behavior without
bypassing confirmation or escalating after a failure.

## Interactive Capabilities Reference

- [Command Predictor (`WorktreePredictor`)](Shmuelie.Git-predictors.md)
- [Argument Completers (`git` CLI & cmdlet parameters)](Shmuelie.Git-completers.md)
