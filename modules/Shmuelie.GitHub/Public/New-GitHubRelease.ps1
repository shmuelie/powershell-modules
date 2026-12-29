function New-GitHubRelease {
    <#
    .SYNOPSIS
    Create a GitHub release for a tag, optionally uploading release assets.
    .DESCRIPTION
    Wraps `gh release create` with `SupportsShouldProcess` (`-WhatIf`/`-Confirm`).
    Validates tag/target names and checks that any specified asset paths exist
    before invoking `gh`.
    .PARAMETER Tag
    Tag name for the release (for example, 'v1.0.0').
    .PARAMETER Target
    Optional target branch or commit SHA when creating a new tag.
    .PARAMETER Title
    Optional release title.
    .PARAMETER Notes
    Optional release notes text.
    .PARAMETER GenerateNotes
    Automatically generate release notes.
    .PARAMETER Draft
    Save the release as a draft instead of publishing immediately.
    .PARAMETER Prerelease
    Mark the release as a prerelease.
    .PARAMETER VerifyTag
    Abort if the tag does not already exist in the remote repository.
    .PARAMETER Asset
    One or more local file paths to upload as release assets.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    New-GitHubRelease -Repository octocat/Hello-World -Tag v1.0.0 -Title 'v1.0.0' -GenerateNotes -VerifyTag
    Creates a release for existing tag v1.0.0 with generated notes.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/New-GitHubRelease.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/New-GitHubRelease.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$Tag,

        [string]$Target,
        [string]$Title,
        [AllowEmptyString()][string]$Notes,
        [switch]$GenerateNotes,
        [switch]$Draft,
        [switch]$Prerelease,
        [switch]$VerifyTag,
        [string[]]$Asset,
        [string]$Repository,
        [string]$Account,
        [string]$Hostname
    )

    Assert-GitHubRefName -RefName $Tag -ParameterName 'Tag'

    $args = [System.Collections.Generic.List[string]]::new()
    $args.Add('release')
    $args.Add('create')
    $args.Add($Tag)
    Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository

    if (-not [string]::IsNullOrEmpty($Target)) {
        Assert-GitHubRefName -RefName $Target -ParameterName 'Target'
        $args.Add('--target')
        $args.Add($Target)
    }
    if ($PSBoundParameters.ContainsKey('Title')) {
        Assert-GitHubTokenText -Value $Title -ParameterName 'Title'
        $args.Add('--title')
        $args.Add($Title)
    }
    if ($PSBoundParameters.ContainsKey('Notes')) {
        if ($null -ne $Notes -and $Notes.Contains([char]0)) {
            throw [System.ArgumentException]::new("Parameter 'Notes' cannot contain null characters.", 'Notes')
        }
        $args.Add('--notes')
        $args.Add($Notes)
    }
    if ($GenerateNotes) { $args.Add('--generate-notes') }
    if ($Draft) { $args.Add('--draft') }
    if ($Prerelease) { $args.Add('--prerelease') }
    if ($VerifyTag) { $args.Add('--verify-tag') }

    $resolvedAssets = [System.Collections.Generic.List[string]]::new()
    if ($null -ne $Asset) {
        foreach ($assetPath in $Asset) {
            if ([string]::IsNullOrWhiteSpace($assetPath) -or -not (Test-Path -LiteralPath $assetPath -PathType Leaf)) {
                throw [System.IO.FileNotFoundException]::new("Release asset file not found: '$assetPath'.", $assetPath)
            }
            $fullPath = (Resolve-Path -LiteralPath $assetPath).ProviderPath
            $resolvedAssets.Add($fullPath)
            $args.Add($fullPath)
        }
    }

    $targetDesc = if ($Repository) { "$Repository@$Tag" } else { $Tag }
    if ($PSCmdlet.ShouldProcess($targetDesc, 'Create GitHub release')) {
        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        [PSCustomObject]@{
            PSTypeName   = 'Shmuelie.GitHub.Release'
            TagName      = $Tag
            Name         = if ($Title) { $Title } else { $Tag }
            IsDraft      = [bool]$Draft
            IsPrerelease = [bool]$Prerelease
            Url          = $result.StdOut.Trim()
            Assets       = $resolvedAssets.ToArray()
            Repository   = $Repository
        }
    }
}
