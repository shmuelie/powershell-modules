function Get-GitHubPullRequest {
    <#
    .SYNOPSIS
    Get a GitHub pull request by number or list pull requests in a repository.
    .DESCRIPTION
    Wraps `gh pr view` (when `-Number` is specified) and `gh pr list`,
    returning typed `Shmuelie.GitHub.PullRequest` objects.
    .PARAMETER Number
    Specific pull request number to retrieve.
    .PARAMETER Repository
    Target repository in 'owner/repo' format. Uses the current Git repository when omitted.
    .PARAMETER State
    Pull request state filter for listing ('open', 'closed', 'merged', 'all'). Defaults to 'open'.
    .PARAMETER Base
    Filter listed pull requests by base branch name.
    .PARAMETER Head
    Filter listed pull requests by head branch name.
    .PARAMETER Author
    Filter listed pull requests by author login.
    .PARAMETER Assignee
    Filter listed pull requests by assignee login.
    .PARAMETER Label
    Filter listed pull requests by one or more label names.
    .PARAMETER Draft
    Filter listed pull requests to drafts only.
    .PARAMETER Search
    Search query string for listing pull requests.
    .PARAMETER Limit
    Maximum number of pull requests to list. Defaults to 30.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubPullRequest -Repository octocat/Hello-World -State open
    Lists open pull requests in octocat/Hello-World.
    .EXAMPLE
    Get-GitHubPullRequest -Number 12 -Repository octocat/Hello-World
    Gets pull request #12 from octocat/Hello-World.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubPullRequest.html
    #>
    [CmdletBinding(
        DefaultParameterSetName = 'List',
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubPullRequest.html'
    )]
    param(
        [Parameter(Mandatory, ParameterSetName = 'View', Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$Number,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [Parameter(ParameterSetName = 'List')]
        [ValidateSet('open', 'closed', 'merged', 'all')]
        [string]$State = 'open',

        [Parameter(ParameterSetName = 'List')]
        [string]$Base,

        [Parameter(ParameterSetName = 'List')]
        [string]$Head,

        [Parameter(ParameterSetName = 'List')]
        [string]$Author,

        [Parameter(ParameterSetName = 'List')]
        [string]$Assignee,

        [Parameter(ParameterSetName = 'List')]
        [string[]]$Label,

        [Parameter(ParameterSetName = 'List')]
        [switch]$Draft,

        [Parameter(ParameterSetName = 'List')]
        [string]$Search,

        [Parameter(ParameterSetName = 'List')]
        [ValidateRange(1, 1000)]
        [int]$Limit = 30,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $fields = 'number,title,body,state,isDraft,url,baseRefName,headRefName,author,labels,assignees,reviewDecision,mergeable,createdAt,updatedAt,mergedAt,closedAt'
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('pr')

        if ($PSCmdlet.ParameterSetName -eq 'View') {
            $args.Add('view')
            $args.Add([string]$Number)
            Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
            $args.Add('--json')
            $args.Add($fields)
        } else {
            $args.Add('list')
            Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
            $args.Add('--state')
            $args.Add($State)
            if (-not [string]::IsNullOrEmpty($Base)) {
                Assert-GitHubRefName -RefName $Base -ParameterName 'Base'
                $args.Add('--base')
                $args.Add($Base)
            }
            if (-not [string]::IsNullOrEmpty($Head)) {
                Assert-GitHubRefName -RefName $Head -ParameterName 'Head'
                $args.Add('--head')
                $args.Add($Head)
            }
            if (-not [string]::IsNullOrEmpty($Author)) {
                Assert-GitHubTokenText -Value $Author -ParameterName 'Author' -DisallowLeadingDash
                $args.Add('--author')
                $args.Add($Author)
            }
            if (-not [string]::IsNullOrEmpty($Assignee)) {
                Assert-GitHubTokenText -Value $Assignee -ParameterName 'Assignee' -DisallowLeadingDash
                $args.Add('--assignee')
                $args.Add($Assignee)
            }
            if ($null -ne $Label) {
                foreach ($l in $Label) {
                    Assert-GitHubTokenText -Value $l -ParameterName 'Label' -DisallowLeadingDash
                    $args.Add('--label')
                    $args.Add($l)
                }
            }
            if ($Draft) { $args.Add('--draft') }
            if (-not [string]::IsNullOrEmpty($Search)) {
                Assert-GitHubTokenText -Value $Search -ParameterName 'Search'
                $args.Add('--search')
                $args.Add($Search)
            }
            $args.Add('--limit')
            $args.Add([string]$Limit)
            $args.Add('--json')
            $args.Add($fields)
        }

        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        foreach ($item in @(ConvertFrom-GitHubJsonOutput -Json $result.StdOut)) {
            [PSCustomObject]@{
                PSTypeName     = 'Shmuelie.GitHub.PullRequest'
                Number         = [int]$item.number
                Title          = [string]$item.title
                Body           = [string]$item.body
                State          = [string]$item.state
                IsDraft        = [bool]$item.isDraft
                Url            = [string]$item.url
                BaseRefName    = [string]$item.baseRefName
                HeadRefName    = [string]$item.headRefName
                Author         = if ($item.author) { [string]$item.author.login } else { $null }
                Labels         = @($item.labels | ForEach-Object { [string]$_.name })
                Assignees      = @($item.assignees | ForEach-Object { [string]$_.login })
                ReviewDecision = [string]$item.reviewDecision
                Mergeable      = [string]$item.mergeable
                Repository     = $Repository
                CreatedAt      = $item.createdAt
                UpdatedAt      = $item.updatedAt
                MergedAt       = $item.mergedAt
                ClosedAt       = $item.closedAt
            }
        }
    }
}
