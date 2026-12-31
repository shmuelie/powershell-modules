# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

## [0.2.0] - 2026-12-31

### Changed
- Added `-Branch` to `Get-GitHubFork` for branch-specific fork/upstream comparison
  using GraphQL `ref(qualifiedName: $refName)` variables, while preserving
  existing default-branch query behavior when omitted. (#571)
- Added `-InputObject` as an alias for `Sync-GitHubFork -Fork` and updated
  pipeline/input binding to accept single objects and arrays consistently. (#571)

## [0.1.0] - 2026-12-29

### Added
- Parameter argument completers (`-Account`, `-Hostname`, `-Label`, `-AddLabel`,
  `-RemoveLabel`, `-Workflow`, `-Branch`, `-Base`, `-Head`, `-Ref`), native
  `gh` / `gh.exe` CLI tab completion, and bundled compiled PSReadLine command
  predictor (`GitHubPredictor.dll`, subsystem GUID
  `4b8c7d2e-91a3-4f6c-b5e0-2d9f8a1c6e43`) with lazy background caching, safe
  PowerShell literal quoting, clean registration/unregistration, and DocFX
  reference docs. (#553)
- `Get-GitHubFork` and `Sync-GitHubFork` cmdlets for cursor-paginated GraphQL
  fork discovery and atomic strict fast-forward upstream synchronization
  (`PATCH /repos/{owner}/{repo}/git/refs/heads/{branch}` with `force: false`),
  including custom table views, `-Branch` overrides with `/` URL encoding,
  `-Account` / `-AllAccounts` ephemeral `GH_TOKEN` scoping, `-ChangedOnly`,
  `-WhatIf`/`-Confirm`, and explicit status classifications (`UpToDate`,
  `Updated`, `Ahead`, `Diverged`, `BranchMismatch`, `BranchNotFound`,
  `Archived`, `NoParent`, `Empty`, `WhatIf`, `Skipped`, `Failed`). (#551)
- Initial `Shmuelie.GitHub` cross-platform module wrapping GitHub CLI (`gh`)
  workflows for accounts (`Get-GitHubAccount`, `Switch-GitHubAccount`),
  repositories (`Get-GitHubRepository`), issues/labels/milestones
  (`Get-GitHubIssue`, `New-GitHubIssue`, `Set-GitHubIssue`, `Close-GitHubIssue`,
  `Get-GitHubLabel`, `Set-GitHubLabel`, `Get-GitHubMilestone`), pull requests
  (`Get-GitHubPullRequest`, `New-GitHubPullRequest`, `Set-GitHubPullRequest`,
  `Get-GitHubPullRequestCheck`, `Merge-GitHubPullRequest`,
  `Close-GitHubPullRequest`), releases (`Get-GitHubRelease`,
  `New-GitHubRelease`, `Remove-GitHubRelease`), and Actions workflows/runs
  (`Get-GitHubWorkflow`, `Get-GitHubWorkflowRun`, `Start-GitHubWorkflow`,
  `Restart-GitHubWorkflowRun`) with process-scoped `-Account` token handling,
  strict argument validation, and `SupportsShouldProcess` on all mutations. (#544)
