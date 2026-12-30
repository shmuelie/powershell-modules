function Get-GitHubMilestone {
    <#
    .SYNOPSIS
    List milestones defined in a GitHub repository.
    .DESCRIPTION
    Queries the GitHub REST API via `gh api repos/{owner}/{repo}/milestones`
    and returns typed `Shmuelie.GitHub.Milestone` objects.
    .PARAMETER Repository
    Target repository in 'owner/repo' format. When omitted, `{owner}/{repo}`
    placeholders are resolved by `gh` from the current Git repository.
    .PARAMETER State
    Milestone state filter ('open', 'closed', 'all'). Defaults to 'open'.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubMilestone -Repository octocat/Hello-World -State all
    Lists all open and closed milestones for octocat/Hello-World.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubMilestone.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubMilestone.html')]
    param(
        [Parameter(Position = 0, ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [ValidateSet('open', 'closed', 'all')]
        [string]$State = 'open',

        [string]$Account,
        [string]$Hostname
    )

    process {
        $repoSegment = '{owner}/{repo}'
        if (-not [string]::IsNullOrEmpty($Repository)) {
            Assert-GitHubRepository -Repository $Repository
            $parts = $Repository.Split('/')
            $repoSegment = if ($parts.Length -eq 3) { "$($parts[1])/$($parts[2])" } else { $Repository }
        }

        $endpoint = "repos/$repoSegment/milestones?state=$State&per_page=100"
        $result = Invoke-GitHubCli -Arguments @('api', $endpoint, '--paginate') -Account $Account -Hostname $Hostname
        foreach ($item in @(ConvertFrom-GitHubJsonOutput -Json $result.StdOut)) {
            [PSCustomObject]@{
                PSTypeName   = 'Shmuelie.GitHub.Milestone'
                Number       = [int]$item.number
                Title        = [string]$item.title
                Description  = [string]$item.description
                State        = [string]$item.state
                OpenIssues   = [int]$item.open_issues
                ClosedIssues = [int]$item.closed_issues
                DueOn        = $item.due_on
                Url          = [string]$item.html_url
                Repository   = $Repository
            }
        }
    }
}
