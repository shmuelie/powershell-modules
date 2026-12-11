function ConvertTo-NativeGitPath {
    param([AllowNull()][string]$Path)

    if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
        return $Path -replace '/', '\'
    }

    $Path
}

function Get-InProgressRebaseBranch {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$GitDir
    )

    foreach ($stateDir in @('rebase-merge', 'rebase-apply')) {
        $headNamePath = if ($GitDir) {
            [System.IO.Path]::Combine($GitDir, $stateDir, 'head-name')
        } else {
            $resolved = git -C $Path rev-parse --path-format=absolute --git-path "$stateDir/head-name" 2>$null
            if ($LASTEXITCODE -ne 0 -or -not $resolved) { continue }
            ConvertTo-NativeGitPath $resolved
        }

        if (-not [System.IO.File]::Exists($headNamePath)) { continue }
        $headName = ([System.IO.File]::ReadAllText($headNamePath)).TrimEnd("`r", "`n")
        if (-not $headName.StartsWith('refs/heads/', [System.StringComparison]::Ordinal)) { continue }

        $branchName = $headName.Substring('refs/heads/'.Length)
        $null = git check-ref-format --branch $branchName 2>$null
        if ($LASTEXITCODE -eq 0) { return $branchName }
    }
}

function Test-GitOriginConfigEnvOverride {
    if ($env:GIT_CONFIG -or $env:GIT_CONFIG_PARAMETERS) { return $true }
    $count = 0
    if ($env:GIT_CONFIG_COUNT -and [int]::TryParse($env:GIT_CONFIG_COUNT, [ref]$count) -and $count -gt 0) {
        for ($i = 0; $i -lt $count; $i++) {
            $key = [System.Environment]::GetEnvironmentVariable("GIT_CONFIG_KEY_$i")
            if (-not $key -or $key -match '^(?:remote\.origin\.|url\.|include(?:if)?\.)') {
                return $true
            }
        }
    }
    return $false
}

function Get-GitOriginUrlFast {
    param(
        [Parameter(Mandatory)][string]$TargetPath,
        [string]$GitCommonDir
    )

    # Fall back to git when config environment overrides may affect remote.origin.url.
    if ($GitCommonDir -and -not (Test-GitOriginConfigEnvOverride)) {
        $configPath = [System.IO.Path]::Combine($GitCommonDir, 'config')
        if ([System.IO.File]::Exists($configPath)) {
            $inOrigin = $false
            $originUrl = $null
            $originUrlCount = 0
            $needsGitFallback = $false

            foreach ($rawLine in [System.IO.File]::ReadLines($configPath)) {
                $line = $rawLine.Trim()
                if ($line.Length -eq 0 -or $line[0] -eq '#' -or $line[0] -eq ';') { continue }

                if ($line[0] -eq '[') {
                    if ($line -match '^\[(?:include|includeif|url)\b') {
                        $needsGitFallback = $true
                        break
                    }
                    $inOrigin = ($line -cmatch '^\[remote\s+"origin"\]\s*$')
                    continue
                }

                if ($inOrigin -and $line -match '^url\s*=\s*(.+)$') {
                    $originUrlCount++
                    if ($originUrlCount -gt 1) {
                        $needsGitFallback = $true
                        break
                    }
                    $value = $Matches[1].Trim()
                    if ($value.Length -ge 2 -and $value[0] -eq '"' -and $value[$value.Length - 1] -eq '"') {
                        $needsGitFallback = $true
                        break
                    }
                    $originUrl = $value
                }
            }

            if (-not $needsGitFallback) {
                return $originUrl
            }
        }
    }

    $remoteUrl = git -C $TargetPath remote get-url origin 2>$null
    if ($LASTEXITCODE -eq 0 -and $remoteUrl) { return "$remoteUrl" }
    return $null
}

