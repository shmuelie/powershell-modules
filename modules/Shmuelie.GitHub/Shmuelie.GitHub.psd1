@{
    RootModule           = 'Shmuelie.GitHub.psm1'
    ModuleVersion        = '0.2.0'
    GUID                 = '8d4f2b61-9e14-4c88-a3c7-5b2e91f04a18'
    Author               = 'Shmueli Englard'
    CompanyName          = 'Shmuelie'
    Copyright            = '(c) Shmueli Englard. All rights reserved.'
    Description          = 'Cross-platform PowerShell wrappers for common GitHub CLI (gh) workflows.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @(
        'Get-GitHubAccount',
        'Switch-GitHubAccount',
        'Get-GitHubRepository',
        'Get-GitHubFork',
        'Sync-GitHubFork',
        'Get-GitHubIssue',
        'New-GitHubIssue',
        'Set-GitHubIssue',
        'Close-GitHubIssue',
        'Get-GitHubLabel',
        'Set-GitHubLabel',
        'Get-GitHubMilestone',
        'Get-GitHubPullRequest',
        'New-GitHubPullRequest',
        'Set-GitHubPullRequest',
        'Get-GitHubPullRequestCheck',
        'Merge-GitHubPullRequest',
        'Close-GitHubPullRequest',
        'Get-GitHubRelease',
        'New-GitHubRelease',
        'Remove-GitHubRelease',
        'Get-GitHubWorkflow',
        'Get-GitHubWorkflowRun',
        'Start-GitHubWorkflow',
        'Restart-GitHubWorkflowRun'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    FormatsToProcess     = @('GitHub.format.ps1xml')
    PrivateData          = @{
        PSData = @{
            Tags       = @('GitHub', 'gh', 'Git', 'DevOps', 'CrossPlatform')
            LicenseUri = 'https://github.com/shmuelie/powershell-modules/blob/main/LICENSE'
            ProjectUri = 'https://github.com/shmuelie/powershell-modules'
        }
    }
}
