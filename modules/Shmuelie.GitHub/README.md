# Shmuelie.GitHub

Cross-platform PowerShell 7.4+ wrappers for common GitHub developer workflows
backed by the official GitHub CLI (`gh`).

**Version:** 0.1.0

## Install

```powershell
Install-PSResource Shmuelie.GitHub
Import-Module Shmuelie.GitHub
```

## Commands

| Area | Commands |
|---|---|
| Accounts | `Get-GitHubAccount`, `Switch-GitHubAccount` |
| Repositories & forks | `Get-GitHubRepository`, `Get-GitHubFork`, `Sync-GitHubFork` |
| Issues, labels & milestones | `Get-GitHubIssue`, `New-GitHubIssue`, `Set-GitHubIssue`, `Close-GitHubIssue`, `Get-GitHubLabel`, `Set-GitHubLabel`, `Get-GitHubMilestone` |
| Pull requests | `Get-GitHubPullRequest`, `New-GitHubPullRequest`, `Set-GitHubPullRequest`, `Get-GitHubPullRequestCheck`, `Merge-GitHubPullRequest`, `Close-GitHubPullRequest` |
| Releases | `Get-GitHubRelease`, `New-GitHubRelease`, `Remove-GitHubRelease` |
| Actions workflows & runs | `Get-GitHubWorkflow`, `Get-GitHubWorkflowRun`, `Start-GitHubWorkflow`, `Restart-GitHubWorkflowRun` |

## Highlights

- **Safe import:** Importing `Shmuelie.GitHub` never launches `gh`, performs
  network calls, or initiates interactive authentication.
- **Process-scoped multi-account support:** Pass `-Account <login>` (and
  optionally `-Hostname <host>`) to any workflow cmdlet to resolve an ephemeral
  token via `gh auth token` and scope `GH_TOKEN` inside `try`/`finally` without
  mutating global `gh auth switch` state or logging tokens.
- **Safety & confirmation:** All state-changing cmdlets implement
  `SupportsShouldProcess` (`-WhatIf`/`-Confirm`), with `ConfirmImpact = 'High'`
  on destructive operations (`Merge-GitHubPullRequest`, `Remove-GitHubRelease`).
  Arguments are validated before invocation and passed via `ProcessStartInfo.ArgumentList`
  with Windows `.cmd`/`.bat` shim rejection.
- **Interactive completion & PSReadLine prediction:** Registers parameter
  completers (`-Account`, `-Hostname`, `-Label`/`-AddLabel`/`-RemoveLabel`,
  `-Workflow`, `-Branch`/`-Base`/`-Head`/`-Ref`), native `gh` / `gh.exe` CLI
  completion, and a bundled compiled PSReadLine predictor (`bin/GitHubPredictor.dll`)
  with lazy background caching, safe literal quoting, and clean lifecycle ownership.
- **No exported aliases:** `AliasesToExport` is empty.

## Examples

```powershell
Get-GitHubAccount -Hostname github.com
Get-GitHubRepository -Owner octocat -Limit 20
Get-GitHubFork -AllAccounts | Sync-GitHubFork -ChangedOnly -WhatIf
Get-GitHubIssue -Repository octocat/Hello-World -State open -Label bug
Get-GitHubPullRequest -Number 12 -Repository octocat/Hello-World | Get-GitHubPullRequestCheck
New-GitHubRelease -Repository octocat/Hello-World -Tag v1.0.0 -GenerateNotes -VerifyTag -WhatIf
Get-GitHubWorkflowRun -Repository octocat/Hello-World -Status failure -Limit 5 | Restart-GitHubWorkflowRun -FailedOnly -WhatIf
```

## Requirements

- PowerShell 7.4 or later on Windows, Linux, or macOS.
- [GitHub CLI (`gh`)](https://cli.github.com/) installed on `PATH` and
  authenticated (`gh auth login`).

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
