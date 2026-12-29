function Set-GitHubIssue {
    <#
    .SYNOPSIS
    Update fields, labels, assignees, or milestone on an existing GitHub issue.
    .DESCRIPTION
    Wraps `gh issue edit` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`).
    .PARAMETER Number
    Issue number to update. Accepts pipeline input by property name.
    .PARAMETER Title
    Updated issue title.
    .PARAMETER Body
    Updated issue body text.
    .PARAMETER AddLabel
    One or more label names to add.
    .PARAMETER RemoveLabel
    One or more label names to remove.
    .PARAMETER AddAssignee
    One or more assignee logins to add.
    .PARAMETER RemoveAssignee
    One or more assignee logins to remove.
    .PARAMETER Milestone
    Milestone title to set.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Set-GitHubIssue -Number 42 -Repository octocat/Hello-World -AddLabel 'enhancement'
    Adds the 'enhancement' label to issue #42.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Set-GitHubIssue.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Set-GitHubIssue.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$Number,

        [string]$Title,
        [AllowEmptyString()][string]$Body,
        [string[]]$AddLabel,
        [string[]]$RemoveLabel,
        [string[]]$AddAssignee,
        [string[]]$RemoveAssignee,
        [string]$Milestone,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('issue')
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
        if ($PSBoundParameters.ContainsKey('Milestone')) {
            Assert-GitHubTokenText -Value $Milestone -ParameterName 'Milestone' -DisallowLeadingDash
            $args.Add('--milestone')
            $args.Add($Milestone)
            $hasChange = $true
        }

        if (-not $hasChange) {
            throw [System.ArgumentException]::new('Specify at least one field to update on the GitHub issue.')
        }

        $target = if ($Repository) { "$Repository#$Number" } else { "#$Number" }
        if ($PSCmdlet.ShouldProcess($target, 'Update GitHub issue')) {
            $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName = 'Shmuelie.GitHub.IssueUpdateResult'
                Number     = $Number
                Repository = $Repository
                Url        = $result.StdOut.Trim()
                Updated    = $true
            }
        }
    }
}
