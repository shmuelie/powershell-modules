---
title: Shmuelie.GitHub Argument Completers
description: Parameter and native gh CLI tab completion reference for Shmuelie.GitHub.
---

# Shmuelie.GitHub Argument Completers

`Shmuelie.GitHub` registers cross-platform parameter argument completers for exported cmdlets and native CLI tab completion for `gh` and `gh.exe` via `Register-ArgumentCompleter` in `Shmuelie.GitHub.psm1`.

**Module:** [Shmuelie.GitHub](Shmuelie.GitHub.md) · **Platform:** Cross-platform (PowerShell 7.4+)

## Parameter Completers

| Commands | Parameter | Completed Values & Data Source |
|---|---|---|
| [Switch-GitHubAccount](Shmuelie.GitHub/Switch-GitHubAccount.md), [Get-GitHubRepository](Shmuelie.GitHub/Get-GitHubRepository.md), [Get-GitHubFork](Shmuelie.GitHub/Get-GitHubFork.md), [Sync-GitHubFork](Shmuelie.GitHub/Sync-GitHubFork.md), [Get-GitHubIssue](Shmuelie.GitHub/Get-GitHubIssue.md), [New-GitHubIssue](Shmuelie.GitHub/New-GitHubIssue.md), [Set-GitHubIssue](Shmuelie.GitHub/Set-GitHubIssue.md), [Close-GitHubIssue](Shmuelie.GitHub/Close-GitHubIssue.md), [Get-GitHubLabel](Shmuelie.GitHub/Get-GitHubLabel.md), [Set-GitHubLabel](Shmuelie.GitHub/Set-GitHubLabel.md), [Get-GitHubMilestone](Shmuelie.GitHub/Get-GitHubMilestone.md), [Get-GitHubPullRequest](Shmuelie.GitHub/Get-GitHubPullRequest.md), [New-GitHubPullRequest](Shmuelie.GitHub/New-GitHubPullRequest.md), [Set-GitHubPullRequest](Shmuelie.GitHub/Set-GitHubPullRequest.md), [Get-GitHubPullRequestCheck](Shmuelie.GitHub/Get-GitHubPullRequestCheck.md), [Merge-GitHubPullRequest](Shmuelie.GitHub/Merge-GitHubPullRequest.md), [Close-GitHubPullRequest](Shmuelie.GitHub/Close-GitHubPullRequest.md), [Get-GitHubRelease](Shmuelie.GitHub/Get-GitHubRelease.md), [New-GitHubRelease](Shmuelie.GitHub/New-GitHubRelease.md), [Remove-GitHubRelease](Shmuelie.GitHub/Remove-GitHubRelease.md), [Get-GitHubWorkflow](Shmuelie.GitHub/Get-GitHubWorkflow.md), [Get-GitHubWorkflowRun](Shmuelie.GitHub/Get-GitHubWorkflowRun.md), [Start-GitHubWorkflow](Shmuelie.GitHub/Start-GitHubWorkflow.md), [Restart-GitHubWorkflowRun](Shmuelie.GitHub/Restart-GitHubWorkflowRun.md) | `-Account` | Authenticated GitHub CLI account logins from cached `gh auth status --json hosts` (scoped to bound `-Hostname` when present) |
| [Get-GitHubAccount](Shmuelie.GitHub/Get-GitHubAccount.md) and all `-Account`-enabled cmdlets | `-Hostname` | Configured GitHub CLI hostnames from cached `gh auth status --json hosts` (defaults to `github.com`) |
| [Get-GitHubIssue](Shmuelie.GitHub/Get-GitHubIssue.md), [New-GitHubIssue](Shmuelie.GitHub/New-GitHubIssue.md), [Get-GitHubPullRequest](Shmuelie.GitHub/Get-GitHubPullRequest.md), [New-GitHubPullRequest](Shmuelie.GitHub/New-GitHubPullRequest.md), [Set-GitHubIssue](Shmuelie.GitHub/Set-GitHubIssue.md), [Set-GitHubPullRequest](Shmuelie.GitHub/Set-GitHubPullRequest.md), [Set-GitHubLabel](Shmuelie.GitHub/Set-GitHubLabel.md) | `-Label`, `-AddLabel`, `-RemoveLabel`, `-Name` | Repository label names from cached `gh label list` (scoped by bound `-Repository`, `-Account`, and `-Hostname`) |
| [Get-GitHubWorkflowRun](Shmuelie.GitHub/Get-GitHubWorkflowRun.md), [Start-GitHubWorkflow](Shmuelie.GitHub/Start-GitHubWorkflow.md) | `-Workflow` | Repository workflow filenames/names from cached `gh workflow list` (scoped by bound `-Repository`, `-Account`, and `-Hostname`) |
| [Sync-GitHubFork](Shmuelie.GitHub/Sync-GitHubFork.md), [Get-GitHubPullRequest](Shmuelie.GitHub/Get-GitHubPullRequest.md), [New-GitHubPullRequest](Shmuelie.GitHub/New-GitHubPullRequest.md), [Set-GitHubPullRequest](Shmuelie.GitHub/Set-GitHubPullRequest.md), [Get-GitHubWorkflowRun](Shmuelie.GitHub/Get-GitHubWorkflowRun.md), [Start-GitHubWorkflow](Shmuelie.GitHub/Start-GitHubWorkflow.md) | `-Branch`, `-Base`, `-Head`, `-Ref` | Local Git branches from cached `git for-each-ref`, or remote branches via cached `gh api repos/{owner}/{repo}/branches` when `-Repository` is bound |

## Native CLI Completers

| Native Command | Behavior |
|---|---|
| `gh`, `gh.exe` | Delegates to `gh __complete <tokens>` with a bounded timeout and safe single-quoted literal escaping for candidates containing spaces or PowerShell metacharacters; falls back to static top-level `gh` subcommands when `gh` is unavailable |

## Behavior and Guarantees

- **Zero import-time side effects:** No `gh` or `git` commands execute during `Import-Module`; completion data is loaded lazily on first Tab press and cached in memory for 30 seconds.
- **Safe quoting:** Candidates containing whitespace or PowerShell metacharacters are emitted as safely escaped single-quoted literals.
- **Fail-closed:** Missing executables, unauthenticated state, or CLI errors return no completions instead of throwing interactive errors.
- See also [Shmuelie.GitHub Command Predictor](Shmuelie.GitHub-predictors.md) for inline PSReadLine predictions.
