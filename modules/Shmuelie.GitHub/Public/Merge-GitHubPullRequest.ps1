function Merge-GitHubPullRequest {
    <#
    .SYNOPSIS
    Merge a GitHub pull request with explicit confirmation.
    .DESCRIPTION
    Wraps `gh pr merge` with `SupportsShouldProcess` and `ConfirmImpact = 'High'`
    so merges require explicit confirmation unless `-Confirm:$false` is supplied.
    .PARAMETER Number
    Pull request number to merge. Accepts pipeline input by property name.
    .PARAMETER Method
    Merge strategy: 'Merge', 'Squash', or 'Rebase'. Defaults to 'Squash'.
    .PARAMETER DeleteBranch
    Delete the head branch after merge.
    .PARAMETER Auto
    Enable auto-merge once merge requirements are met.
    .PARAMETER Subject
    Custom merge commit subject.
    .PARAMETER Body
    Custom merge commit body.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Merge-GitHubPullRequest -Number 12 -Repository octocat/Hello-World -Method Squash -DeleteBranch
    Squash-merges pull request #12 and deletes the source branch after confirmation.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Merge-GitHubPullRequest.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        ConfirmImpact = 'High',
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Merge-GitHubPullRequest.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$Number,

        [ValidateSet('Merge', 'Squash', 'Rebase')]
        [string]$Method = 'Squash',

        [switch]$DeleteBranch,
        [switch]$Auto,
        [string]$Subject,
        [string]$Body,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('pr')
        $args.Add('merge')
        $args.Add([string]$Number)
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
        $args.Add("--$($Method.ToLowerInvariant())")
        if ($DeleteBranch) { $args.Add('--delete-branch') }
        if ($Auto) { $args.Add('--auto') }
        if (-not [string]::IsNullOrEmpty($Subject)) {
            Assert-GitHubTokenText -Value $Subject -ParameterName 'Subject'
            $args.Add('--subject')
            $args.Add($Subject)
        }
        if (-not [string]::IsNullOrEmpty($Body)) {
            Assert-GitHubTokenText -Value $Body -ParameterName 'Body' -AllowNewlines
            $args.Add('--body')
            $args.Add($Body)
        }

        $target = if ($Repository) { "$Repository#$Number" } else { "#$Number" }
        if ($PSCmdlet.ShouldProcess($target, "Merge GitHub pull request ($Method)")) {
            $null = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName    = 'Shmuelie.GitHub.PullRequestMergeResult'
                Number        = $Number
                Repository    = $Repository
                Method        = $Method
                AutoMerge     = [bool]$Auto
                BranchDeleted = [bool]$DeleteBranch
                Merged        = (-not $Auto)
            }
        }
    }
}
