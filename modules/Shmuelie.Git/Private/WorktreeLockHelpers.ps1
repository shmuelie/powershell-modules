function Resolve-WorktreeByBranchName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$BranchName
    )

    $worktree = Get-Worktrees | Where-Object Branch -eq $BranchName | Select-Object -First 1
    if (-not $worktree) {
        Write-Error "No worktree found for branch '$BranchName'."
        return
    }

    $worktree
}
