function New-GitHubPullRequest {
    <#
    .SYNOPSIS
    Create a new GitHub pull request.
    .DESCRIPTION
    Wraps `gh pr create` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`)
    and returns a typed pull request object containing the created URL and number.
    .PARAMETER Title
    Pull request title.
    .PARAMETER Body
    Pull request description body. Defaults to empty string.
    .PARAMETER Base
    Target base branch name.
    .PARAMETER Head
    Source head branch name.
    .PARAMETER Draft
    Create the pull request as a draft.
    .PARAMETER Label
    One or more label names to apply.
    .PARAMETER Reviewer
    One or more reviewer logins or team slugs.
    .PARAMETER Assignee
    One or more assignee logins.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    New-GitHubPullRequest -Title 'Add feature' -Body 'Summary' -Base main -Head feat/example
    Creates a pull request from feat/example into main.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/New-GitHubPullRequest.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/New-GitHubPullRequest.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$Title,

        [AllowEmptyString()]
        [string]$Body = '',

        [string]$Base,
        [string]$Head,
        [switch]$Draft,
        [string[]]$Label,
        [string[]]$Reviewer,
        [string[]]$Assignee,
        [string]$Repository,
        [string]$Account,
        [string]$Hostname
    )

    Assert-GitHubTokenText -Value $Title -ParameterName 'Title'
    if ($null -ne $Body -and $Body.Contains([char]0)) {
        throw [System.ArgumentException]::new("Parameter 'Body' cannot contain null characters.", 'Body')
    }

    $args = [System.Collections.Generic.List[string]]::new()
    $args.Add('pr')
    $args.Add('create')
    Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
    $args.Add('--title')
    $args.Add($Title)
    $args.Add('--body')
    $args.Add($Body)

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
    if ($Draft) { $args.Add('--draft') }
    if ($null -ne $Label) {
        foreach ($l in $Label) {
            Assert-GitHubTokenText -Value $l -ParameterName 'Label' -DisallowLeadingDash
            $args.Add('--label')
            $args.Add($l)
        }
    }
    if ($null -ne $Reviewer) {
        foreach ($r in $Reviewer) {
            Assert-GitHubTokenText -Value $r -ParameterName 'Reviewer' -DisallowLeadingDash
            $args.Add('--reviewer')
            $args.Add($r)
        }
    }
    if ($null -ne $Assignee) {
        foreach ($a in $Assignee) {
            Assert-GitHubTokenText -Value $a -ParameterName 'Assignee' -DisallowLeadingDash
            $args.Add('--assignee')
            $args.Add($a)
        }
    }

    $target = if ($Repository) { "$Repository ($Title)" } else { $Title }
    if ($PSCmdlet.ShouldProcess($target, 'Create GitHub pull request')) {
        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        $url = $result.StdOut.Trim()
        $number = if ($url -match '/pull/(\d+)\s*$') { [int]$Matches[1] } else { $null }
        [PSCustomObject]@{
            PSTypeName  = 'Shmuelie.GitHub.PullRequest'
            Number      = $number
            Title       = $Title
            State       = 'OPEN'
            IsDraft     = [bool]$Draft
            Url         = $url
            BaseRefName = $Base
            HeadRefName = $Head
            Repository  = $Repository
        }
    }
}
