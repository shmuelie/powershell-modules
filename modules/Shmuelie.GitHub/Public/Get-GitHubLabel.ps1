function Get-GitHubLabel {
    <#
    .SYNOPSIS
    List labels defined in a GitHub repository.
    .DESCRIPTION
    Wraps `gh label list --json` and returns typed `Shmuelie.GitHub.Label` objects.
    .PARAMETER Repository
    Target repository in 'owner/repo' format. Uses the current Git repository when omitted.
    .PARAMETER Search
    Optional search query matching label names or descriptions.
    .PARAMETER Limit
    Maximum number of labels to return. Defaults to 100.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubLabel -Repository octocat/Hello-World
    Lists all labels in octocat/Hello-World.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubLabel.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubLabel.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Search,

        [ValidateRange(1, 1000)]
        [int]$Limit = 100,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('label')
        $args.Add('list')
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
        if (-not [string]::IsNullOrEmpty($Search)) {
            Assert-GitHubTokenText -Value $Search -ParameterName 'Search'
            $args.Add('--search')
            $args.Add($Search)
        }
        $args.Add('--limit')
        $args.Add([string]$Limit)
        $args.Add('--json')
        $args.Add('name,description,color,isDefault,url')

        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        foreach ($item in @(ConvertFrom-GitHubJsonOutput -Json $result.StdOut)) {
            [PSCustomObject]@{
                PSTypeName  = 'Shmuelie.GitHub.Label'
                Name        = [string]$item.name
                Description = [string]$item.description
                Color       = [string]$item.color
                IsDefault   = [bool]$item.isDefault
                Url         = [string]$item.url
                Repository  = $Repository
            }
        }
    }
}
