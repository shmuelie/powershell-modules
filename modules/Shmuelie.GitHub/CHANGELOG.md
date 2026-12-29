# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

### Added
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
