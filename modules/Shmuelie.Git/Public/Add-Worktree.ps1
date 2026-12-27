function Add-Worktree {
    <#
    .SYNOPSIS
    Check out an existing branch to a worktree and navigate to it.
    .DESCRIPTION
    Checks out an existing branch to a worktree and changes location after
    successful creation, like New-Repository. Use -NoSetLocation to keep the
    caller's current directory. Failed creation and -WhatIf never change location.
    .PARAMETER BranchName
    Name of the branch.
    .PARAMETER Path
    Directory inside the git working tree to add the worktree from. Defaults to the current location.
    Branch completion uses this repository, including RepositoryPath/RepoPath aliases.
    Completion does not evaluate path expressions or change the caller's directory.
    .PARAMETER WorktreePath
    Optional destination path for the new worktree. When omitted, the path is
    derived from the repository container and branch name.
    .PARAMETER SetLocation
    Temporary compatibility switch. -SetLocation still navigates to the new
    worktree; -SetLocation:$false preserves the current directory. Prefer omitting
    this switch to navigate, or use -NoSetLocation to stay. Cannot be combined
    with -NoSetLocation, even when either switch is explicitly false.
    .PARAMETER NoSetLocation
    Do not change to the created worktree. Cannot be combined with -SetLocation.
    .EXAMPLE
    Add-Worktree -BranchName feature/my-feature
    Checks out the existing branch to a new worktree and navigates to it.
    .EXAMPLE
    Add-Worktree -BranchName feature/my-feature -NoSetLocation
    Checks out the existing branch without changing the current directory.
    .EXAMPLE
    Add-Worktree -Path C:\repos\project -BranchName feature/my-feature -WorktreePath ../custom-feature
    Checks out the existing branch from the specified repository to the supplied
    worktree path and navigates there. Relative destinations are resolved from -Path.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Default', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Add-Worktree.html')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$BranchName,

        [Parameter(ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path,

        [ValidateNotNullOrEmpty()]
        [string]$WorktreePath,

        [Parameter(ParameterSetName = 'SetLocation')]
        [switch]$SetLocation,

        [Parameter(ParameterSetName = 'Default')]
        [switch]$NoSetLocation
    )
    process {
        $repoPath = Resolve-GitRepositoryPath -Path $Path
        if (-not $repoPath) { return }

        $resolvedWorktreePath = if ($PSBoundParameters.ContainsKey('WorktreePath')) {
            $WorktreePath
        } else {
            Get-WorktreePath -BranchName $BranchName -Path $repoPath
        }
        if (-not $resolvedWorktreePath) { return }

        if ($PSCmdlet.ShouldProcess($resolvedWorktreePath, "Add worktree for branch '$BranchName'")) {
            $created = Invoke-GitWorktreeAdd `
                -RepositoryPath $repoPath `
                -Arguments @('worktree', 'add', $resolvedWorktreePath, $BranchName) `
                -FailureContext "branch '$BranchName' at '$resolvedWorktreePath'"
            if ($created) { Reset-WorktreePredictionCache }
            $changeLocation = -not $NoSetLocation -and
                (-not $PSBoundParameters.ContainsKey('SetLocation') -or $SetLocation)
            if ($created -and $changeLocation) {
                Set-Location -LiteralPath (Resolve-CreatedWorktreePath -Path $resolvedWorktreePath -BasePath $repoPath)
            }
        }
    }
}
