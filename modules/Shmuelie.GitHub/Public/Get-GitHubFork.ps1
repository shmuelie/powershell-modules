function Get-GitHubFork {
    <#
    .SYNOPSIS
    Discover owned GitHub forks and compare their default-branch commit OIDs against upstream parents.
    .DESCRIPTION
    Uses cursor-paginated GitHub GraphQL queries via `gh api graphql` to list
    owned forks (including private forks when querying the authenticated viewer),
    along with parent repository metadata, default branch names, archive flags,
    and commit OIDs. Output objects can be piped directly into `Sync-GitHubFork`.
    .PARAMETER Repository
    Optional wildcard pattern(s) matching either bare repository name or `owner/repo`.
    .PARAMETER Exclude
    Optional wildcard pattern(s) excluding forks matching either bare repository name or `owner/repo`.
    .PARAMETER Owner
    Optional GitHub user or organization login to inspect via `repositoryOwner(login: $owner)` instead of `viewer`.
    .PARAMETER Account
    One or more authenticated GitHub CLI account logins to query using process-scoped ephemeral tokens.
    .PARAMETER AllAccounts
    Query all authenticated GitHub CLI accounts on `-Hostname` (active account first). Mutually exclusive with `-Owner` and `-Account`.
    .PARAMETER Branch
    Optional specific branch name to compare between each fork and its upstream parent (defaults to each repository's default branch).
    .PARAMETER Hostname
    Target GitHub hostname (default: `github.com`).
    .EXAMPLE
    Get-GitHubFork
    Lists all forks owned by the active authenticated GitHub CLI account.
    .EXAMPLE
    Get-GitHubFork -AllAccounts -Exclude 'legacy-*' | Where-Object { -not $_.UpToDate }
    Discovers forks across all authenticated accounts that may need syncing.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubFork.html
    #>
    [CmdletBinding(DefaultParameterSetName = 'Default', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubFork.html')]
    [OutputType('Shmuelie.GitHub.ForkInfo')]
    param(
        [Parameter(Position = 0)]
        [Alias('Name')]
        [string[]]$Repository,

        [string[]]$Exclude,

        [Parameter(ParameterSetName = 'Default')]
        [string]$Owner,

        [Parameter(ParameterSetName = 'Default')]
        [string[]]$Account,

        [Parameter(Mandatory, ParameterSetName = 'AllAccounts')]
        [switch]$AllAccounts,

        [string]$Branch,

        [string]$Hostname = 'github.com'
    )

    Assert-GitHubHostname -Hostname $Hostname
    if (-not [string]::IsNullOrWhiteSpace($Owner)) {
        Assert-GitHubOwner -Owner $Owner
    }
    if (-not [string]::IsNullOrWhiteSpace($Branch)) {
        Assert-GitHubRefName -RefName $Branch -ParameterName 'Branch'
    }
    if ($null -ne $Repository) {
        foreach ($pattern in $Repository) {
            Assert-GitHubTokenText -Value $pattern -ParameterName 'Repository' -DisallowLeadingDash
        }
    }
    if ($null -ne $Exclude) {
        foreach ($pattern in $Exclude) {
            Assert-GitHubTokenText -Value $pattern -ParameterName 'Exclude' -DisallowLeadingDash
        }
    }

    $targets = Resolve-GitHubForkAccountTargets -Account $Account -AllAccounts:$AllAccounts -Hostname $Hostname
    foreach ($target in $targets) {
        $forks = Get-GitHubForkGraphQLItems `
            -Owner $Owner `
            -Account $target.Login `
            -UseExplicitToken:([bool]$target.UseExplicitToken) `
            -Branch $Branch `
            -Hostname $Hostname

        foreach ($fork in $forks) {
            if (Test-GitHubForkFilterMatch -Repository $fork.Repository -Name $fork.Name -Include $Repository -Exclude $Exclude) {
                $fork
            }
        }
    }
}
