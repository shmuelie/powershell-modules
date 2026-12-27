function Get-RepositoryName {
    <#
    .SYNOPSIS
    Get the name of the current git repository.
    .DESCRIPTION
    Extracts the repository name from the origin remote URL, stripping any trailing .git suffix.
    .PARAMETER Path
    Directory inside the git working tree to inspect. Defaults to the current location.
    .EXAMPLE
    Get-RepositoryName
    Returns the repository name, e.g. 'MyRepo'.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Get-RepositoryName.html')]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path
    )

    process {
        $repoPath = Resolve-GitRepositoryPath -Path $Path
        if (-not $repoPath) { return }

        git -C $repoPath remote get-url origin | ForEach-Object {
            $_.SubString($_.LastIndexOf('/') + 1) -replace '\.git$',''
        }
    }
}
