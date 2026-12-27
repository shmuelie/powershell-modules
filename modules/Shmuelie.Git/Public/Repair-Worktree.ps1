function Repair-Worktree {
    <#
    .SYNOPSIS
    Repair git worktree links after a repository or worktree move.
    .DESCRIPTION
    Runs `git worktree repair` for the current repository. Pass one or more
    -Path values to forward them to git as worktree paths to repair, matching
    git's `git worktree repair <paths...>` form.
    .PARAMETER Path
    Optional worktree path values to pass to `git worktree repair`.
    .EXAMPLE
    Repair-Worktree
    Repairs worktree links for the current repository.
    .EXAMPLE
    Repair-Worktree -Path ..\moved-worktree
    Repairs the links for a moved worktree directory.
    #>
    [OutputType('WorktreeMaintenanceResult')]
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Repair-Worktree.html')]
    param(
        [Parameter(ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$Path
    )

    begin {
        $paths = [System.Collections.Generic.List[string]]::new()
    }

    process {
        foreach ($item in $Path) {
            if ($item) {
                $paths.Add($item)
            }
        }
    }

    end {
        $repository = git rev-parse --show-toplevel 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $repository) {
            Write-Error 'Not in a git repository.'
            return
        }

        $target = if ($paths.Count -gt 0) { $paths -join ', ' } else { $repository }
        if (-not $PSCmdlet.ShouldProcess($target, 'Repair git worktree links')) {
            return
        }

        $arguments = @('worktree', 'repair')
        $arguments += $paths.ToArray()

        $gitResult = Invoke-GitWorktreeMaintenance -Arguments $arguments
        if ($gitResult.ExitCode -ne 0) {
            $message = if ($gitResult.Messages) { $gitResult.Messages -join [Environment]::NewLine } else { 'No output.' }
            Write-Error "git worktree repair failed (exit $($gitResult.ExitCode)): $message"
            return
        }

        [PSCustomObject]@{
            PSTypeName = 'WorktreeMaintenanceResult'
            Command    = 'repair'
            Repository = $repository
            Paths      = [string[]]$paths.ToArray()
            DryRun     = $false
            Expire     = $null
            ExitCode   = $gitResult.ExitCode
            Messages   = $gitResult.Messages
        }
    }
}