function Get-GitStashCountFast {
    param(
        [Parameter(Mandatory)][string]$TargetPath,
        [string]$GitCommonDir
    )

    if ($GitCommonDir -and -not [System.IO.Directory]::Exists([System.IO.Path]::Combine($GitCommonDir, 'reftable'))) {
        $stashRef = [System.IO.Path]::Combine($GitCommonDir, 'refs', 'stash')
        $stashLog = [System.IO.Path]::Combine($GitCommonDir, 'logs', 'refs', 'stash')
        if (-not [System.IO.File]::Exists($stashRef) -and -not [System.IO.File]::Exists($stashLog)) {
            $packedRefs = [System.IO.Path]::Combine($GitCommonDir, 'packed-refs')
            $hasPackedStash = $false
            if ([System.IO.File]::Exists($packedRefs)) {
                foreach ($line in [System.IO.File]::ReadLines($packedRefs)) {
                    if ($line.EndsWith(' refs/stash', [System.StringComparison]::Ordinal)) {
                        $hasPackedStash = $true
                        break
                    }
                }
            }
            if (-not $hasPackedStash) {
                return 0
            }
        }
    }

    $stashOutput = git -C $TargetPath rev-list --walk-reflogs --count refs/stash 2>$null
    if ($LASTEXITCODE -eq 0 -and $stashOutput) { return [int]$stashOutput }
    return 0
}

