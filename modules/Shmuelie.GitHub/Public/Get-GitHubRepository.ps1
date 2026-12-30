function Get-GitHubRepository {
    <#
    .SYNOPSIS
    Get metadata for a single GitHub repository or list repositories for an owner.
    .DESCRIPTION
    Wraps `gh repo view` (when `-Repository` is provided) and `gh repo list`
    returning typed `Shmuelie.GitHub.Repository` objects.
    .PARAMETER Repository
    Specific repository in 'owner/repo' (or 'host/owner/repo') format to view.
    .PARAMETER Owner
    User or organization login whose repositories to list. Defaults to the
    authenticated user when omitted.
    .PARAMETER Fork
    List only forked repositories.
    .PARAMETER Source
    List only non-fork repositories.
    .PARAMETER Archived
    List only archived repositories.
    .PARAMETER Visibility
    Filter listed repositories by visibility ('public', 'private', 'internal').
    .PARAMETER Limit
    Maximum number of repositories to list. Defaults to 30.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubRepository -Repository octocat/Hello-World
    Gets metadata for octocat/Hello-World.
    .EXAMPLE
    Get-GitHubRepository -Owner octocat -Limit 50
    Lists up to 50 repositories owned by octocat.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubRepository.html
    #>
    [CmdletBinding(
        DefaultParameterSetName = 'List',
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubRepository.html'
    )]
    param(
        [Parameter(Mandatory, ParameterSetName = 'View', Position = 0, ValueFromPipelineByPropertyName)]
        [Alias('NameWithOwner')]
        [string]$Repository,

        [Parameter(ParameterSetName = 'List', Position = 0)]
        [string]$Owner,

        [Parameter(ParameterSetName = 'List')]
        [switch]$Fork,

        [Parameter(ParameterSetName = 'List')]
        [switch]$Source,

        [Parameter(ParameterSetName = 'List')]
        [switch]$Archived,

        [Parameter(ParameterSetName = 'List')]
        [ValidateSet('public', 'private', 'internal')]
        [string]$Visibility,

        [Parameter(ParameterSetName = 'List')]
        [ValidateRange(1, 1000)]
        [int]$Limit = 30,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $fields = 'name,nameWithOwner,description,url,isPrivate,isArchived,isFork,defaultBranchRef,parent,visibility,updatedAt,pushedAt,stargazerCount,forkCount,primaryLanguage'
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('repo')

        if ($PSCmdlet.ParameterSetName -eq 'View') {
            Assert-GitHubRepository -Repository $Repository
            $args.Add('view')
            $args.Add($Repository)
            $args.Add('--json')
            $args.Add($fields)
        } else {
            $args.Add('list')
            if (-not [string]::IsNullOrEmpty($Owner)) {
                Assert-GitHubOwner -Owner $Owner
                $args.Add($Owner)
            }
            if ($Fork) { $args.Add('--fork') }
            if ($Source) { $args.Add('--source') }
            if ($Archived) { $args.Add('--archived') }
            if (-not [string]::IsNullOrEmpty($Visibility)) {
                $args.Add('--visibility')
                $args.Add($Visibility)
            }
            $args.Add('--limit')
            $args.Add([string]$Limit)
            $args.Add('--json')
            $args.Add($fields)
        }

        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        foreach ($item in @(ConvertFrom-GitHubJsonOutput -Json $result.StdOut)) {
            $parentName = $null
            if ($null -ne $item.parent) {
                if ($item.parent.owner -and $item.parent.owner.login -and $item.parent.name) {
                    $parentName = "$($item.parent.owner.login)/$($item.parent.name)"
                } elseif ($item.parent.nameWithOwner) {
                    $parentName = [string]$item.parent.nameWithOwner
                }
            }
            [PSCustomObject]@{
                PSTypeName      = 'Shmuelie.GitHub.Repository'
                Name            = [string]$item.name
                NameWithOwner   = [string]$item.nameWithOwner
                Description     = [string]$item.description
                Url             = [string]$item.url
                Visibility      = [string]$item.visibility
                IsPrivate       = [bool]$item.isPrivate
                IsArchived      = [bool]$item.isArchived
                IsFork          = [bool]$item.isFork
                DefaultBranch   = if ($item.defaultBranchRef) { [string]$item.defaultBranchRef.name } else { $null }
                Parent          = $parentName
                PrimaryLanguage = if ($item.primaryLanguage) { [string]$item.primaryLanguage.name } else { $null }
                StargazerCount  = [int]$item.stargazerCount
                ForkCount       = [int]$item.forkCount
                UpdatedAt       = $item.updatedAt
                PushedAt        = $item.pushedAt
            }
        }
    }
}
