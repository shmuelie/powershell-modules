function Get-GitHubPullRequestCheck {
    <#
    .SYNOPSIS
    Get CI status checks for a GitHub pull request.
    .DESCRIPTION
    Wraps `gh pr checks <number> --json` and returns typed
    `Shmuelie.GitHub.PullRequestCheck` objects, preserving pending and failing
    check statuses (exit codes 8 and 1 when JSON output is returned).
    .PARAMETER Number
    Pull request number to inspect. Accepts pipeline input by property name.
    .PARAMETER Required
    Return only required status checks.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubPullRequestCheck -Number 12 -Repository octocat/Hello-World
    Lists all status checks for pull request #12.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubPullRequestCheck.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubPullRequestCheck.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$Number,

        [switch]$Required,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('pr')
        $args.Add('checks')
        $args.Add([string]$Number)
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
        if ($Required) { $args.Add('--required') }
        $args.Add('--json')
        $args.Add('name,state,bucket,workflow,link,startedAt,completedAt,description')

        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname -AllowedExitCodes @(0, 1, 8)
        if ([string]::IsNullOrWhiteSpace($result.StdOut) -and $result.ExitCode -ne 0) {
            $detail = if (-not [string]::IsNullOrWhiteSpace($result.StdErr)) { [Environment]::NewLine + $result.StdErr } else { '' }
            throw "GitHub CLI (gh) failed while querying checks for PR #$Number (exit code $($result.ExitCode)).$detail"
        }

        foreach ($item in @(ConvertFrom-GitHubJsonOutput -Json $result.StdOut)) {
            [PSCustomObject]@{
                PSTypeName  = 'Shmuelie.GitHub.PullRequestCheck'
                Number      = $Number
                Name        = [string]$item.name
                State       = [string]$item.state
                Bucket      = [string]$item.bucket
                Workflow    = [string]$item.workflow
                Link        = [string]$item.link
                Description = [string]$item.description
                StartedAt   = $item.startedAt
                CompletedAt = $item.completedAt
                Repository  = $Repository
            }
        }
    }
}
