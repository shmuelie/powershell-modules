function New-GitHubIssue {
    <#
    .SYNOPSIS
    Create a new GitHub issue.
    .DESCRIPTION
    Wraps `gh issue create` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`)
    and returns a typed result containing the created issue URL and number.
    .PARAMETER Title
    Issue title.
    .PARAMETER Body
    Issue body text. Defaults to empty string.
    .PARAMETER Label
    One or more existing label names to apply.
    .PARAMETER Assignee
    One or more assignee logins.
    .PARAMETER Milestone
    Milestone title to associate with the issue.
    .PARAMETER Repository
    Target repository in 'owner/repo' format. Uses the current Git repository when omitted.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    New-GitHubIssue -Repository octocat/Hello-World -Title 'Bug report' -Body 'Steps to reproduce' -Label bug
    Creates a new issue labeled 'bug'.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/New-GitHubIssue.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/New-GitHubIssue.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$Title,

        [AllowEmptyString()]
        [string]$Body = '',

        [string[]]$Label,
        [string[]]$Assignee,
        [string]$Milestone,
        [string]$Repository,
        [string]$Account,
        [string]$Hostname
    )

    Assert-GitHubTokenText -Value $Title -ParameterName 'Title'
    if ($null -ne $Body -and $Body.Contains([char]0)) {
        throw [System.ArgumentException]::new("Parameter 'Body' cannot contain null characters.", 'Body')
    }

    $args = [System.Collections.Generic.List[string]]::new()
    $args.Add('issue')
    $args.Add('create')
    Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
    $args.Add('--title')
    $args.Add($Title)
    $args.Add('--body')
    $args.Add($Body)
    if ($null -ne $Label) {
        foreach ($labelName in $Label) {
            Assert-GitHubTokenText -Value $labelName -ParameterName 'Label' -DisallowLeadingDash
            $args.Add('--label')
            $args.Add($labelName)
        }
    }
    if ($null -ne $Assignee) {
        foreach ($assigneeName in $Assignee) {
            Assert-GitHubTokenText -Value $assigneeName -ParameterName 'Assignee' -DisallowLeadingDash
            $args.Add('--assignee')
            $args.Add($assigneeName)
        }
    }
    if (-not [string]::IsNullOrEmpty($Milestone)) {
        Assert-GitHubTokenText -Value $Milestone -ParameterName 'Milestone' -DisallowLeadingDash
        $args.Add('--milestone')
        $args.Add($Milestone)
    }

    $target = if ($Repository) { "$Repository ($Title)" } else { $Title }
    if ($PSCmdlet.ShouldProcess($target, 'Create GitHub issue')) {
        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        $url = $result.StdOut.Trim()
        $number = if ($url -match '/issues/(\d+)\s*$') { [int]$Matches[1] } else { $null }
        [PSCustomObject]@{
            PSTypeName = 'Shmuelie.GitHub.Issue'
            Number     = $number
            Title      = $Title
            State      = 'OPEN'
            Url        = $url
            Repository = $Repository
        }
    }
}
