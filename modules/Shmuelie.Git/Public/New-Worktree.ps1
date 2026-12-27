function New-Worktree {
    <#
    .SYNOPSIS
    Create a new branch, check it out to a worktree and navigate to it.
    .DESCRIPTION
    Creates a new branch with a conventional prefix and checks it out to a worktree.
    The default kind is 'user', which produces user/<user>/<name>. The user
    segment comes from -UserName, GITHUB_USER, git user.email, or the OS user.
    Changes location after successful creation, like New-Repository. Use
    -NoSetLocation to keep the caller's current directory. Failed creation
    and -WhatIf never change location.
    .PARAMETER WorkName
    Name of the branch, without the kind prefix.
    .PARAMETER Kind
    The branch kind prefix. Defaults to 'user'.
    .PARAMETER UserName
    User segment for user branches. Defaults to the current Git or OS identity.
    .PARAMETER NoPrefix
    Use WorkName as the branch name verbatim, without the kind prefix
    (e.g. creating a branch named 'plain-work').
    .PARAMETER Path
    Directory inside the git working tree to create the worktree from. Defaults to the current location.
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
    New-Worktree -WorkName my-feature
    Creates branch user/<user>/my-feature in a worktree and navigates to it.
    .EXAMPLE
    New-Worktree -WorkName search-improvements -Kind feature -NoSetLocation
    Creates branch feature/search-improvements without changing the current directory.
    .EXAMPLE
    New-Worktree -WorkName 2025.04 -Kind release
    Creates branch release/2025.04 in a worktree and navigates to it.
    .EXAMPLE
    New-Worktree -WorkName plain-work -NoPrefix
    Creates a worktree for a new branch named exactly 'plain-work' and navigates to it.
    .EXAMPLE
    New-Worktree -Path C:\repos\project -WorkName my-feature -WorktreePath ../custom-feature
    Creates branch user/<user>/my-feature from the specified repository in the supplied
    worktree path and navigates there. Relative destinations are resolved from -Path.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Default', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/New-Worktree.html')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$WorkName,

        [Parameter(Position = 1)]
        [ValidateSet('user', 'feature', 'release')]
        [string]$Kind = 'user',

        [string]$UserName,

        [switch]$NoPrefix,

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

        $branchName = if ($NoPrefix) {
            $WorkName
        } else {
            switch ($Kind) {
                'user'    {
                    $branchUser = if ($UserName) { $UserName } else { Get-GitBranchUser -Path $repoPath }
                    "user/$branchUser/$WorkName"
                }
                'feature' { "feature/$WorkName" }
                'release' { "release/$WorkName" }
            }
        }
        $resolvedWorktreePath = if ($PSBoundParameters.ContainsKey('WorktreePath')) {
            $WorktreePath
        } else {
            Get-WorktreePath -BranchName $branchName -Path $repoPath
        }
        if (-not $resolvedWorktreePath) { return }

        if ($PSCmdlet.ShouldProcess($resolvedWorktreePath, "Create worktree for new branch '$branchName'")) {
            $created = Invoke-GitWorktreeAdd `
                -RepositoryPath $repoPath `
                -Arguments @('worktree', 'add', '-b', $branchName, $resolvedWorktreePath) `
                -FailureContext "new branch '$branchName' at '$resolvedWorktreePath'"
            if ($created) { Reset-WorktreePredictionCache }
            $changeLocation = -not $NoSetLocation -and
                (-not $PSBoundParameters.ContainsKey('SetLocation') -or $SetLocation)
            if ($created -and $changeLocation) {
                Set-Location -LiteralPath (Resolve-CreatedWorktreePath -Path $resolvedWorktreePath -BasePath $repoPath)
            }
        }
    }
}
