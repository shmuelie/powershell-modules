function Restart-GitHubWorkflowRun {
    <#
    .SYNOPSIS
    Rerun a GitHub Actions workflow run.
    .DESCRIPTION
    Wraps `gh run rerun <id>` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`).
    .PARAMETER RunId
    Workflow run database ID to rerun. Accepts pipeline input by property name.
    .PARAMETER FailedOnly
    Rerun only failed jobs and their dependents (`--failed`).
    .PARAMETER DebugLogging
    Enable runner and step debug logging (`--debug`).
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Restart-GitHubWorkflowRun -RunId 123456789 -FailedOnly -Repository octocat/Hello-World
    Reruns failed jobs in workflow run 123456789.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Restart-GitHubWorkflowRun.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Restart-GitHubWorkflowRun.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [Alias('DatabaseId', 'Id')]
        [ValidateRange(1, [long]::MaxValue)]
        [long]$RunId,

        [switch]$FailedOnly,
        [switch]$DebugLogging,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('run')
        $args.Add('rerun')
        $args.Add([string]$RunId)
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
        if ($FailedOnly) { $args.Add('--failed') }
        if ($DebugLogging) { $args.Add('--debug') }

        $target = if ($Repository) { "$Repository run #$RunId" } else { "run #$RunId" }
        if ($PSCmdlet.ShouldProcess($target, 'Rerun GitHub Actions workflow run')) {
            $null = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName   = 'Shmuelie.GitHub.WorkflowRerunResult'
                RunId        = $RunId
                Repository   = $Repository
                FailedOnly   = [bool]$FailedOnly
                DebugLogging = [bool]$DebugLogging
                Requested    = $true
            }
        }
    }
}
