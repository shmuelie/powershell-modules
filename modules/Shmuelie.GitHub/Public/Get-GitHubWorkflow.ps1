function Get-GitHubWorkflow {
    <#
    .SYNOPSIS
    List GitHub Actions workflows in a repository.
    .DESCRIPTION
    Wraps `gh workflow list --json` and returns typed `Shmuelie.GitHub.Workflow`
    objects.
    .PARAMETER All
    Include disabled workflows.
    .PARAMETER Repository
    Target repository in 'owner/repo' format.
    .PARAMETER Account
    Optional authenticated `gh` account login to use via a process-scoped token.
    .PARAMETER Hostname
    Optional GitHub hostname override.
    .EXAMPLE
    Get-GitHubWorkflow -Repository octocat/Hello-World
    Lists active GitHub Actions workflows in octocat/Hello-World.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubWorkflow.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubWorkflow.html')]
    param(
        [switch]$All,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Repository,

        [string]$Account,
        [string]$Hostname
    )

    process {
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('workflow')
        $args.Add('list')
        Add-GitHubRepositoryArgument -Arguments $args -Repository $Repository
        if ($All) { $args.Add('--all') }
        $args.Add('--json')
        $args.Add('id,name,path,state')

        $result = Invoke-GitHubCli -Arguments $args.ToArray() -Account $Account -Hostname $Hostname
        foreach ($item in @(ConvertFrom-GitHubJsonOutput -Json $result.StdOut)) {
            [PSCustomObject]@{
                PSTypeName = 'Shmuelie.GitHub.Workflow'
                Id         = [long]$item.id
                Name       = [string]$item.name
                Path       = [string]$item.path
                State      = [string]$item.state
                Repository = $Repository
            }
        }
    }
}
