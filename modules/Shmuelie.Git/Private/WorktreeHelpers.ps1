function Resolve-GitRepositoryPath {
    <#
    .SYNOPSIS
    Resolve and validate a path inside a git working tree.
    .PARAMETER AllowNonRepository
    Validate only that the literal path is an existing FileSystem directory.
    Use for operations that do not require repository context.
    #>
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path,

        [switch]$AllowBare,

        [switch]$AllowNonRepository,

        [hashtable]$Environment
    )

    $candidate = if ($Path) { $Path } else { (Get-Location).ProviderPath }
    $resolved = Resolve-Path -LiteralPath $candidate -ErrorAction Ignore | Select-Object -First 1
    if (-not $resolved) {
        Write-Error "Git repository path not found: '$candidate'."
        return
    }
    $providerPath = $resolved.ProviderPath

    if ($resolved.Provider.Name -ne 'FileSystem' -or -not (Test-Path -LiteralPath $providerPath -PathType Container)) {
        Write-Error "Git repository path must be a FileSystem directory: '$candidate'."
        return
    }

    if ($AllowNonRepository) { return $providerPath }

    if ($AllowBare) {
        $probe = Invoke-GitProcess -Arguments @('-C', $providerPath, 'rev-parse', '--is-inside-work-tree', '--is-bare-repository') -Environment $Environment
        $probeLines = if ($probe.ExitCode -eq 0) { @($probe.StandardOutput -split '\r?\n' | Where-Object { $_ }) } else { @() }
        if ($probeLines.Count -ge 2 -and ($probeLines[0] -ceq 'true' -or $probeLines[1] -ceq 'true')) {
            return $providerPath
        }
        Write-Error "Path '$providerPath' is not inside a git working tree."
        return
    }

    $inside = Invoke-GitProcess -Arguments @('-C', $providerPath, 'rev-parse', '--is-inside-work-tree') -Environment $Environment
    if ($inside.ExitCode -ne 0 -or $inside.StandardOutput.Trim() -ne 'true') {
        Write-Error "Path '$providerPath' is not inside a git working tree."
        return
    }

    $providerPath
}

function Test-PathContains {
    <#
    .SYNOPSIS
    Test if a reference path contains a candidate path.
    .DESCRIPTION
    Returns true if the candidate path is equal to or a child of the reference path.
    .PARAMETER ReferencePath
    The parent path to test against.
    .PARAMETER CandidatePath
    The path to check.
    .EXAMPLE
    Test-PathContains -ReferencePath 'C:\repos' -CandidatePath 'C:\repos\project'
    Returns $true because the candidate is a child of the reference.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ReferencePath,
        [Parameter(Mandatory)]
        [string]$CandidatePath
    )

    $separator = [IO.Path]::DirectorySeparatorChar
    $normalizedRef = ([IO.Path]::GetFullPath($ReferencePath)).TrimEnd($separator)
    $normalizedCand = [IO.Path]::GetFullPath($CandidatePath)
    $normalizedCand.Equals($normalizedRef, [System.StringComparison]::OrdinalIgnoreCase) -or
        $normalizedCand.StartsWith("$normalizedRef$separator", [System.StringComparison]::OrdinalIgnoreCase)
}

function Invoke-GitWorktreeAdd {
    <#
    .SYNOPSIS
    Run git worktree add and surface git's error output.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments,

        [Parameter(Mandatory)]
        [string]$FailureContext,

        [string]$RepositoryPath
    )

    $result = Invoke-Git -Path $RepositoryPath -Arguments $Arguments -AllowNonZeroExit
    if (-not $result) { return $false }
    $output = $result.Output
    $exitCode = $result.ExitCode
    if ($exitCode -eq 0) {
        return $true
    }

    $message = ($output | ForEach-Object { $_.ToString() } | Where-Object { $_ }) -join [Environment]::NewLine
    if (-not $message) {
        $message = 'No output.'
    }

    Write-Error "git worktree add failed for $FailureContext (exit $exitCode): $message"
    $false
}

