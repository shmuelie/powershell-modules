function Select-ChangedWorktreeResult {
    <#
    .SYNOPSIS
        Select actionable worktree update results without changing their shape.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowNull()]
        [PSObject]$InputObject
    )

    process {
        if ($null -ne $InputObject -and $InputObject.Status -in @('Updated', 'Removed', 'Failed', 'StashFailed')) {
            $InputObject
        }
    }
}

function Get-GitWorktreeOperationFast {
    param([Parameter(Mandatory)][string]$WorktreePath)

    $dotGit = [System.IO.Path]::Combine($WorktreePath, '.git')
    $gitDir = $null
    if ([System.IO.Directory]::Exists($dotGit)) {
        $gitDir = $dotGit
    } elseif ([System.IO.File]::Exists($dotGit)) {
        $firstLine = [System.IO.File]::ReadLines($dotGit) | Select-Object -First 1
        if ($firstLine -and $firstLine.StartsWith('gitdir:', [System.StringComparison]::OrdinalIgnoreCase)) {
            $rawDir = ConvertTo-NativeGitPath ($firstLine.Substring('gitdir:'.Length).Trim())
            $gitDir = if ([System.IO.Path]::IsPathRooted($rawDir)) {
                $rawDir
            } else {
                [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($WorktreePath, $rawDir))
            }
        }
    }
    if (-not $gitDir -or -not [System.IO.Directory]::Exists($gitDir)) {
        return (Get-GitStatusSummary -Path $WorktreePath).Operation
    }

    $rebaseMergePath = [System.IO.Path]::Combine($gitDir, 'rebase-merge')
    $rebaseApplyPath = [System.IO.Path]::Combine($gitDir, 'rebase-apply')
    if ([System.IO.Directory]::Exists($rebaseMergePath)) {
        $msgnumPath = [System.IO.Path]::Combine($rebaseMergePath, 'msgnum')
        $endPath = [System.IO.Path]::Combine($rebaseMergePath, 'end')
        $interactivePath = [System.IO.Path]::Combine($rebaseMergePath, 'interactive')
        $step = if ([System.IO.File]::Exists($msgnumPath)) { ([System.IO.File]::ReadAllText($msgnumPath)).Trim() }
        $total = if ([System.IO.File]::Exists($endPath)) { ([System.IO.File]::ReadAllText($endPath)).Trim() }
        $type = if ([System.IO.File]::Exists($interactivePath)) { 'REBASE-i' } else { 'REBASE-m' }
        if ($step -and $total) { return "$type $step/$total" }
        return $type
    }
    if ([System.IO.Directory]::Exists($rebaseApplyPath)) {
        $nextPath = [System.IO.Path]::Combine($rebaseApplyPath, 'next')
        $lastPath = [System.IO.Path]::Combine($rebaseApplyPath, 'last')
        $rebasingPath = [System.IO.Path]::Combine($rebaseApplyPath, 'rebasing')
        $applyingPath = [System.IO.Path]::Combine($rebaseApplyPath, 'applying')
        $step = if ([System.IO.File]::Exists($nextPath)) { ([System.IO.File]::ReadAllText($nextPath)).Trim() }
        $total = if ([System.IO.File]::Exists($lastPath)) { ([System.IO.File]::ReadAllText($lastPath)).Trim() }
        $type = if ([System.IO.File]::Exists($rebasingPath)) { 'REBASE' }
            elseif ([System.IO.File]::Exists($applyingPath)) { 'AM' }
            else { 'AM/REBASE' }
        if ($step -and $total) { return "$type $step/$total" }
        return $type
    }
    if ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, 'MERGE_HEAD'))) { return 'MERGING' }
    if ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, 'REVERT_HEAD'))) { return 'REVERTING' }
    if ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, 'CHERRY_PICK_HEAD'))) { return 'CHERRY-PICKING' }
    if ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, 'BISECT_LOG'))) { return 'BISECTING' }
    return $null
}

function Restore-WorktreeUpdateStash {
    <#
    .SYNOPSIS
        Restore an update's captured stash object, removing only its verified top entry.
    #>
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [ValidatePattern('\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z')]
        [string]$ObjectId
    )

    $apply = Invoke-Git -Path $Path -SkipRepositoryValidation -Arguments @('stash', 'apply', '--', $ObjectId) -AllowNonZeroExit
    if ($null -eq $apply) { return $false }
    if ($apply.ExitCode -ne 0) {
        Write-Warning "git stash apply failed for saved stash '$ObjectId' in '$Path' (exit $($apply.ExitCode)): $($apply.Output -join [Environment]::NewLine)"
        return $false
    }

    # Apply the immutable object, not a reflog position. If another writer moved
    # the stack, keep every entry rather than dropping an unrelated newest stash.
    $head = Invoke-Git -Path $Path -SkipRepositoryValidation -Arguments @(
        'for-each-ref', '--format=%(objectname)', '--', 'refs/stash'
    ) -AllowNonZeroExit
    if ($null -eq $head) { return $false }
    if ($head.ExitCode -ne 0) {
        Write-Warning "Could not verify saved stash '$ObjectId' after applying it in '$Path' (exit $($head.ExitCode)): $($head.Output -join [Environment]::NewLine)"
        return $false
    }
    if ($head.StandardOutput.Trim() -cne $ObjectId) {
        Write-Warning "Applied saved stash '$ObjectId' in '$Path', but the stash stack changed; no stash was dropped."
        return $false
    }

    $drop = Invoke-Git -Path $Path -SkipRepositoryValidation -Arguments @('stash', 'drop', '--quiet', '--', 'stash@{0}') -AllowNonZeroExit
    if ($null -eq $drop) { return $false }
    if ($drop.ExitCode -ne 0) {
        Write-Warning "git stash drop failed for restored stash '$ObjectId' in '$Path' (exit $($drop.ExitCode)): $($drop.Output -join [Environment]::NewLine)"
        return $false
    }
    $true
}
