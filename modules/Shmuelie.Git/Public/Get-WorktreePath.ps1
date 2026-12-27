function Get-WorktreePath {
    <#
    .SYNOPSIS
    Get the file system path for a worktree by branch name.
    .DESCRIPTION
    Constructs the worktree path from the repository container and branch name.
    .PARAMETER BranchName
    The branch name to resolve to a worktree path.
    .PARAMETER Path
    Directory inside the git working tree to inspect. Defaults to the current location.
    .EXAMPLE
    Get-WorktreePath -BranchName feature/my-feature
    Returns the expected worktree path for the given branch.
    .EXAMPLE
    Get-WorktreePath -BranchName feature/my-feature -Path C:\repos\project
    Returns the expected worktree path for the repository containing the specified path.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Get-WorktreePath.html')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$BranchName,

        [Parameter(Position = 1, ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path
    )

    process {
        $repoPath = Resolve-GitRepositoryPath -Path $Path
        if (-not $repoPath) { return }

        $root = Get-RootWorktree -Path $repoPath | Select-Object -First 1
        if (-not $root) { return }

        $separator = [IO.Path]::DirectorySeparatorChar
        $rootPath = [IO.Path]::GetFullPath("$($root.Path)").TrimEnd($separator)
        $branchPath = ($root.Branch -replace '[/\\]', $separator).Trim($separator)
        $branchSuffix = "$separator$branchPath"
        $container = if ($rootPath.EndsWith($branchSuffix, [System.StringComparison]::OrdinalIgnoreCase)) {
            $rootPath.Substring(0, $rootPath.Length - $branchSuffix.Length)
        } else {
            Split-Path $rootPath -Parent
        }

        Join-Path $container $BranchName
    }
}
