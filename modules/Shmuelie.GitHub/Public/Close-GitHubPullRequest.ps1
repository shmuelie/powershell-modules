function Close-GitHubPullRequest {
    <#
    .SYNOPSIS
    Close a GitHub pull request without merging.
    .DESCRIPTION
    Wraps `gh pr close` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`).
    .PARAMETER Number
    Pull request number to close. Accepts pipeline input by property name.
    .PARAMETER Comment
    Optional closing comment to leave on the pull request.
    .PARAMETER DeleteBranch
    Delete the head branch after closing.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Close-GitHubPullRequest -Number 12 -Repository octocat/Hello-World -Comment 'Superseded by #15'
    Closes pull request #12 with a comment.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Close-GitHubPullRequest.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Close-GitHubPullRequest.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$Number,

        [string]$Comment,
        [switch]$DeleteBranch,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('pr')
        $args.Add('close')
        $args.Add([string]$Number)
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
        if (-not [string]::IsNullOrEmpty($Comment)) {
            Assert-GitHubTokenText -Value $Comment -ParameterName 'Comment' -AllowNewlines
            $args.Add('--comment')
            $args.Add($Comment)
        }
        if ($DeleteBranch) { $args.Add('--delete-branch') }

        $target = if ($Repository) { "$Repository#$Number" } else { "#$Number" }
        if ($PSCmdlet.ShouldProcess($target, 'Close GitHub pull request')) {
            $null = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName    = 'Shmuelie.GitHub.PullRequestCloseResult'
                Number        = $Number
                Repository    = $Repository
                State         = 'CLOSED'
                BranchDeleted = [bool]$DeleteBranch
            }
        }
    }
}
