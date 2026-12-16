function Assert-CopilotMergeArtifactPaths {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Session,
        [Parameter(Mandatory)][string[]]$RelativeDirectory,
        [string[]]$ExcludeRelativeFile = @(),
        # The last session is the destination for complete read-back validation.
        [switch]$RequireCompleteDestination
    )

    # Compare overlapping paths consistently, including case-only variants.
    $seen = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in $ExcludeRelativeFile) { [void]$excluded.Add(($file -split '[\\/]' -join [IO.Path]::DirectorySeparatorChar)) }
    if ($RequireCompleteDestination -and $Session.Count -lt 2) {
        throw 'Complete artifact validation requires source sessions followed by the destination session.'
    }
    $destinationPaths = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $sessionNumber = 0
    foreach ($source in $Session) {
        $sessionNumber++
        $sessionRoot = Get-Item -LiteralPath $source.Path -Force -ErrorAction Stop
        if ($sessionRoot.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Cannot inspect merge artifacts for session '$($source.Id)': '$($sessionRoot.FullName)' is a reparse point."
        }
        if (-not $sessionRoot.PSIsContainer) {
            throw "Cannot inspect merge artifacts for session '$($source.Id)': the session path is not a directory."
        }

        foreach ($directory in $RelativeDirectory) {
            $parts = $directory -split '[\\/]'
            if ([IO.Path]::IsPathRooted($directory) -or '' -in $parts -or '.' -in $parts -or '..' -in $parts) {
                throw "Invalid relative artifact directory '$directory'."
            }
            $root = $sessionRoot
            foreach ($part in $parts) {
                $path = Join-Path $root.FullName $part
                if (-not (Test-Path -LiteralPath $path -ErrorAction Stop)) {
                    $root = $null
                    break
                }
                $root = Get-Item -LiteralPath $path -Force -ErrorAction Stop
                if ($root.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    throw "Cannot inspect merge artifact '$($root.FullName)': it is a reparse point."
                }
                if (-not $root.PSIsContainer) {
                    throw "Cannot inspect merge artifact directory '$($root.FullName)': it is not a directory."
                }
            }
            if ($null -eq $root) { continue }

            $pending = [System.Collections.Generic.Stack[string]]::new()
            $pending.Push($root.FullName)
            while ($pending.Count -gt 0) {
                # Inspect links before descending; recursive enumeration may follow junctions.
                foreach ($entry in (Get-ChildItem -LiteralPath $pending.Pop() -Force -ErrorAction Stop)) {
                    if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                        throw "Cannot inspect merge artifact '$($entry.FullName)': it is a reparse point."
                    }
                    $relativePath = [IO.Path]::GetRelativePath($sessionRoot.FullName, $entry.FullName)
                    if (-not $entry.PSIsContainer -and $excluded.Contains($relativePath)) { continue }
                    if ($RequireCompleteDestination -and $sessionNumber -eq $Session.Count) {
                        [void]$destinationPaths.Add($relativePath)
                    }
                    if ($seen.ContainsKey($relativePath)) {
                        $previous = $seen[$relativePath]
                        $compatible = $previous.Directory -and $entry.PSIsContainer
                        if (-not $previous.Directory -and -not $entry.PSIsContainer) {
                            $hashes = @(
                                foreach ($filePath in @($previous.Path, $entry.FullName)) {
                                    $file = Get-Item -LiteralPath $filePath -Force -ErrorAction Stop
                                    if ($file -isnot [IO.FileInfo] -or $file.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                                        throw "Cannot compare merge artifact '$filePath': it is not a regular file."
                                    }
                                    $hash = @(Get-FileHash -LiteralPath $filePath -Algorithm SHA256 -ErrorAction Stop)
                                    if ($hash.Count -ne 1 -or $hash[0].Algorithm -ne 'SHA256' -or
                                        $hash[0].Hash -isnot [string] -or $hash[0].Hash -notmatch '^[0-9a-fA-F]{64}$') {
                                        throw "Cannot compare merge artifact '$filePath': SHA-256 hashing did not return a valid result."
                                    }
                                    $hash[0].Hash
                                }
                            )
                            $compatible = $hashes[0] -eq $hashes[1]
                        }
                        if (-not $compatible) {
                            throw "Merge artifact path conflict '$relativePath' between session '$($previous.SessionId)' ('$($previous.Path)') and session '$($source.Id)' ('$($entry.FullName)')."
                        }
                    } else {
                        $seen.Add($relativePath, [pscustomobject]@{
                            Directory = $entry.PSIsContainer
                            SessionId = $source.Id
                            Path = $entry.FullName
                        })
                    }
                    if ($entry.PSIsContainer) { $pending.Push($entry.FullName) }
                }
            }
        }
    }
    if ($RequireCompleteDestination) {
        foreach ($relativePath in $seen.Keys) {
            if (-not $destinationPaths.Contains($relativePath)) {
                throw "Merged artifact '$relativePath' is missing from destination session '$($Session[-1].Id)'."
            }
        }
    }
}

function Resolve-CopilotCheckpointBodyPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CheckpointDirectory,
        [Parameter(Mandatory)][string]$Reference
    )

    $parts = $Reference -split '[\\/]'
    if ([IO.Path]::IsPathRooted($Reference) -or $Reference.Contains(':') -or
        '' -in $parts -or '.' -in $parts -or '..' -in $parts -or
        ($parts | Where-Object { $_.EndsWith('.') -or $_.EndsWith(' ') }) -or
        $Reference -match '^\[.*\]\(.*\)$' -or
        ($parts.Count -eq 1 -and $parts[0] -ieq 'index.md')) {
        throw "Unsupported checkpoint body reference '$Reference': use a plain relative path beneath the checkpoints directory, not the merged index."
    }

    $item = Get-Item -LiteralPath $CheckpointDirectory -Force -ErrorAction Stop
    if (-not $item.PSIsContainer -or $item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Unsupported checkpoint directory '$CheckpointDirectory'."
    }
    foreach ($part in $parts) {
        if (-not $item.PSIsContainer) { throw "Unsupported checkpoint body reference '$Reference': a parent path is not a directory." }
        $path = Join-Path $item.FullName $part
        if (-not (Test-Path -LiteralPath $path -ErrorAction Stop)) {
            throw "Checkpoint body '$Reference' was not found beneath '$CheckpointDirectory'."
        }
        $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Unsupported checkpoint body reference '$Reference': '$path' is a reparse point."
        }
    }
    if ($item -isnot [IO.FileInfo]) { throw "Checkpoint body '$Reference' is not a regular file." }
    $item.FullName
}

function Save-CopilotSessionEventsBackup {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path)

    $ErrorActionPreference = 'Stop'
    $backupPath = "$Path.bak"
    $temporaryPath = "$backupPath.$([guid]::NewGuid().ToString('N')).tmp"
    $primaryError = $null
    try {
        Copy-Item -LiteralPath $Path -Destination $temporaryPath -ErrorAction Stop
        [IO.File]::Move($temporaryPath, $backupPath, $true)
    } catch {
        $primaryError = $_
        throw
    } finally {
        try {
            if (Test-Path -LiteralPath $temporaryPath) {
                Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction Stop
            }
        } catch {
            if ($null -eq $primaryError) { throw }
            $primaryError.Exception.Data['BackupCleanupError'] = $_
            Write-Error -ErrorRecord $_ -ErrorAction Continue
        }
    }
}
