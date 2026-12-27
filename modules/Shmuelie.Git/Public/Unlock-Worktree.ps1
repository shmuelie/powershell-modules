using module ../Classes/WorktreeSetValuesGenerator.psm1

function Unlock-Worktree {
    <#
    .SYNOPSIS
    Unlock a git worktree by branch name.
    .DESCRIPTION
    Resolves the worktree for the supplied branch from `git worktree list --porcelain`
    and runs `git worktree unlock` against that path.
    .PARAMETER BranchName
    Name of the branch whose worktree should be unlocked.
    .EXAMPLE
    Unlock-Worktree -BranchName feature/my-work
    Unlocks the worktree for feature/my-work.
    .EXAMPLE
    Get-Worktrees | Where-Object Locked | Unlock-Worktree
    Unlocks each piped worktree by its Branch property.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Unlock-Worktree.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [ValidateNotNullOrEmpty()]
        [ValidateSet([WorktreeSetValuesGenerator])]
        [Alias('Branch')]
        [string]$BranchName
    )

    process {
        $worktree = Resolve-WorktreeByBranchName -BranchName $BranchName
        if (-not $worktree) { return }

        if ($PSCmdlet.ShouldProcess($worktree.Path, "Unlock worktree for branch '$BranchName'")) {
            $output = git worktree unlock $worktree.Path 2>&1
            if ($LASTEXITCODE -ne 0) {
                $message = ($output | Out-String).Trim()
                if (-not $message) {
                    $message = "git worktree unlock failed for branch '$BranchName' with exit code $LASTEXITCODE."
                }
                Write-Error $message
            }
        }
    }
}
