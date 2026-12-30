function Get-GitHubIssue {
    <#
    .SYNOPSIS
    Get a GitHub issue by number or list issues in a repository.
    .DESCRIPTION
    Wraps `gh issue view` (when `-Number` is specified) and `gh issue list`,
    returning typed `Shmuelie.GitHub.Issue` objects.
    .PARAMETER Number
    Specific issue number to retrieve.
    .PARAMETER Repository
    Target repository in 'owner/repo' format. Uses the current Git repository when omitted.
    .PARAMETER State
    Issue state filter for listing ('open', 'closed', 'all'). Defaults to 'open'.
    .PARAMETER Label
    Filter listed issues by one or more label names.
    .PARAMETER Assignee
    Filter listed issues by assignee login.
    .PARAMETER Author
    Filter listed issues by author login.
    .PARAMETER Milestone
    Filter listed issues by milestone title.
    .PARAMETER Search
    Search query string for listing issues.
    .PARAMETER Limit
    Maximum number of issues to list. Defaults to 30.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubIssue -Repository octocat/Hello-World -State open
    Lists open issues in octocat/Hello-World.
    .EXAMPLE
    Get-GitHubIssue -Number 42 -Repository octocat/Hello-World
    Gets issue #42 from octocat/Hello-World.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubIssue.html
    #>
    [CmdletBinding(
        DefaultParameterSetName = 'List',
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubIssue.html'
    )]
    param(
        [Parameter(Mandatory, ParameterSetName = 'View', Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$Number,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [Parameter(ParameterSetName = 'List')]
        [ValidateSet('open', 'closed', 'all')]
        [string]$State = 'open',

        [Parameter(ParameterSetName = 'List')]
        [string[]]$Label,

        [Parameter(ParameterSetName = 'List')]
        [string]$Assignee,

        [Parameter(ParameterSetName = 'List')]
        [string]$Author,

        [Parameter(ParameterSetName = 'List')]
        [string]$Milestone,

        [Parameter(ParameterSetName = 'List')]
        [string]$Search,

        [Parameter(ParameterSetName = 'List')]
        [ValidateRange(1, 1000)]
        [int]$Limit = 30,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $fields = 'number,title,body,state,url,author,labels,assignees,milestone,createdAt,updatedAt,closedAt'
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('issue')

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
            if ($null -ne $Label) {
                foreach ($labelName in $Label) {
                    Assert-GitHubTokenText -Value $labelName -ParameterName 'Label' -DisallowLeadingDash
                    $args.Add('--label')
                    $args.Add($labelName)
                }
            }
            if (-not [string]::IsNullOrEmpty($Assignee)) {
                Assert-GitHubTokenText -Value $Assignee -ParameterName 'Assignee' -DisallowLeadingDash
                $args.Add('--assignee')
                $args.Add($Assignee)
            }
            if (-not [string]::IsNullOrEmpty($Author)) {
                Assert-GitHubTokenText -Value $Author -ParameterName 'Author' -DisallowLeadingDash
                $args.Add('--author')
                $args.Add($Author)
            }
            if (-not [string]::IsNullOrEmpty($Milestone)) {
                Assert-GitHubTokenText -Value $Milestone -ParameterName 'Milestone' -DisallowLeadingDash
                $args.Add('--milestone')
                $args.Add($Milestone)
            }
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
                PSTypeName = 'Shmuelie.GitHub.Issue'
                Number     = [int]$item.number
                Title      = [string]$item.title
                Body       = [string]$item.body
                State      = [string]$item.state
                Url        = [string]$item.url
                Author     = if ($item.author) { [string]$item.author.login } else { $null }
                Labels     = @($item.labels | ForEach-Object { [string]$_.name })
                Assignees  = @($item.assignees | ForEach-Object { [string]$_.login })
                Milestone  = if ($item.milestone) { [string]$item.milestone.title } else { $null }
                Repository = $Repository
                CreatedAt  = $item.createdAt
                UpdatedAt  = $item.updatedAt
                ClosedAt   = $item.closedAt
            }
        }
    }
}
