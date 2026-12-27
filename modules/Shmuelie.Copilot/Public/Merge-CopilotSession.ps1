function Merge-CopilotSession {
    <#
    .SYNOPSIS
        Merges two or more Copilot CLI sessions into one resumable session.

    .DESCRIPTION
        Combines the conversation history (events.jsonl), checkpoints, and
        rewind snapshots from multiple sessions into a single new session.
        Events are interleaved in chronological order. The workspace metadata
        is taken from the most recently updated source session.

        The original sessions are preserved unless -RemoveSource is specified.

        Files, research, and rewind backup paths are checked before creating the
        destination. Differing-content files or file/directory paths abort the
        merge. Regular files at overlapping paths are allowed only when their
        SHA-256 hashes match; comparison failures abort the merge. Shared
        directories with compatible descendants are allowed. Artifact links and
        reparse points are rejected rather than traversed. No artifacts are
        automatically renamed and no references are rewritten.

        Checkpoint bodies are copied alongside the merged index. The existing
        three-column checkpoint table uses plain relative file paths; only its
        checkpoint numbers are rewritten. Missing bodies, unsupported references,
        conflicting bodies, or failed copy/read-back validation abort the merge.

        Required source reads and destination operations fail the merge even with
        -ErrorAction Continue. Source removal starts only after destination
        creation, copying, writing, repair, and read-back complete without errors.

        If destination construction fails, the source sessions are preserved and
        cleanup of the partial destination is attempted. A cleanup failure is
        reported as a warning without replacing the original terminating error.

    .PARAMETER Id
        Two or more session IDs to merge.

    .PARAMETER InputObject
        Session objects piped from Get-CopilotSession.

    .PARAMETER RemoveSource
        Remove the source sessions after a successful merge.

    .EXAMPLE
        Merge-CopilotSession -Id "abc-123", "def-456"
        Merges two sessions into a new combined session.

    .EXAMPLE
        Get-CopilotSession | Merge-CopilotSession
        Merges all sessions for the current directory.

    .EXAMPLE
        Get-CopilotSession | Merge-CopilotSession -RemoveSource
        Merges all sessions for the current directory and removes the originals.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ById', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Merge-CopilotSession.html')]
    param(
        [Parameter(ParameterSetName = 'ById', Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Id,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject,

        [switch]$RemoveSource
    )

    begin {
        $collectedSessions = [System.Collections.Generic.List[PSObject]]::new()
    }

    process {
        if ($PSCmdlet.ParameterSetName -eq 'ById') {
            foreach ($sid in $Id) {
                $s = Get-CopilotSession -Id $sid -SkipEventCount -ErrorAction Stop
                if ($null -eq $s) {
                    Write-Error "Session '$sid' not found." -ErrorAction Stop
                }
                $collectedSessions.Add($s)
            }
        } else {
            $collectedSessions.Add($InputObject)
        }
    }

    end {
        if ($collectedSessions.Count -lt 2) {
            Write-Error 'At least two sessions are required to merge.'
            return
        }

        # Validate all sessions share the same working directory
        $cwds = @($collectedSessions | Select-Object -ExpandProperty Cwd -Unique)
        if (@($cwds).Count -gt 1) {
            # On non-case-sensitive file systems, paths differing only by case are equivalent
            $normalizedCwds = @($cwds | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique)
            if (@($normalizedCwds).Count -gt 1) {
                Write-Error "Cannot merge sessions from different directories: $($cwds -join ', ')"
                return
            }
        }

        $sessionNames = $collectedSessions | ForEach-Object { "$($_.Summary) ($($_.Id.Substring(0,8)))" }
        if (-not $PSCmdlet.ShouldProcess(($sessionNames -join ' + '), 'Merge sessions')) {
            return
        }

        $activity = "Merging $($collectedSessions.Count) sessions"

        # Track destination creation and completion so a failure part-way through
        # the merge does not leave a partial session directory behind.
        $newSessionPath = $null
        $mergeSucceeded = $false
        $previousErrorActionPreference = $ErrorActionPreference

        try {
        # Fail the entire destination build on normally nonterminating errors.
        $ErrorActionPreference = 'Stop'

        Assert-CopilotMergeArtifactPaths -Session $collectedSessions -RelativeDirectory @(
            'files', 'research', (Join-Path 'rewind-snapshots' 'backups'), 'checkpoints'
        ) -ExcludeRelativeFile (Join-Path 'checkpoints' 'index.md')

        # Use the most recently updated session for workspace metadata
        $primary = $collectedSessions | Sort-Object UpdatedAt -Descending | Select-Object -First 1

        # Create new session directory
        Write-Progress -Activity $activity -Status 'Creating session directory' -PercentComplete 0 -Id 1
        $newId = [guid]::NewGuid().ToString()
        $sessionStateDir = Join-Path (Get-CopilotHome) '.copilot' 'session-state'
        $newSessionPath = Join-Path $sessionStateDir $newId
        New-Item -ItemType Directory -Path $newSessionPath -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $newSessionPath 'checkpoints') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $newSessionPath 'files') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $newSessionPath 'research') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $newSessionPath 'rewind-snapshots') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $newSessionPath 'rewind-snapshots' 'backups') -Force | Out-Null

        # Merge events.jsonl — concatenate sessions in chronological order,
        # preserving intra-session event ordering to avoid splitting tool_use/tool_result pairs.
        # (Global timestamp sorting breaks tool pairing when events share timestamps.)
        Write-Progress -Activity $activity -Status 'Merging conversation history' -PercentComplete 10 -Id 1

        # Read sort keys outside Sort-Object so read failures retain their error records.
        $sessionOrder = foreach ($s in ($collectedSessions | Sort-Object UpdatedAt)) {
            $firstEventTimestamp = $null
            $eventsFile = Join-Path $s.Path 'events.jsonl'
            if (Test-Path $eventsFile) {
                $firstLine = Get-Content $eventsFile -TotalCount 1
                if ($firstLine) {
                    $evt = $firstLine | ConvertFrom-Json
                    $firstEventTimestamp = [DateTimeOffset]::Parse($evt.timestamp)
                }
            }
            [pscustomobject]@{ Session = $s; FirstEventTimestamp = $firstEventTimestamp }
        }
        $orderedSessions = $sessionOrder | Sort-Object FirstEventTimestamp | Select-Object -ExpandProperty Session

        $newEventsFile = Join-Path $newSessionPath 'events.jsonl'
        $totalEvents = 0
        $isFirst = $true
        $sessionIdx = 0
        $mergedEventLines = [System.Collections.Generic.List[string]]::new()

        foreach ($s in $orderedSessions) {
            $eventsFile = Join-Path $s.Path 'events.jsonl'
            if (-not (Test-Path $eventsFile)) { continue }

            $sessionIdx++
            $eventPercent = 10 + [int](40 * $sessionIdx / $orderedSessions.Count)
            Write-Progress -Activity $activity -Status "Processing session $sessionIdx of $($orderedSessions.Count)" -PercentComplete $eventPercent -CurrentOperation $s.Id.Substring(0,8) -Id 1

            # Repair each session's events before merging (fix orphaned tool events, etc.)
            Write-Verbose "  Processing $($s.Id.Substring(0,8))..."
            $sessionLines = Get-Content $eventsFile
            $repairedLines = Repair-CopilotSessionEvents -EventLines $sessionLines

            foreach ($line in $repairedLines) {
                $evt = $line | ConvertFrom-Json

                if ($evt.type -eq 'session.start') {
                    if ($isFirst) {
                        $evt.data.sessionId = $newId
                        $evt.id = [guid]::NewGuid().ToString()
                        $mergedEventLines.Add(($evt | ConvertTo-Json -Depth 10 -Compress))
                        $totalEvents++
                        $isFirst = $false
                    }
                    continue
                }

                # Skip session lifecycle events from source sessions
                if ($evt.type -in @('session.shutdown', 'session.resume', 'session.error', 'session.warning',
                        'session.compaction_start', 'session.compaction_complete', 'session.truncation',
                        'session.context_changed', 'abort')) {
                    continue
                }

                $mergedEventLines.Add($line)
                $totalEvents++
            }
        }
        if ($mergedEventLines.Count -gt 0) {
            Add-Content -LiteralPath $newEventsFile -Value $mergedEventLines.ToArray() -Encoding UTF8
        }

        # Merge checkpoints/index.md
        Write-Progress -Activity $activity -Status 'Merging checkpoints' -PercentComplete 55 -Id 1
        $checkpointHeader = @(
            '# Checkpoint History'
            'Checkpoints are listed in chronological order. Checkpoint 1 is the oldest, higher numbers are more recent.'
            ''
            '| # | Title | File |'
            '|---|-------|------|'
        )
        $checkpointRows = [System.Collections.Generic.List[string]]::new()
        $checkpointReferences = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($s in ($collectedSessions | Sort-Object { $_.UpdatedAt })) {
            $checkpointDirectory = Join-Path $s.Path 'checkpoints'
            $cpFile = Join-Path $checkpointDirectory 'index.md'
            if (Test-Path -LiteralPath $cpFile) {
                if ((Get-Item -LiteralPath $cpFile -Force) -isnot [IO.FileInfo]) {
                    throw "Unsupported checkpoint index '$cpFile': expected a regular file."
                }
                $indexLines = @(Get-Content -LiteralPath $cpFile)
                $recognizedIndex = $false
                foreach ($line in $indexLines) {
                    if ($line -match '^\|\s*#\s*\|\s*Title\s*\|\s*File\s*\|\s*$') {
                        $recognizedIndex = $true
                        continue
                    }
                    if ($line -match '^\|\s*:?-+:?\s*\|\s*:?-+:?\s*\|\s*:?-+:?\s*\|\s*$') { continue }
                    if ($line -notmatch '^\s*\|') { continue }
                    if ($line -notmatch '^\|\s*\d+\s*\|[^|]*\|(?<file>[^|]+)\|\s*$') {
                        throw "Unsupported checkpoint index row in '$cpFile': expected '# | Title | File' with a plain file path."
                    }
                    $reference = $Matches['file'].Trim()
                    if ([string]::IsNullOrWhiteSpace($reference)) {
                        throw "Unsupported checkpoint index row in '$cpFile': the File path must not be empty."
                    }
                    Resolve-CopilotCheckpointBodyPath -CheckpointDirectory $checkpointDirectory -Reference $reference | Out-Null
                    $checkpointRows.Add($line)
                    [void]$checkpointReferences.Add($reference)
                    $recognizedIndex = $true
                }
                if (-not $recognizedIndex -and ($indexLines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                    throw "Unsupported checkpoint index format in '$cpFile': expected a checkpoint table."
                }
            }
            if (Test-Path -LiteralPath $checkpointDirectory) {
                Get-ChildItem -LiteralPath $checkpointDirectory -Force |
                    Where-Object Name -INE 'index.md' |
                    Copy-Item -Destination (Join-Path $newSessionPath 'checkpoints') -Recurse -Force
            }
        }
        # Renumber checkpoints
        $cpNumber = 1
        $renumbered = $checkpointRows | ForEach-Object {
            $currentNumber = $cpNumber
            $cpNumber++
            $_ -replace '^\|\s*\d+', "| $currentNumber"
        }
        $mergedCheckpointIndex = Join-Path $newSessionPath 'checkpoints' 'index.md'
        $expectedCheckpointIndex = $checkpointHeader + @($renumbered)
        $expectedCheckpointIndex | Set-Content -LiteralPath $mergedCheckpointIndex -Encoding UTF8
        if ([string]::Join("`n", @(Get-Content -LiteralPath $mergedCheckpointIndex)) -cne [string]::Join("`n", $expectedCheckpointIndex)) {
            throw "Merged checkpoint index '$mergedCheckpointIndex' failed read-back validation."
        }
        foreach ($reference in $checkpointReferences) {
            Resolve-CopilotCheckpointBodyPath -CheckpointDirectory (Join-Path $newSessionPath 'checkpoints') -Reference $reference | Out-Null
        }
        Assert-CopilotMergeArtifactPaths -Session (@($collectedSessions.ToArray()) + [pscustomobject]@{ Id = $newId; Path = $newSessionPath }) `
            -RelativeDirectory 'checkpoints' -ExcludeRelativeFile (Join-Path 'checkpoints' 'index.md') -RequireCompleteDestination

        # Merge rewind-snapshots
        Write-Progress -Activity $activity -Status 'Merging rewind snapshots' -PercentComplete 65 -Id 1
        $mergedSnapshots = [System.Collections.Generic.List[PSObject]]::new()
        foreach ($s in $collectedSessions) {
            $indexFile = Join-Path $s.Path 'rewind-snapshots' 'index.json'
            if (Test-Path $indexFile) {
                $index = Get-Content $indexFile -Raw | ConvertFrom-Json
                if ($index.snapshots) {
                    foreach ($snap in $index.snapshots) { $mergedSnapshots.Add($snap) }
                }
            }
            # Copy backup files
            $backupsDir = Join-Path $s.Path 'rewind-snapshots' 'backups'
            if (Test-Path -LiteralPath $backupsDir) {
                Get-ChildItem -LiteralPath $backupsDir -Force | Copy-Item -Destination (Join-Path $newSessionPath 'rewind-snapshots' 'backups') -Recurse -Force
            }
        }
        $mergedSnapshots = $mergedSnapshots | Sort-Object { [DateTimeOffset]::Parse($_.timestamp) }
        @{ version = 1; snapshots = @($mergedSnapshots) } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $newSessionPath 'rewind-snapshots' 'index.json') -Encoding UTF8

        # Copy files and research from all sessions
        Write-Progress -Activity $activity -Status 'Copying files and research' -PercentComplete 75 -Id 1
        foreach ($s in $collectedSessions) {
            $filesDir = Join-Path $s.Path 'files'
            if (Test-Path -LiteralPath $filesDir) {
                Get-ChildItem -LiteralPath $filesDir -Force | Copy-Item -Destination (Join-Path $newSessionPath 'files') -Recurse -Force
            }
            $researchDir = Join-Path $s.Path 'research'
            if (Test-Path -LiteralPath $researchDir) {
                Get-ChildItem -LiteralPath $researchDir -Force | Copy-Item -Destination (Join-Path $newSessionPath 'research') -Recurse -Force
            }
        }

        # Write workspace.yaml with merged summary
        Write-Progress -Activity $activity -Status 'Writing workspace metadata' -PercentComplete 85 -Id 1
        $now = [DateTimeOffset]::UtcNow.ToString('o')
        $primaryContent = Get-Content (Join-Path $primary.Path 'workspace.yaml') -Raw
        $mergedSummary = ($collectedSessions | Sort-Object UpdatedAt | ForEach-Object { $_.Name } |
            Where-Object { $_ -ne '(no summary)' } | Select-Object -Unique) -join ' + '
        if (-not $mergedSummary) { $mergedSummary = 'merged session' }

        $primaryContent = Set-CopilotWorkspaceField -Content $primaryContent -Field 'name' -Value $mergedSummary

        $workspaceYaml = Set-CopilotWorkspaceField -Content $primaryContent -Field 'id' -Value $newId
        $workspaceYaml = Set-CopilotWorkspaceField -Content $workspaceYaml -Field 'summary' -Value $mergedSummary
        $workspaceYaml = Set-CopilotWorkspaceField -Content $workspaceYaml -Field 'summary_count' -Value '0'
        $workspaceYaml = Set-CopilotWorkspaceField -Content $workspaceYaml -Field 'updated_at' -Value $now
        $workspaceYaml | Set-Content (Join-Path $newSessionPath 'workspace.yaml') -Encoding UTF8 -NoNewline

        # Write empty vscode metadata
        '{}' | Set-Content (Join-Path $newSessionPath 'vscode.metadata.json') -Encoding UTF8

        # Merge plan.md — concatenate plans from all sessions
        $plans = [System.Collections.Generic.List[string]]::new()
        foreach ($s in ($collectedSessions | Sort-Object { $_.UpdatedAt })) {
            $planFile = Join-Path $s.Path 'plan.md'
            if (Test-Path $planFile) {
                $planContent = Get-Content $planFile -Raw
                if ($planContent.Trim()) {
                    $plans.Add($planContent.Trim())
                }
            }
        }
        if ($plans.Count -gt 0) {
            ($plans -join "`n`n---`n`n") | Set-Content (Join-Path $newSessionPath 'plan.md') -Encoding UTF8
        }

        # Repair the final merged event stream (fix orphaned tool events, etc.)
        Write-Progress -Activity $activity -Status 'Repairing merged session' -PercentComplete 90 -Id 1
        Repair-CopilotSessionEvents -Path $newSessionPath -NoBackup

        $mergedSession = Get-CopilotSession -Id $newId -ErrorAction Stop
        if ($null -eq $mergedSession) {
            Write-Error "Merged session '$newId' could not be read." -ErrorAction Stop
        }

        Write-Verbose "Merged $($collectedSessions.Count) sessions into $newId"
        Write-Verbose "  Summary: $mergedSummary"
        Write-Verbose "  Events: $totalEvents"

        # The destination is fully written and repaired; only now is it safe to
        # treat the merge as successful and to remove the source sessions.
        $mergeSucceeded = $true
        $ErrorActionPreference = $previousErrorActionPreference

        # Remove source sessions if requested
        if ($RemoveSource) {
            Write-Progress -Activity $activity -Status 'Removing source sessions' -PercentComplete 95 -Id 1
            foreach ($s in $collectedSessions) {
                Write-Verbose "Removing source session: $($s.Id.Substring(0,8))..."
                Remove-Item -LiteralPath $s.Path -Recurse -Force
            }
        }

        Write-Progress -Activity $activity -Id 1 -Completed

        } finally {
            $ErrorActionPreference = $previousErrorActionPreference
            Write-Progress -Activity $activity -Id 1 -Completed

            # On any mid-merge failure, remove the partial destination so a broken
            # session is never left behind. Cleanup failures must not mask the
            # original error, so surface them as a warning instead.
            if (-not $mergeSucceeded -and $newSessionPath) {
                try {
                    if (Test-Path -LiteralPath $newSessionPath -ErrorAction Stop) {
                        Remove-Item -LiteralPath $newSessionPath -Recurse -Force -ErrorAction Stop
                    }
                } catch {
                    Write-Warning "Failed to clean up partial merged session at '$newSessionPath': $($_.Exception.Message)" -WarningAction Continue
                }
            }
        }

        # Return the new session
        if ($mergeSucceeded) {
            Invoke-CopilotPredictorCacheInvalidation
            $mergedSession
        }
    }
}
