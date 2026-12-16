function Expand-UpdateAllWorktreesPattern {
    <#
    .SYNOPSIS
        Expand string-array wildcard arguments that may contain comma-separated values.
    #>
    [CmdletBinding()]
    param([string[]]$Pattern)

    foreach ($entry in $Pattern) {
        foreach ($part in ($entry -split ',')) {
            $trimmed = $part.Trim()
            if ($trimmed) { $trimmed }
        }
    }
}

function Test-UpdateAllWorktreesPattern {
    <#
    .SYNOPSIS
        Test whether any wildcard pattern matches any candidate value.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Candidate,
        [string[]]$Pattern
    )

    if (-not $Pattern -or $Pattern.Count -eq 0) { return $true }

    foreach ($candidateValue in $Candidate) {
        foreach ($patternValue in $Pattern) {
            if ($candidateValue -like $patternValue) { return $true }
        }
    }

    $false
}

function Get-UpdateAllWorktreesRepository {
    <#
    .SYNOPSIS
        Discover git working trees below a repository root and group them by org/repo.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [string[]]$Organization,
        [string[]]$Name,
        [string[]]$Exclude
    )

    $resolvedRoot = (Resolve-Path -LiteralPath $Root -ErrorAction Stop).ProviderPath
    $pending = [System.Collections.Generic.Stack[string]]::new()
    $pending.Push($resolvedRoot)
    $repositories = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)

    while ($pending.Count -gt 0) {
        $directory = $pending.Pop()
        $gitPath = [System.IO.Path]::Combine($directory, '.git')

        if ([System.IO.Directory]::Exists($gitPath) -or [System.IO.File]::Exists($gitPath)) {
            $relativePath = [System.IO.Path]::GetRelativePath($resolvedRoot, $directory)
            $segments = if ($relativePath -eq '.') {
                @()
            } else {
                @($relativePath -split "[/\\]+" | Where-Object { $_ })
            }

            if ($segments.Count -ge 2) {
                $org = $segments[0]
                $repo = $segments[1]
            } elseif ($segments.Count -eq 1) {
                $org = [System.IO.Path]::GetFileName($resolvedRoot)
                $repo = $segments[0]
            } else {
                $org = [System.IO.Path]::GetFileName([System.IO.Path]::GetDirectoryName($directory))
                $repo = [System.IO.Path]::GetFileName($directory)
            }

            $key = "$org/$repo"
            if (-not $repositories.ContainsKey($key)) {
                $repositories[$key] = [PSCustomObject]@{
                    PSTypeName   = 'AllWorktreesRepository'
                    Organization = $org
                    Repository   = $repo
                    Path         = $directory
                }
            }

            continue
        }

        try {
            foreach ($child in [System.IO.Directory]::EnumerateDirectories($directory)) {
                if ([System.IO.Path]::GetFileName($child) -eq '.git') { continue }
                $pending.Push($child)
            }
        } catch [System.UnauthorizedAccessException], [System.IO.IOException] {
            continue
        }
    }

    $orgPatterns = @(Expand-UpdateAllWorktreesPattern $Organization)
    $namePatterns = @(Expand-UpdateAllWorktreesPattern $Name)
    $excludePatterns = @(Expand-UpdateAllWorktreesPattern $Exclude)

    $repositories.Values |
        Where-Object { Test-UpdateAllWorktreesPattern -Candidate @($_.Organization) -Pattern $orgPatterns } |
        Where-Object { Test-UpdateAllWorktreesPattern -Candidate @($_.Repository) -Pattern $namePatterns } |
        Where-Object {
            $excludePatterns.Count -eq 0 -or
                -not (Test-UpdateAllWorktreesPattern -Candidate @($_.Organization, $_.Repository, "$($_.Organization)/$($_.Repository)") -Pattern $excludePatterns)
        } |
        Sort-Object Organization, Repository
}

