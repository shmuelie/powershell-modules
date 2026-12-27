function Remove-Worktree {
    <#
    .SYNOPSIS
    Remove a worktree and, by default, its backing local branch.
    .DESCRIPTION
    Resolves a worktree by branch name or path and deletes its backing local
    branch only after worktree removal succeeds. Detached worktrees have no
    branch to delete. Worktree removal and branch deletion are confirmed
    separately; declining worktree removal also prevents branch deletion.

    Branch cleanup retains the existing git branch -D behavior, including
    deleting unmerged branches. Use -KeepBranch to preserve the branch and its
    commits. No remote branch is deleted. -WhatIf previews both operations
    without changing either resource. Use -Confirm:$false for unattended removal.
    .PARAMETER BranchName
    Name of the branch. The branch is resolved through `Get-Worktrees`, so
    non-standard worktree locations are supported. Detached worktrees must be
    addressed by `-Path` because their branch label is ambiguous.
    .PARAMETER Path
    The actual filesystem path of the worktree to remove. Accepts pipeline input
    by property name from `Get-Worktrees` and related objects. An existing target
    is resolved in its own repository, not the caller's. It must match a registered
    worktree root exactly. Deleted/prunable targets require caller repository context.
    .PARAMETER KeepBranch
    Remove only the worktree, preserving its backing local branch. Cannot be
    combined with an enabled -RemoveBranch switch.
    .PARAMETER RemoveBranch
    Compatibility switch: branch cleanup is now the default. Existing
    -RemoveBranch calls still work; explicitly passing -RemoveBranch:$false
    preserves the branch, as before. Prefer -KeepBranch in new scripts.
    .PARAMETER Force
    Pass a single --force to git worktree remove, allowing removal of a dirty
    worktree. Does not bypass confirmation, retry with additional force, or
    change the existing git branch -D cleanup behavior.
    .EXAMPLE
    Remove-Worktree -BranchName feature/old
    Confirms removal of the worktree and then deletion of its local branch.
    .EXAMPLE
    Remove-Worktree -BranchName feature/paused -KeepBranch
    Removes the worktree but keeps the local branch for later use.
    .EXAMPLE
    Remove-Worktree -BranchName feature/old -WhatIf
    Previews worktree removal and local branch deletion without changing either.
    .EXAMPLE
    Get-Worktrees | Where-Object Detached | Remove-Worktree -Force
    Removes detached worktrees by their real paths from pipeline input.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Path', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Remove-Worktree.html')]
    param(
        [Parameter(Mandatory, Position = 0, ParameterSetName = 'BranchName', ValueFromPipelineByPropertyName)]
        [ValidateNotNullOrEmpty()]
        [Alias('Branch')]
        [string]$BranchName,

        [Parameter(Mandatory, ParameterSetName = 'Path', ValueFromPipelineByPropertyName)]
        [ValidateNotNullOrEmpty()]
        [string]$Path,

        [switch]$RemoveBranch,
        [switch]$Force = $false,
        [switch]$KeepBranch
    )
    begin {
        if ($KeepBranch -and $RemoveBranch) {
            throw 'KeepBranch and RemoveBranch cannot both be enabled. Choose whether to keep or delete the local branch.'
        }
        $deleteBranch = -not $KeepBranch -and
            (-not $PSBoundParameters.ContainsKey('RemoveBranch') -or $RemoveBranch)
    }
    process {
        $target = if ($PSCmdlet.ParameterSetName -eq 'Path') {
            Resolve-WorktreeTarget -Path $Path
        } else {
            Resolve-WorktreeTarget -BranchName $BranchName
        }
        if (-not $target) { return }

        $worktreePath = $target.Path
        $hasBranch = -not $target.Detached -and $target.Branch -and $target.Branch -ne '(detached)'
        $worktreeRemoved = $false
        if ($PSCmdlet.ShouldProcess($worktreePath, 'Remove worktree')) {
            $removeArgs = @('worktree', 'remove')
            if ($Force) { $removeArgs += '--force' }
            $removeArgs += '--'
            $removeArgs += $worktreePath
            git -C $target.RepositoryPath @removeArgs
            $worktreeRemoved = $LASTEXITCODE -eq 0
            if ($worktreeRemoved) { Reset-WorktreePredictionCache }
            if ($RemoveBranch -and -not $hasBranch) {
                Write-Warning 'The target worktree is detached; no branch was removed.'
            } elseif ($deleteBranch -and $hasBranch -and -not $worktreeRemoved) {
                Write-Warning "Worktree removal failed; leaving branch '$($target.Branch)' in place."
            }
        }

        # Preview both stages, but never delete a branch after failed or declined removal.
        if ($deleteBranch -and $hasBranch -and ($worktreeRemoved -or $WhatIfPreference)) {
            if ($PSCmdlet.ShouldProcess($target.Branch, 'Delete local branch (allow unmerged)')) {
                git -C $target.RepositoryPath branch -D -- $target.Branch
                if ($LASTEXITCODE -eq 0) { Reset-WorktreePredictionCache }
            }
        }
    }
}
