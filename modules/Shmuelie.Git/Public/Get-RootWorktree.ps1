function Get-RootWorktree {
    <#
    .SYNOPSIS
    Get the root (main) worktree for the current repository.
    .DESCRIPTION
    Resolves Git's common directory from any repository subdirectory, then matches
    its parent directory against the worktree list.
    .PARAMETER Path
    Directory inside the git working tree to inspect. Defaults to the current location.
    .EXAMPLE
    Get-RootWorktree
    Returns the worktree object for the root of the repository.
    .EXAMPLE
    Get-RootWorktree -Path C:\repos\project\src
    Returns the root worktree for the repository containing the specified path.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Get-RootWorktree.html')]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path
    )

    process {
        $repoPath = Resolve-GitRepositoryPath -Path $Path
        if (-not $repoPath) { return }

        $commonDir = git -C $repoPath rev-parse --path-format=absolute --git-common-dir 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $commonDir) {
            Write-Error "Path '$repoPath' is not inside a git working tree."
            return
        }

        $rootPath = [IO.Path]::GetFullPath((Split-Path $commonDir -Parent))

        Get-Worktrees -Path $repoPath | Where-Object {
            [IO.Path]::GetFullPath("$($_.Path)").Equals($rootPath, [System.StringComparison]::OrdinalIgnoreCase)
        }
    }
}
