function Get-CurrentWorktree {
    <#
    .SYNOPSIS
    Get the worktree that contains the current directory.
    .DESCRIPTION
    Returns the worktree whose path is equal to or a parent of the current working directory.
    .PARAMETER Path
    Directory inside the git working tree to inspect. Defaults to the current location.
    .EXAMPLE
    Get-CurrentWorktree
    Returns the worktree object for the current location.
    .EXAMPLE
    Get-CurrentWorktree -Path C:\repos\project\src
    Returns the worktree object containing the specified path.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Get-CurrentWorktree.html')]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path
    )

    process {
        $currentPath = Resolve-GitRepositoryPath -Path $Path
        if (-not $currentPath) { return }

        Get-Worktrees -Path $currentPath | Where-Object {
            Test-PathContains -ReferencePath $_.Path -CandidatePath $currentPath
        }
    }
}
