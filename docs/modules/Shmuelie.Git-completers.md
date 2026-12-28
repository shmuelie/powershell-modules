---
title: Shmuelie.Git Argument Completers
description: Native git CLI tab completion and Shmuelie.Git parameter completer reference.
---

# Shmuelie.Git Argument Completers

`Shmuelie.Git` provides both a native `git` CLI tab completer (`Register-ArgumentCompleter -Native`) and context-aware parameter completers on worktree and repository commands.

**Module:** [Shmuelie.Git](Shmuelie.Git.md) · **Platform:** Cross-platform (PowerShell 7.4+ with `git`)

## Native CLI Tab Completer (`git`)

**Source:** [`modules/Shmuelie.Git/Private/GitTabCompletion.ps1`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Git/Private/GitTabCompletion.ps1)

- **Registered commands:** `git` (and `git.exe` on Windows).
- **Subcommands & flags:** Completes Git porcelain and plumbing subcommands, nested subcommands (such as `worktree`, `stash`, `remote`, `branch`, `submodule`, `bisect`, `notes`, `reflog`, `config`), short (`-`) and long (`--`) options, and configured Git aliases.
- **Dynamic local values:**
  - Local and remote-tracking branches, tags, and refs for ref-accepting commands (`checkout`, `switch`, `branch`, `merge`, `rebase`, `diff`, `log`, `reset`, `revert`, `cherry-pick`, `show`, `push`, `pull`, `fetch`).
  - Configured remote names (`git remote`), stash entries (`stash@{n}`), and modified/untracked/staged repository file paths for `add`, `restore`, `diff`, and `checkout`.
- **Quoting & safety:** Quotes branch names and paths containing spaces or PowerShell metacharacters safely. Executes only read-only local `git` queries — never fetches remotes, modifies the index/working tree, or evaluates arbitrary expressions.

## Parameter Completers

| Commands | Parameter | Completed Values & Context Rules | Registration |
|---|---|---|---|
| [Set-Repository](Shmuelie.Git/Set-Repository.md) | `-Name`, `-Org` | Local repository and organization names under `-Root` (or `$env:SOURCE_REPOS`), filtered by bound `-Org` / `-Name` | `Register-ArgumentCompleter` (`Shmuelie.Git.psm1`) |
| [Set-Repository](Shmuelie.Git/Set-Repository.md) | `-Branch`, `-Worktree` | Local branches and registered worktree names for the repository matched by bound `-Name`/`-Org`/`-Root` | `[ArgumentCompleter(...)]` |
| [Set-Worktree](Shmuelie.Git/Set-Worktree.md), [Remove-Worktree](Shmuelie.Git/Remove-Worktree.md), [Move-Worktree](Shmuelie.Git/Move-Worktree.md) | `-BranchName` | Registered worktree branch names in the caller's repository (suppressed when exact target `-Path` is bound) | `Register-ArgumentCompleter` (`Shmuelie.Git.psm1`) |
| [Add-Worktree](Shmuelie.Git/Add-Worktree.md) | `-BranchName` | Checkoutable local branches not already checked out in an existing worktree, scoped to bound source `-Path` (or repository aliases) when provided | `Register-ArgumentCompleter` (`Shmuelie.Git.psm1`) |

## Behavior and Guarantees

- **No expression evaluation:** Bound `-Path`/`-Root` AST values are accepted only as literal strings; dynamic expressions are never executed during tab completion.
- **No location or remote side effects:** Completion never changes the shell's working directory and never performs `git fetch`.
- See also [Shmuelie.Git Command Predictor](Shmuelie.Git-predictors.md) for inline PSReadLine predictions.
