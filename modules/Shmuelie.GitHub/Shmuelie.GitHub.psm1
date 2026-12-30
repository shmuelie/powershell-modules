foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

Export-ModuleMember -Function @(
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