function ConvertTo-UpdateAllWorktreesOutput {
    <#
    .SYNOPSIS
        Convert repository-level update results to the requested output shape.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject,

        [switch]$ChangedOnly
    )

    process {
        if (-not $ChangedOnly) {
            $InputObject
            return
        }

        # Keep WhatIf previews visible even though no worktree operation ran.
        if ($InputObject.Status -eq 'WhatIf') {
            [PSCustomObject]@{
                PSTypeName   = 'AllWorktreesChangedResult'
                Organization = $InputObject.Organization
                Repository   = $InputObject.Repository
                Branch       = ''
                Status       = 'WhatIf'
                BehindBy     = 0
                Path         = $InputObject.Path
                Error        = $null
            }
            return
        }

        $matchingWorktrees = @(
            $InputObject.WorktreeResults | Select-ChangedWorktreeResult
        )

        foreach ($worktree in $matchingWorktrees) {
            [PSCustomObject]@{
                PSTypeName   = 'AllWorktreesChangedResult'
                Organization = $InputObject.Organization
                Repository   = $InputObject.Repository
                Branch       = $worktree.Branch
                Status       = $worktree.Status
                BehindBy     = $worktree.BehindBy
                Path         = $worktree.Path
                Error        = if ($worktree.Status -in @('Failed', 'StashFailed')) {
                    $InputObject.Error
                } else {
                    $null
                }
            }
        }

        # A worker can fail before Update-Worktrees returns a failed worktree
        # row (even if another worktree was updated). Surface that repository
        # failure unless a flattened failure row already represents it.
        $hasWorktreeFailure = @(
            $matchingWorktrees |
                Where-Object { $_.Status -in @('Failed', 'StashFailed') }
        ).Count -gt 0
        if ($InputObject.Status -eq 'Failed' -and -not $hasWorktreeFailure) {
            [PSCustomObject]@{
                PSTypeName   = 'AllWorktreesChangedResult'
                Organization = $InputObject.Organization
                Repository   = $InputObject.Repository
                Branch       = ''
                Status       = 'Failed'
                BehindBy     = 0
                Path         = $InputObject.Path
                Error        = $InputObject.Error
            }
        }
    }
}

function Resolve-AllWorktreesAccountMap {
    <#
    .SYNOPSIS
        Build a per-repository GitHubAccountMap in the parent runspace.
    .DESCRIPTION
        A scriptblock cannot be passed into a ForEach-Object -Parallel worker via
        `$using:` (PowerShell rejects it), so the -GitHubAccountResolver scriptblock
        must never cross that boundary. This resolves each of a repository's GitHub
        remotes to a `gh` account by invoking the caller's resolver here, in the
        parent, and returns a serializable hashtable ("host/owner" -> account) that
        a worker can forward to Update-Worktrees as -GitHubAccountMap.

        Caller-supplied map entries override resolver-derived ones, preserving the
        map-before-resolver precedence Sync-GitRemote applies. The worker still runs
        Sync-GitRemote's reactive multi-account fallback for remotes the map does not
        cover, so parallel account awareness is unchanged apart from the resolver now
        running in the parent.
    #>
    [OutputType([hashtable])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [hashtable]$BaseMap,
        [scriptblock]$Resolver
    )

    $merged = @{}

    if ($Resolver) {
        foreach ($remoteName in @(git -C $RepositoryPath remote 2>$null)) {
            if (-not $remoteName) { continue }
            $url = git -C $RepositoryPath remote get-url $remoteName 2>$null
            if (-not $url) { continue }
            $info = Get-GitHubRemoteInfo -Url "$url"
            if (-not $info) { continue }

            try {
                $account = "$(& $Resolver $info.Host $info.Owner)".Trim()
            } catch {
                Write-Error "GitHubAccountResolver failed for '$($info.Host)/$($info.Owner)' in '$RepositoryPath': $($_.Exception.Message)"
                continue
            }
            if ($account) { $merged["$($info.Host)/$($info.Owner)"] = $account }
        }
    }

    # Caller-supplied map wins over resolver-derived entries.
    if ($BaseMap) {
        foreach ($key in $BaseMap.Keys) { $merged[$key] = $BaseMap[$key] }
    }

    $merged
}
