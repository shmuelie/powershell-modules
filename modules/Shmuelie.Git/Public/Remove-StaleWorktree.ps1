function Remove-StaleWorktree {
    <#
    .SYNOPSIS
    Prune stale git worktree administrative entries.
    .DESCRIPTION
    Runs `git worktree prune --verbose` for the current repository to remove
    stale administrative entries left behind after worktree directories were
    deleted manually. Use -DryRun to report what would be pruned without making
    changes. When -WhatIf is used, the command runs git's dry-run mode so git can
    report the stale entries while preserving the repository.
    .PARAMETER DryRun
    Run `git worktree prune --dry-run --verbose` and leave stale entries in place.
    .PARAMETER Expire
    Optional value passed through to git worktree prune's --expire option.
    .EXAMPLE
    Remove-StaleWorktree
    Removes stale worktree metadata for deleted worktree directories.
    .EXAMPLE
    Remove-StaleWorktree -DryRun
    Shows the stale worktree metadata git would remove without changing it.
    .EXAMPLE
    Remove-StaleWorktree -Expire now
    Prunes stale worktree metadata using git's `--expire now` option.
    #>
    [OutputType('WorktreeMaintenanceResult')]
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Remove-StaleWorktree.html')]
    param(
        [switch]$DryRun,

        [string]$Expire
    )

    $repository = git rev-parse --show-toplevel 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $repository) {
        Write-Error 'Not in a git repository.'
        return
    }

    $effectiveDryRun = $DryRun.IsPresent
    if (-not $effectiveDryRun) {
        if (-not $PSCmdlet.ShouldProcess($repository, 'Prune stale worktree administrative entries')) {
            if (-not $WhatIfPreference) {
                return
            }
            $effectiveDryRun = $true
        }
    }

    $arguments = @('worktree', 'prune', '--verbose')
    if ($effectiveDryRun) {
        $arguments += '--dry-run'
    }
    if ($Expire) {
        $arguments += @('--expire', $Expire)
    }

    $gitResult = Invoke-GitWorktreeMaintenance -Arguments $arguments
    if ($gitResult.ExitCode -ne 0) {
        $message = if ($gitResult.Messages) { $gitResult.Messages -join [Environment]::NewLine } else { 'No output.' }
        Write-Error "git worktree prune failed (exit $($gitResult.ExitCode)): $message"
        return
    }

    [PSCustomObject]@{
        PSTypeName = 'WorktreeMaintenanceResult'
        Command    = 'prune'
        Repository = $repository
        Paths      = @()
        DryRun     = $effectiveDryRun
        Expire     = $Expire
        ExitCode   = $gitResult.ExitCode
        Messages   = $gitResult.Messages
    }
}