function Resolve-CreatedWorktreePath {
    <#
    .SYNOPSIS
    Resolve a newly-created worktree path for Set-Location.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [string]$BasePath
    )

    $candidate = if ($BasePath -and -not [IO.Path]::IsPathRooted($Path)) { Join-Path $BasePath $Path } else { $Path }
    $resolved = Resolve-Path -LiteralPath $candidate -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($resolved) {
        return $resolved.ProviderPath
    }

    [IO.Path]::GetFullPath($candidate)
}

function Get-GitBranchUser {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path
    )

    $repoPath = Resolve-GitRepositoryPath -Path $Path
    if (-not $repoPath) { return }

    $candidate = $env:GITHUB_USER
    if (-not $candidate) {
        $email = git -C $repoPath config --get user.email 2>$null
        if ($email -match '^([^@]+)@') {
            $candidate = $Matches[1]
        }
    }
    if (-not $candidate) {
        $candidate = $env:USERNAME ?? $env:USER
    }

    $candidate = ($candidate -replace '[^A-Za-z0-9._-]', '-').Trim('-')
    if (-not $candidate) {
        throw 'Could not determine a branch user name. Set GITHUB_USER or configure git user.email.'
    }
    $candidate
}

function ConvertTo-ComparableWorktreePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $resolved = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue | Select-Object -First 1
    $fullPath = if ($resolved) {
        $resolved.ProviderPath
    } else {
        [IO.Path]::GetFullPath($Path)
    }

    $root = [IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.Length -le $root.Length) {
        return $fullPath
    }

    $fullPath.TrimEnd([char[]]@([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar))
}

function Test-WorktreePathEquals {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Left,

        [Parameter(Mandatory)]
        [string]$Right
    )

    $comparison = if ([IO.Path]::DirectorySeparatorChar -eq '\') {
        [System.StringComparison]::OrdinalIgnoreCase
    } else {
        [System.StringComparison]::Ordinal
    }

    (ConvertTo-ComparableWorktreePath -Path $Left).Equals((ConvertTo-ComparableWorktreePath -Path $Right), $comparison)
}

function Resolve-WorktreeTarget {
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'BranchName')]
        [string]$BranchName,

        [Parameter(Mandatory, ParameterSetName = 'Path')]
        [string]$Path
    )

    $repositoryPath = $null
    if ($PSCmdlet.ParameterSetName -eq 'Path') {
        $provider = $null
        $drive = $null
        $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path, [ref]$provider, [ref]$drive)
        if ($provider.Name -ne 'FileSystem') {
            Write-Error 'Worktree path must be a FileSystem path.'
            return
        }
        if (Test-Path -LiteralPath $Path) {
            $repositoryPath = Resolve-GitRepositoryPath -Path $Path -AllowBare
            if (-not $repositoryPath) { return }
        }
        # A deleted/prunable worktree cannot identify its repository. Retain
        # exact-path lookup in the caller's repository for that existing workflow.
    }
    $worktrees = @(Get-Worktrees -Path $repositoryPath)
    if ($worktrees.Count -eq 0) { return }
    # The first porcelain entry is the main worktree (or bare repository).
    # It remains usable after moving/removing the linked target.
    $repositoryPath = $worktrees[0].Path
    if ($PSCmdlet.ParameterSetName -eq 'Path') {
        $matches = @($worktrees | Where-Object { Test-WorktreePathEquals -Left $_.Path -Right $Path })
        if ($matches.Count -eq 0) {
            Write-Error "No worktree was found at path '$Path'."
            return
        }
        if ($matches.Count -gt 1) {
            Write-Error "More than one worktree matched path '$Path'."
            return
        }
        return $matches[0] | Add-Member -NotePropertyName RepositoryPath -NotePropertyValue $repositoryPath -PassThru
    }

    $matches = @($worktrees | Where-Object Branch -eq $BranchName)
    if ($matches.Count -eq 0) {
        Write-Error "No worktree was found for branch '$BranchName'."
        return
    }
    if ($BranchName -eq '(detached)' -or ($matches | Where-Object Detached)) {
        Write-Error "Detached worktrees cannot be addressed by branch name because '(detached)' is ambiguous. Use -Path instead."
        return
    }
    if ($matches.Count -gt 1) {
        Write-Error "More than one worktree matched branch '$BranchName'. Use -Path instead."
        return
    }

    $matches[0] | Add-Member -NotePropertyName RepositoryPath -NotePropertyValue $repositoryPath -PassThru
}
