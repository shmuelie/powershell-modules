function Compress-CopilotSession {
    <#
    .SYNOPSIS
        Compacts an oversized Copilot CLI session by keeping only recent conversations.

    .DESCRIPTION
        Reduces the size of a session's events.jsonl by keeping only the last N
        user/assistant conversation exchanges. This fixes sessions that have grown
        too large to resume (typically >5 MB or 1000+ events).

        The original events.jsonl is backed up to events.jsonl.bak unless -NoBackup
        is specified. Raw event lines are preserved byte-for-byte to avoid
        re-serialization issues.

        Also cleans up rewind-snapshots that reference deleted events.

    .PARAMETER Id
        Session ID to compact.

    .PARAMETER InputObject
        A session object from Get-CopilotSession.

    .PARAMETER Keep
        Number of recent user/assistant conversation exchanges to keep. Defaults to 5.

    .PARAMETER NoBackup
        Skip creating a .bak backup before overwriting.
        Otherwise, backup failure stops before rewriting events or pruning snapshots.

    .EXAMPLE
        Compress-CopilotSession -Id "abc-123"
        # Compacts the session to the last 5 conversations.

    .EXAMPLE
        Compress-CopilotSession -Id "abc-123" -Keep 10
        # Keeps the last 10 conversations.

    .EXAMPLE
        Get-CopilotSession | Where-Object EventSize -gt 5MB | Compress-CopilotSession
        # Compacts all oversized sessions for the current directory.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Compress-CopilotSession.html')]
    param(
        [Parameter(ParameterSetName = 'ById', Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$Keep = 5,

        [switch]$NoBackup
    )

    process {
        $session = if ($PSCmdlet.ParameterSetName -eq 'ById') {
            Get-CopilotSession -Id $Id -SkipEventCount
        } else {
            $InputObject
        }

        if ($null -eq $session) {
            Write-Error "Session not found."
            return
        }

        $eventsFile = Join-Path $session.Path 'events.jsonl'
        if (-not (Test-Path $eventsFile)) {
            Write-Warning "No events.jsonl found for session $($session.Id.Substring(0,8))."
            return
        }

        $lines = Get-Content -LiteralPath $eventsFile
        $originalCount = $lines.Count
        $originalSize = (Get-Item $eventsFile).Length

        if (-not $PSCmdlet.ShouldProcess(
            "$($session.Summary) ($($session.Id.Substring(0,8))) — $originalCount events, $([math]::Round($originalSize / 1MB, 1)) MB",
            "Compact to last $Keep conversations")) {
            return
        }

        # Single-pass: parse each line once, collecting type, id, and user.message indices
        $userIndices = [System.Collections.Generic.List[int]]::new()
        $sessionStartIndex = -1
        $eventIds = New-Object 'string[]' $lines.Count

        for ($i = 0; $i -lt $lines.Count; $i++) {
            $json = $lines[$i] | ConvertFrom-Json
            $eventIds[$i] = $json.id
            switch ($json.type) {
                'user.message'  { $userIndices.Add($i) }
                'session.start' { $sessionStartIndex = $i }
            }
        }

        if ($userIndices.Count -le $Keep) {
            Write-Verbose "Session has only $($userIndices.Count) conversations, no compaction needed."
            return
        }

        # Keep session.start + everything from the Nth-to-last user message onward
        $cutIndex = $userIndices[$userIndices.Count - $Keep]
        $output = [System.Collections.Generic.List[string]]::new()
        $keptEventIds = [System.Collections.Generic.HashSet[string]]::new()

        # Preserve the session.start event
        if ($sessionStartIndex -ge 0) {
            $output.Add($lines[$sessionStartIndex])
            if ($eventIds[$sessionStartIndex]) { [void]$keptEventIds.Add($eventIds[$sessionStartIndex]) }
        }

        # Add all events from the cut point onward (skip duplicate session.start)
        for ($i = $cutIndex; $i -lt $lines.Count; $i++) {
            if ($i -eq $sessionStartIndex) { continue }
            $output.Add($lines[$i])
            if ($eventIds[$i]) { [void]$keptEventIds.Add($eventIds[$i]) }
        }

        # Back up and write
        if (-not $NoBackup) {
            Save-CopilotSessionEventsBackup -Path $eventsFile -ErrorAction Stop
        }
        $content = $output -join "`r`n"
        [System.IO.File]::WriteAllText($eventsFile, "$content`r`n", [System.Text.UTF8Encoding]::new($false))

        # Clean up rewind-snapshots referencing deleted events
        $snapshotIndex = Join-Path $session.Path 'rewind-snapshots' 'index.json'
        if (Test-Path $snapshotIndex) {
            $index = Get-Content $snapshotIndex -Raw | ConvertFrom-Json
            if ($index.snapshots) {
                # Keep only snapshots whose eventId is still in the output
                $filtered = @($index.snapshots | Where-Object {
                    -not $_.eventId -or $keptEventIds.Contains($_.eventId)
                })
                @{ version = 1; snapshots = $filtered } |
                    ConvertTo-Json -Depth 5 |
                    Set-Content $snapshotIndex -Encoding UTF8
            }
        }

        # Repair the compacted session to fix any orphaned tool events
        Repair-CopilotSessionEvents -Path $session.Path -NoBackup
        Invoke-CopilotPredictorCacheInvalidation

        $newSize = (Get-Item $eventsFile).Length
        Write-Verbose "Compacted $($session.Id.Substring(0,8)): $originalCount -> $($output.Count) events, $([math]::Round($originalSize / 1MB, 1)) MB -> $([math]::Round($newSize / 1MB, 1)) MB"
        Write-Information "Session compacted: kept last $Keep conversations ($($output.Count) events)." -InformationAction Continue
    }
}