function Get-GitStatusSummary {
    <#
    .SYNOPSIS
        Get a summary of the current git repository status.
    .DESCRIPTION
        Parses 'git status --porcelain=v1 --branch' directly to produce a typed
        GitStatusSummary object with branch, upstream, ahead/behind counts,
        index/working file change counts, conflicts, untracked count, stash count,
        any in-progress operation (rebase/merge/cherry-pick/revert/bisect),
        repo name, relative path, and a formatted status string.
        A paused rebase reports its original branch even while HEAD is detached;
        a genuinely detached worktree continues to report HEAD.

        Tracked type changes (git's T status, such as a file becoming a symlink)
        count as IndexModified or WorkingModified in the corresponding column.
        A type change in both columns contributes one modification to each.

        Self-contained — no posh-git or external module dependency. Only requires
        the git CLI.
    .PARAMETER Path
        The directory to check. Defaults to the current location.
    .EXAMPLE
        Get-GitStatusSummary
        Returns git status summary for the current directory.
    .EXAMPLE
        (Get-GitStatusSummary).StatusString
        Returns just the formatted status string like [main ≡ +1 ~2 -0 | +0 ~1 -0].
    #>
    [OutputType('GitStatusSummary')]
    [CmdletBinding()]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path
    )

    process {
        $targetPath = if ($Path) {
            (Resolve-Path -LiteralPath $Path -ErrorAction Stop | Select-Object -First 1).ProviderPath
        } else {
            (Get-Location).ProviderPath
        }

        # Single rev-parse call validates working tree and resolves git paths.
        $revParse = @(git -C $targetPath rev-parse --is-inside-work-tree --path-format=absolute --git-dir --git-common-dir --show-toplevel 2>$null)
        if ($LASTEXITCODE -ne 0 -or $revParse.Count -lt 4 -or $revParse[0] -cne 'true') {
            return [PSCustomObject]@{
                PSTypeName   = 'GitStatusSummary'
                IsGitRepo    = $false
                RepoName     = $null
                Branch       = $null
                Upstream     = $null
                WorktreePath = $null
                RelativePath = $null
                AheadBy      = 0
                BehindBy     = 0
                UpstreamGone = $false
                Operation    = $null
                IndexAdded    = 0
                IndexModified = 0
                IndexDeleted  = 0
                WorkingAdded    = 0
                WorkingModified = 0
                WorkingDeleted  = 0
                Conflicts    = 0
                Untracked    = 0
                StashCount   = 0
                HasChanges   = $false
                StatusString = $null
            }
        }

        $gitDir = ConvertTo-NativeGitPath $revParse[1]
        $gitCommonDir = ConvertTo-NativeGitPath $revParse[2]
        $toplevel = ConvertTo-NativeGitPath $revParse[3]

        # Parse git status
        $lines = git -C $targetPath status --porcelain=v1 --branch 2>$null
        $branch = $null; $upstream = $null; $ahead = 0; $behind = 0; $upstreamGone = $false
        $idxA = 0; $idxM = 0; $idxD = 0
        $wrkA = 0; $wrkM = 0; $wrkD = 0
        $untracked = 0; $conflicts = 0

        foreach ($line in $lines) {
            if ($line.StartsWith('## ')) {
                $branchLine = $line.Substring(3)
                if ($branchLine -match '^(.+?)\.\.\.(.+?)(?:\s+\[(.+)\])?$') {
                    $branch = $Matches[1]
                    $upstream = $Matches[2]
                    $trackInfo = $Matches[3]
                    if ($trackInfo) {
                        if ($trackInfo -match 'ahead (\d+)') { $ahead = [int]$Matches[1] }
                        if ($trackInfo -match 'behind (\d+)') { $behind = [int]$Matches[1] }
                        if ($trackInfo -match 'gone') { $upstreamGone = $true }
                    }
                } elseif ($branchLine -match '^No commits yet on (.+)$') {
                    # Unborn branch (empty repository): git emits
                    # '## No commits yet on <branch>' with no HEAD yet.
                    $branch = $Matches[1].Trim()
                } elseif ($branchLine -match '^(.+?)$') {
                    $branch = $branchLine.Trim()
                    if ($branch -eq 'HEAD (no branch)') { $branch = 'HEAD' }
                }
                continue
            }

            if ($line.Length -lt 2) { continue }
            $x = $line[0]
            $y = $line[1]

            # Untracked
            if ($x -eq '?' -and $y -eq '?') { $untracked++; continue }

            # Unmerged/conflicted (UU, AA, DD, AU, UA, DU, UD)
            if ($x -eq 'U' -or $y -eq 'U' -or ($x -eq 'A' -and $y -eq 'A') -or ($x -eq 'D' -and $y -eq 'D')) {
                $conflicts++; continue
            }

            # Index (staged) changes
            switch ($x) {
                'A' { $idxA++ }
                'M' { $idxM++ }
                'T' { $idxM++ }
                'R' { $idxM++ }
                'C' { $idxA++ }
                'D' { $idxD++ }
            }

            # Working tree changes
            switch ($y) {
                'M' { $wrkM++ }
                'T' { $wrkM++ }
                'D' { $wrkD++ }
                'A' { $wrkA++ }
            }
        }

        # Detect in-progress git operations via .git/ sentinel files
        $operation = if ($gitDir) {
            $rebaseMergePath = [System.IO.Path]::Combine($gitDir, 'rebase-merge')
            $rebaseApplyPath = [System.IO.Path]::Combine($gitDir, 'rebase-apply')
            if ([System.IO.Directory]::Exists($rebaseMergePath)) {
                $msgnumPath = [System.IO.Path]::Combine($rebaseMergePath, 'msgnum')
                $endPath = [System.IO.Path]::Combine($rebaseMergePath, 'end')
                $interactivePath = [System.IO.Path]::Combine($rebaseMergePath, 'interactive')
                $step = if ([System.IO.File]::Exists($msgnumPath)) { ([System.IO.File]::ReadAllText($msgnumPath)).Trim() }
                $total = if ([System.IO.File]::Exists($endPath)) { ([System.IO.File]::ReadAllText($endPath)).Trim() }
                $type = if ([System.IO.File]::Exists($interactivePath)) { 'REBASE-i' } else { 'REBASE-m' }
                if ($step -and $total) { "$type $step/$total" } else { $type }
            }
            elseif ([System.IO.Directory]::Exists($rebaseApplyPath)) {
                $nextPath = [System.IO.Path]::Combine($rebaseApplyPath, 'next')
                $lastPath = [System.IO.Path]::Combine($rebaseApplyPath, 'last')
                $rebasingPath = [System.IO.Path]::Combine($rebaseApplyPath, 'rebasing')
                $applyingPath = [System.IO.Path]::Combine($rebaseApplyPath, 'applying')
                $step = if ([System.IO.File]::Exists($nextPath)) { ([System.IO.File]::ReadAllText($nextPath)).Trim() }
                $total = if ([System.IO.File]::Exists($lastPath)) { ([System.IO.File]::ReadAllText($lastPath)).Trim() }
                $type = if ([System.IO.File]::Exists($rebasingPath)) { 'REBASE' }
                    elseif ([System.IO.File]::Exists($applyingPath)) { 'AM' }
                    else { 'AM/REBASE' }
                if ($step -and $total) { "$type $step/$total" } else { $type }
            }
            elseif ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, 'MERGE_HEAD'))) { 'MERGING' }
            elseif ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, 'REVERT_HEAD'))) { 'REVERTING' }
            elseif ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, 'CHERRY_PICK_HEAD'))) { 'CHERRY-PICKING' }
            elseif ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, 'BISECT_LOG'))) { 'BISECTING' }
        }
        if ($operation -like 'REBASE*' -and $branch -eq 'HEAD') {
            $rebaseBranch = Get-InProgressRebaseBranch -Path $targetPath -GitDir $gitDir
            if ($rebaseBranch) { $branch = $rebaseBranch }
        }

        # Repo name from remote URL or directory name
        $remoteUrl = Get-GitOriginUrlFast -TargetPath $targetPath -GitCommonDir $gitCommonDir
        $repoName = if ($remoteUrl) {
            ($remoteUrl.Substring($remoteUrl.LastIndexOf('/') + 1)) -replace '\.git$', ''
        } elseif ($toplevel) {
            Split-Path $toplevel -Leaf
        } else {
            ''
        }

        # Stash count
        $stashCount = Get-GitStashCountFast -TargetPath $targetPath -GitCommonDir $gitCommonDir

        # Relative path from worktree root
        $currentPath = $targetPath
        $relativePath = ''
        if ($toplevel -and $currentPath.StartsWith($toplevel, [System.StringComparison]::OrdinalIgnoreCase)) {
            $relativePath = $currentPath.Substring($toplevel.Length)
        }

        # Relation indicator
        $relation = if ($ahead -gt 0 -and $behind -gt 0) {
            "↓${behind} ↑${ahead}"
        } elseif ($ahead -gt 0) {
            "↑$ahead"
        } elseif ($behind -gt 0) {
            "↓$behind"
        } elseif ($upstreamGone) {
            '×'
        } elseif ($upstream) {
            '≡'
        } else {
            ''
        }

        # Build status string: [branch|OP ≡ +A ~M -D | +A ~M -D !C ?U] (S)
        $hasIndex = ($idxA + $idxM + $idxD) -gt 0
        $hasWorking = ($wrkA + $wrkM + $wrkD) -gt 0
        $hasUntracked = $untracked -gt 0
        $hasConflicts = $conflicts -gt 0

        $sb = [System.Text.StringBuilder]::new('[')
        [void]$sb.Append($branch)
        if ($operation) { [void]$sb.Append("|$operation") }
        if ($relation) { [void]$sb.Append(" $relation") }

        if ($hasIndex) {
            [void]$sb.Append(" +$idxA ~$idxM -$idxD")
        }
        if ($hasIndex -or $hasWorking) {
            [void]$sb.Append(' |')
        }
        if ($hasWorking) {
            [void]$sb.Append(" +$wrkA ~$wrkM -$wrkD")
        }
        if ($hasConflicts) {
            [void]$sb.Append(" !$conflicts")
        }
        if ($hasUntracked) {
            [void]$sb.Append(' ?')
        }

        [void]$sb.Append(']')

        [PSCustomObject]@{
            PSTypeName      = 'GitStatusSummary'
            IsGitRepo       = $true
            RepoName        = $repoName
            Branch          = $branch
            Upstream        = $upstream
            WorktreePath    = $toplevel
            RelativePath    = $relativePath
            AheadBy         = $ahead
            BehindBy        = $behind
            UpstreamGone    = $upstreamGone
            Operation       = $operation
            IndexAdded      = $idxA
            IndexModified   = $idxM
            IndexDeleted    = $idxD
            WorkingAdded    = $wrkA
            WorkingModified = $wrkM
            WorkingDeleted  = $wrkD
            Conflicts       = $conflicts
            Untracked       = $untracked
            StashCount      = $stashCount
            HasChanges      = ($hasIndex -or $hasWorking -or $hasUntracked -or $hasConflicts)
            StatusString    = $sb.ToString()
        }
    }
}
