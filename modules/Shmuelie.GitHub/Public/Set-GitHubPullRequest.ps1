function Set-GitHubPullRequest {
    <#
    .SYNOPSIS
    Update metadata, labels, reviewers, assignees, or base branch on a GitHub pull request.
    .DESCRIPTION
    Wraps `gh pr edit` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`).
    .PARAMETER Number
    Pull request number to update. Accepts pipeline input by property name.
    .PARAMETER Title
    Updated pull request title.
    .PARAMETER Body
    Updated pull request body text.
    .PARAMETER Base
    Updated base branch name.
    .PARAMETER AddLabel
    One or more label names to add.
    .PARAMETER RemoveLabel
    One or more label names to remove.
    .PARAMETER AddReviewer
    One or more reviewer logins to add.
    .PARAMETER RemoveReviewer
    One or more reviewer logins to remove.
    .PARAMETER AddAssignee
    One or more assignee logins to add.
    .PARAMETER RemoveAssignee
    One or more assignee logins to remove.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Set-GitHubPullRequest -Number 12 -Repository octocat/Hello-World -AddLabel 'enhancement'
    Adds the 'enhancement' label to pull request #12.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Set-GitHubPullRequest.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Set-GitHubPullRequest.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$Number,

        [string]$Title,
        [AllowEmptyString()][string]$Body,
        [string]$Base,
        [string[]]$AddLabel,
        [string[]]$RemoveLabel,
        [string[]]$AddReviewer,
        [string[]]$RemoveReviewer,
        [string[]]$AddAssignee,
        [string[]]$RemoveAssignee,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('pr')
        $args.Add('edit')
        $args.Add([string]$Number)
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository

        $hasChange = $false
        if ($PSBoundParameters.ContainsKey('Title')) {
            Assert-GitHubTokenText -Value $Title -ParameterName 'Title'
            $args.Add('--title')
            $args.Add($Title)
            $hasChange = $true
        }
        if ($PSBoundParameters.ContainsKey('Body')) {
            if ($null -ne $Body -and $Body.Contains([char]0)) {
                throw [System.ArgumentException]::new("Parameter 'Body' cannot contain null characters.", 'Body')
            }
            $args.Add('--body')
            $args.Add($Body)
            $hasChange = $true
        }
        if ($PSBoundParameters.ContainsKey('Base')) {
            Assert-GitHubRefName -RefName $Base -ParameterName 'Base'
            $args.Add('--base')
            $args.Add($Base)
            $hasChange = $true
        }
        if ($null -ne $AddLabel) {
            foreach ($l in $AddLabel) {
                Assert-GitHubTokenText -Value $l -ParameterName 'AddLabel' -DisallowLeadingDash
                $args.Add('--add-label')
                $args.Add($l)
                $hasChange = $true
            }
        }
        if ($null -ne $RemoveLabel) {
            foreach ($l in $RemoveLabel) {
                Assert-GitHubTokenText -Value $l -ParameterName 'RemoveLabel' -DisallowLeadingDash
                $args.Add('--remove-label')
                $args.Add($l)
                $hasChange = $true
            }
        }
        if ($null -ne $AddReviewer) {
            foreach ($r in $AddReviewer) {
                Assert-GitHubTokenText -Value $r -ParameterName 'AddReviewer' -DisallowLeadingDash
                $args.Add('--add-reviewer')
                $args.Add($r)
                $hasChange = $true
            }
        }
        if ($null -ne $RemoveReviewer) {
            foreach ($r in $RemoveReviewer) {
                Assert-GitHubTokenText -Value $r -ParameterName 'RemoveReviewer' -DisallowLeadingDash
                $args.Add('--remove-reviewer')
                $args.Add($r)
                $hasChange = $true
            }
        }
        if ($null -ne $AddAssignee) {
            foreach ($a in $AddAssignee) {
                Assert-GitHubTokenText -Value $a -ParameterName 'AddAssignee' -DisallowLeadingDash
                $args.Add('--add-assignee')
                $args.Add($a)
                $hasChange = $true
            }
        }
        if ($null -ne $RemoveAssignee) {
            foreach ($a in $RemoveAssignee) {
                Assert-GitHubTokenText -Value $a -ParameterName 'RemoveAssignee' -DisallowLeadingDash
                $args.Add('--remove-assignee')
                $args.Add($a)
                $hasChange = $true
            }
        }

        if (-not $hasChange) {
            throw [System.ArgumentException]::new('Specify at least one field to update on the GitHub pull request.')
        }

        $target = if ($Repository) { "$Repository#$Number" } else { "#$Number" }
        if ($PSCmdlet.ShouldProcess($target, 'Update GitHub pull request')) {
            $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName = 'Shmuelie.GitHub.PullRequestUpdateResult'
                Number     = $Number
                Repository = $Repository
                Url        = $result.StdOut.Trim()
                Updated    = $true
            }
        }
    }
}
