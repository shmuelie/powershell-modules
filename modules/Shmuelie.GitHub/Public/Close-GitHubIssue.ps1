function Close-GitHubIssue {
    <#
    .SYNOPSIS
    Close a GitHub issue.
    .DESCRIPTION
    Wraps `gh issue close` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`).
    .PARAMETER Number
    Issue number to close. Accepts pipeline input by property name.
    .PARAMETER Reason
    Closure reason ('completed' or 'not planned').
    .PARAMETER Comment
    Optional closing comment to leave on the issue.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Close-GitHubIssue -Number 42 -Repository octocat/Hello-World -Reason completed
    Closes issue #42 as completed.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Close-GitHubIssue.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Close-GitHubIssue.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$Number,

        [ValidateSet('completed', 'not planned')]
        [string]$Reason,

        [string]$Comment,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('issue')
        $args.Add('close')
        $args.Add([string]$Number)
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository

        if (-not [string]::IsNullOrEmpty($Reason)) {
            $args.Add('--reason')
            $args.Add($Reason)
        }
        if (-not [string]::IsNullOrEmpty($Comment)) {
            Assert-GitHubTokenText -Value $Comment -ParameterName 'Comment' -AllowNewlines
            $args.Add('--comment')
            $args.Add($Comment)
        }

        $target = if ($Repository) { "$Repository#$Number" } else { "#$Number" }
        if ($PSCmdlet.ShouldProcess($target, 'Close GitHub issue')) {
            $null = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName = 'Shmuelie.GitHub.IssueCloseResult'
                Number     = $Number
                Repository = $Repository
                State      = 'CLOSED'
                Reason     = $Reason
            }
        }
    }
}
