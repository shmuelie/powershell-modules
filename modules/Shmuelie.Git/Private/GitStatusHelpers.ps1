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
