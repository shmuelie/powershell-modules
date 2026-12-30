function Remove-GitHubRelease {
    <#
    .SYNOPSIS
    Delete a GitHub release with explicit confirmation.
    .DESCRIPTION
    Wraps `gh release delete <tag> --yes` with `SupportsShouldProcess` and
    `ConfirmImpact = 'High'`. Optionally removes the associated remote Git tag
    when `-CleanupTag` is specified.
    .PARAMETER Tag
    Release tag name to delete. Accepts pipeline input by property name.
    .PARAMETER CleanupTag
    Also delete the Git tag from the remote repository.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Remove-GitHubRelease -Tag v0.1.0-alpha -Repository octocat/Hello-World
    Deletes release v0.1.0-alpha after confirmation.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Remove-GitHubRelease.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        ConfirmImpact = 'High',
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Remove-GitHubRelease.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [Alias('TagName')]
        [string]$Tag,

        [switch]$CleanupTag,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        Assert-GitHubRefName -RefName $Tag -ParameterName 'Tag'

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('release')
        $args.Add('delete')
        $args.Add($Tag)
        $args.Add('--yes')
        if ($CleanupTag) { $args.Add('--cleanup-tag') }
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository

        $target = if ($Repository) { "$Repository@$Tag" } else { $Tag }
        if ($PSCmdlet.ShouldProcess($target, 'Delete GitHub release')) {
            $null = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
            [PSCustomObject]@{
                PSTypeName = 'Shmuelie.GitHub.ReleaseDeleteResult'
                TagName    = $Tag
                Repository = $Repository
                TagDeleted = [bool]$CleanupTag
                Deleted    = $true
            }
        }
    }
}
