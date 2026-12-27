function Get-Worktrees {
    <#
    .SYNOPSIS
    Get all worktrees for the current repository.
    .DESCRIPTION
    Parses the output of 'git worktree list --porcelain' and returns objects
    with Path, Commit, and Branch properties, plus the remaining porcelain
    state: Bare, Detached, Locked/LockReason, and Prunable/PrunableReason. The
    boolean state fields are always present (defaulting to $false) and the
    reason fields default to an empty string. During a rebase, Branch identifies
    the branch being rebased even when Git temporarily detaches HEAD; Detached
    still reflects Git's actual HEAD state.
    .PARAMETER Path
    Directory inside the git working tree to inspect. Defaults to the current location.
    .EXAMPLE
    Get-Worktrees
    Returns all worktrees for the current repository.
    .EXAMPLE
    Get-Worktrees -Path C:\repos\project
    Returns all worktrees for the repository containing the specified path.
    .EXAMPLE
    Get-Worktrees | Where-Object Prunable
    Returns worktrees whose working directory is gone and can be pruned.
    #>
    [OutputType('Worktree')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Get-Worktrees.html')]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path
    )

    process {
        $candidate = if ($Path) { $Path } else { (Get-Location).ProviderPath }
        $resolved = Resolve-Path -LiteralPath $candidate -ErrorAction Ignore | Select-Object -First 1
        if (-not $resolved) {
            Write-Error "Git repository path not found: '$candidate'."
            return
        }
        $repoPath = $resolved.ProviderPath
        if ($resolved.Provider.Name -ne 'FileSystem' -or -not [System.IO.Directory]::Exists($repoPath)) {
            Write-Error "Git repository path must be a FileSystem directory: '$candidate'."
            return
        }

        $lines = git -C $repoPath worktree list --porcelain 2>$null
        if ($LASTEXITCODE -ne 0) {
            $null = Resolve-GitRepositoryPath -Path $repoPath -AllowBare
            return
        }
        $newEntry = {
            @{
                PSTypeName     = 'Worktree'
                Bare           = $false
                Detached       = $false
                Locked         = $false
                LockReason     = ''
                Prunable       = $false
                PrunableReason = ''
            }
        }
        $entry = & $newEntry
        foreach ($line in $lines) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                if ($entry.ContainsKey('Path')) {
                    if ($entry['Detached'] -and -not $entry['Prunable'] -and -not $entry['Bare']) {
                        $rebaseBranch = Get-InProgressRebaseBranch -Path $entry['Path']
                        if ($rebaseBranch) { $entry['Branch'] = $rebaseBranch }
                    }
                    [PSCustomObject]$entry
                    $entry = & $newEntry
                }
                continue
            }
            if ($line.StartsWith('worktree ')) {
                $rawPath = $line.Substring('worktree '.Length)
                $nativePath = ConvertTo-NativeGitPath $rawPath
                # git lists worktrees whose directory was deleted manually; keep the
                # git-reported path when it no longer resolves rather than storing $null.
                $entry['Path'] = if ([System.IO.Directory]::Exists($nativePath)) {
                    [System.IO.Path]::GetFullPath($nativePath)
                } else {
                    $resolvedWorktree = Resolve-Path -LiteralPath $rawPath -ErrorAction SilentlyContinue
                    if ($resolvedWorktree) { $resolvedWorktree.Path } else { $rawPath }
                }
            } elseif ($line.StartsWith('HEAD ')) {
                $entry['Commit'] = $line.Substring('HEAD '.Length)
            } elseif ($line.StartsWith('branch refs/heads/')) {
                $entry['Branch'] = $line.Substring('branch refs/heads/'.Length)
            } elseif ($line -eq 'detached') {
                $entry['Branch'] = '(detached)'
                $entry['Detached'] = $true
            } elseif ($line -eq 'bare') {
                $entry['Bare'] = $true
            } elseif ($line -eq 'locked' -or $line.StartsWith('locked ')) {
                $entry['Locked'] = $true
                if ($line.Length -gt 'locked '.Length) {
                    $entry['LockReason'] = $line.Substring('locked '.Length).Trim()
                }
            } elseif ($line -eq 'prunable' -or $line.StartsWith('prunable ')) {
                $entry['Prunable'] = $true
                if ($line.Length -gt 'prunable '.Length) {
                    $entry['PrunableReason'] = $line.Substring('prunable '.Length).Trim()
                }
            }
        }
        # Emit the last entry
        if ($entry.ContainsKey('Path')) {
            if ($entry['Detached'] -and -not $entry['Prunable'] -and -not $entry['Bare']) {
                $rebaseBranch = Get-InProgressRebaseBranch -Path $entry['Path']
                if ($rebaseBranch) { $entry['Branch'] = $rebaseBranch }
            }
            [PSCustomObject]$entry
        }
    }
}
