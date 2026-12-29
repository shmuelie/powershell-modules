function Get-GitHubRelease {
    <#
    .SYNOPSIS
    Get a GitHub release by tag or list releases in a repository.
    .DESCRIPTION
    Wraps `gh release view` (when `-Tag` is specified) and `gh release list`,
    returning typed `Shmuelie.GitHub.Release` objects.
    .PARAMETER Tag
    Release tag name to view.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER ExcludeDrafts
    Exclude draft releases when listing.
    .PARAMETER ExcludePreReleases
    Exclude prereleases when listing.
    .PARAMETER Limit
    Maximum number of releases to list. Defaults to 30.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubRelease -Repository octocat/Hello-World
    Lists releases in octocat/Hello-World.
    .EXAMPLE
    Get-GitHubRelease -Tag v1.0.0 -Repository octocat/Hello-World
    Gets release metadata and assets for tag v1.0.0.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubRelease.html
    #>
    [CmdletBinding(
        DefaultParameterSetName = 'List',
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubRelease.html'
    )]
    param(
        [Parameter(Mandatory, ParameterSetName = 'View', Position = 0, ValueFromPipelineByPropertyName)]
        [Alias('TagName')]
        [string]$Tag,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [Parameter(ParameterSetName = 'List')]
        [switch]$ExcludeDrafts,

        [Parameter(ParameterSetName = 'List')]
        [switch]$ExcludePreReleases,

        [Parameter(ParameterSetName = 'List')]
        [ValidateRange(1, 1000)]
        [int]$Limit = 30,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('release')

        if ($PSCmdlet.ParameterSetName -eq 'View') {
            Assert-GitHubRefName -RefName $Tag -ParameterName 'Tag'
            $args.Add('view')
            $args.Add($Tag)
            Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
            $args.Add('--json')
            $args.Add('tagName,name,body,isDraft,isPrerelease,isImmutable,url,createdAt,publishedAt,targetCommitish,assets')
        } else {
            $args.Add('list')
            Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
            if ($ExcludeDrafts) { $args.Add('--exclude-drafts') }
            if ($ExcludePreReleases) { $args.Add('--exclude-pre-releases') }
            $args.Add('--limit')
            $args.Add([string]$Limit)
            $args.Add('--json')
            $args.Add('tagName,name,isDraft,isPrerelease,isLatest,createdAt,publishedAt')
        }

        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        foreach ($item in @(ConvertFrom-GitHubJsonOutput -Json $result.StdOut)) {
            [PSCustomObject]@{
                PSTypeName      = 'Shmuelie.GitHub.Release'
                TagName         = [string]$item.tagName
                Name            = [string]$item.name
                Body            = if ($item.PSObject.Properties['body']) { [string]$item.body } else { $null }
                IsDraft         = [bool]$item.isDraft
                IsPrerelease    = [bool]$item.isPrerelease
                IsLatest        = if ($item.PSObject.Properties['isLatest']) { [bool]$item.isLatest } else { $false }
                IsImmutable     = if ($item.PSObject.Properties['isImmutable']) { [bool]$item.isImmutable } else { $false }
                TargetCommitish = if ($item.PSObject.Properties['targetCommitish']) { [string]$item.targetCommitish } else { $null }
                Url             = if ($item.PSObject.Properties['url']) { [string]$item.url } else { $null }
                Assets          = if ($item.PSObject.Properties['assets']) { @($item.assets) } else { @() }
                Repository      = $Repository
                CreatedAt       = $item.createdAt
                PublishedAt     = $item.publishedAt
            }
        }
    }
}
