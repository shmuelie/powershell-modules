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

function Update-AllWorktrees {
    <#
    .SYNOPSIS
    Update every discovered repository under a standard repos root.
    .DESCRIPTION
    Discovers git repositories under a root directory using the standard
    `<root>/<org>/<repo>/<branch>` worktree layout, then updates each repository
    in parallel by importing this module in each worker runspace and invoking
    Update-Worktrees. Returns one AllWorktreesUpdateResult object per repository
    with the organization, repository name, selected path, overall status, and
    the underlying WorktreeUpdateResult objects.

    Use -ChangedOnly to emit one AllWorktreesChangedResult object per
    updated, removed, or failed worktree. Repository context is retained on
    every row. The default repository-level result objects are unchanged when
    -ChangedOnly is omitted.

    Changed-only results display as wrapping multiline details by default, with
    status and behind-count together and no empty error line. For a wide-terminal
    overview, pipe to Format-Table -View AllWorktreesChangedResult. For captured
    results, Format-List Organization,Repository,Branch,Status,BehindBy,Path,Error
    shows the full details. These are display choices; the output objects and
    update behavior do not change.

    The default root is `$env:SOURCE_REPOS` when it is set; otherwise the current
    directory is used. A missing root produces a clear non-terminating error and
    no repository is updated.
    .PARAMETER Path
    Root directory to scan. Defaults to `$env:SOURCE_REPOS`, then the current
    directory. Alias: Root.
    .PARAMETER Organization
    Organization folder filter(s). Values are wildcard matched and may be passed
    as an array or comma-separated list.
    .PARAMETER Name
    Repository name filter(s). Values are wildcard matched and may be passed as
    an array or comma-separated list.
    .PARAMETER Exclude
    Exclusion filter(s). Values are wildcard matched against organization,
    repository, and `organization/repository`, and may be passed as an array or
    comma-separated list.
    .PARAMETER ThrottleLimit
    Maximum number of repositories to update in parallel. Defaults to 4.
    .PARAMETER CheckRemote
    Forwarded to Update-Worktrees for each repository.
    .PARAMETER GitHubAccountMap
    Forwarded to Update-Worktrees for each repository.
    .PARAMETER GitHubAccountResolver
    A scriptblock that receives a remote's host and owner and returns the `gh`
    account name to use. It is invoked in the parent runspace (once per GitHub
    remote of each repository), never inside a parallel worker, because a
    scriptblock cannot cross the ForEach-Object -Parallel boundary. Its results
    are merged into a per-repository GitHubAccountMap that is forwarded to the
    worker; caller-supplied -GitHubAccountMap entries take precedence.
    .PARAMETER NoGitHubAccountResolve
    Forwarded to Update-Worktrees for each repository.
    .PARAMETER ChangedOnly
    Emit only actionable worktree rows (Updated, Removed, Failed, or
    StashFailed), flattened with organization and repository context.
    Repository-level failures and WhatIf previews are also retained.
    .EXAMPLE
    Update-AllWorktrees
    Updates every repository under `$env:SOURCE_REPOS`, or the current directory
    when that environment variable is not set.
    .EXAMPLE
    Update-AllWorktrees -Path ~/src -Organization microsoft,shmuelie -Name 'powershell-*'
    Updates matching repositories below `~/src`.
    .EXAMPLE
    Update-AllWorktrees -Exclude 'archive/*','*-old' -ThrottleLimit 8
    Updates repositories in parallel except excluded organization/repository or
    repository-name matches.
    .EXAMPLE
    Update-AllWorktrees -Path ~/src -WhatIf
    Shows which repositories would be updated without fetching or merging.
    .EXAMPLE
    Update-AllWorktrees -Organization example -ChangedOnly
    Shows multiline details for each updated, removed, or failed worktree.
    #>
    [OutputType('AllWorktreesUpdateResult', 'AllWorktreesChangedResult')]
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Alias('Root')]
        [string]$Path,

        [string[]]$Organization,

        [string[]]$Name,

        [string[]]$Exclude,

        [ValidateRange(1, 128)]
        [int]$ThrottleLimit = 4,

        [switch]$CheckRemote,

        [hashtable]$GitHubAccountMap,

        [scriptblock]$GitHubAccountResolver,

        [switch]$NoGitHubAccountResolve,

        [switch]$ChangedOnly
    )

    if (-not $Path) {
        $Path = if ($env:SOURCE_REPOS) { $env:SOURCE_REPOS } else { (Get-Location).Path }
    }

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        Write-Error "Repository root not found: $Path"
        return
    }

    $modulePath = Join-Path $PSScriptRoot 'Shmuelie.Git.psd1'
    $repositories = @(Get-UpdateAllWorktreesRepository -Root $Path -Organization $Organization -Name $Name -Exclude $Exclude)
    if ($repositories.Count -eq 0) { return }

    $whatIfResults = [System.Collections.Generic.List[object]]::new()
    $repositoriesToUpdate = [System.Collections.Generic.List[object]]::new()

    foreach ($repository in $repositories) {
        if ($PSCmdlet.ShouldProcess("$($repository.Organization)/$($repository.Repository)", 'Update all worktrees')) {
            $repositoriesToUpdate.Add($repository)
        } else {
            $whatIfResults.Add([PSCustomObject]@{
                PSTypeName      = 'AllWorktreesUpdateResult'
                Organization    = $repository.Organization
                Repository      = $repository.Repository
                Path            = $repository.Path
                Status          = 'WhatIf'
                WorktreeResults = @()
                Error           = $null
            })
        }
    }

    $whatIfResults | ConvertTo-UpdateAllWorktreesOutput -ChangedOnly:$ChangedOnly
    if ($repositoriesToUpdate.Count -eq 0) { return }

    $forwardCheckRemote = $CheckRemote.IsPresent
    $forwardGitHubAccountMap = $PSBoundParameters.ContainsKey('GitHubAccountMap')
    $forwardGitHubAccountResolver = $PSBoundParameters.ContainsKey('GitHubAccountResolver')
    $forwardNoGitHubAccountResolve = $NoGitHubAccountResolve.IsPresent
    $accountMap = $GitHubAccountMap
    $accountResolver = $GitHubAccountResolver

    # Resolve GitHub accounts in the parent runspace and bake them into a
    # per-repository, serializable GitHubAccountMap. A scriptblock cannot be
    # passed into a ForEach-Object -Parallel worker via `$using:`, so the
    # resolver must never cross that boundary; only the resulting hashtable does.
    $resolverForBuild = if ($forwardGitHubAccountResolver -and -not $forwardNoGitHubAccountResolve) { $accountResolver } else { $null }
    $baseMapForBuild = if ($forwardGitHubAccountMap) { $accountMap } else { $null }
    foreach ($repository in $repositoriesToUpdate) {
        $mapArgs = @{ RepositoryPath = $repository.Path }
        if ($baseMapForBuild) { $mapArgs.BaseMap = $baseMapForBuild }
        if ($resolverForBuild) { $mapArgs.Resolver = $resolverForBuild }
        $repositoryAccountMap = Resolve-AllWorktreesAccountMap @mapArgs
        Add-Member -InputObject $repository -NotePropertyName AccountMap -NotePropertyValue $repositoryAccountMap -Force
    }

    # Pre-discover signed-in `gh` accounts once in the parent so parallel workers
    # do not spawn `gh auth status` once per repository.
    $preloadedAccounts = if (-not $forwardNoGitHubAccountResolve) {
        @(Get-GitHubSignedInAccount | ForEach-Object {
            @{ Host = $_.Host; Account = $_.Account; Active = [bool]$_.Active }
        })
    } else { $null }

    $repositoriesToUpdate | ForEach-Object -Parallel {
        $repository = $_
        $errors = @()

        try {
            Import-Module $using:modulePath -Force -ErrorAction Stop
            if ($null -ne $using:preloadedAccounts) {
                & (Get-Module Shmuelie.Git) {
                    param($Accounts)
                    $script:PreloadedGitHubAccounts = @($Accounts | ForEach-Object {
                        [PSCustomObject]@{
                            PSTypeName = 'GitHubAccount'
                            Host       = $_.Host
                            Account    = $_.Account
                            Active     = [bool]$_.Active
                        }
                    })
                } $using:preloadedAccounts
            }

            $updateParams = @{ Path = $repository.Path }
            if ($using:forwardCheckRemote) { $updateParams.CheckRemote = $true }
            # The resolver already ran in the parent; the worker only ever
            # receives the serializable, per-repository account map it produced.
            if ($repository.AccountMap -and $repository.AccountMap.Count -gt 0) {
                $updateParams.GitHubAccountMap = $repository.AccountMap
            }
            if ($using:forwardNoGitHubAccountResolve) { $updateParams.NoGitHubAccountResolve = $true }

            $updateErrors = @()
            $worktreeResults = @(Update-Worktrees @updateParams -ErrorAction SilentlyContinue -ErrorVariable updateErrors)
            foreach ($updateError in $updateErrors) { $errors += $updateError.Exception.Message }

            $failedWorktrees = @($worktreeResults | Where-Object { $_.Status -in @('Failed', 'StashFailed') })
            foreach ($failedWorktree in $failedWorktrees) {
                $errors += "Worktree '$($failedWorktree.Branch)' reported status '$($failedWorktree.Status)'."
            }

            [PSCustomObject]@{
                PSTypeName      = 'AllWorktreesUpdateResult'
                Organization    = $repository.Organization
                Repository      = $repository.Repository
                Path            = $repository.Path
                Status          = if ($errors.Count -gt 0) { 'Failed' } else { 'Completed' }
                WorktreeResults = $worktreeResults
                Error           = if ($errors.Count -gt 0) { $errors -join [Environment]::NewLine } else { $null }
            }
        } catch {
            [PSCustomObject]@{
                PSTypeName      = 'AllWorktreesUpdateResult'
                Organization    = $repository.Organization
                Repository      = $repository.Repository
                Path            = $repository.Path
                Status          = 'Failed'
                WorktreeResults = @()
                Error           = $_.Exception.Message
            }
        }
    } -ThrottleLimit $ThrottleLimit |
        ConvertTo-UpdateAllWorktreesOutput -ChangedOnly:$ChangedOnly
}
