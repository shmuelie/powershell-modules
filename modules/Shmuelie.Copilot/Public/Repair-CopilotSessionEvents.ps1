function Repair-CopilotSessionEvents {
    <#
    .SYNOPSIS
        Sanitizes a Copilot session's events.jsonl to fix tool event ordering issues.

    .DESCRIPTION
        Fixes common corruption patterns in events.jsonl that prevent session resume:

        1. Relocates orphaned tool events (execution_complete/start that appear
           before their assistant.message) to after their corresponding request.
        2. Synthesizes missing tool completion events for tool_use blocks that
           have no matching tool_result anywhere in the file.
        3. Removes session.error and session.warning events that pollute the conversation history.
        4. Removes malformed events from previous bad repairs (empty id fields,
           model set to 'unknown').
        5. Validates the final tool_use/tool_result pairing.

        Malformed events are removed before relocation. Only retained valid
        completions suppress synthesis; valid events keep their original raw lines.

        These issues typically arise from race conditions in the event logger
        where tool completions are recorded before the assistant message that
        requested them, or from context window truncation that splits
        tool_use/tool_result pairs.

    .PARAMETER EventLines
        Raw string array of events.jsonl lines to sanitize. When provided, the
        function operates on this array and returns the sanitized lines instead
        of reading/writing files.

    .PARAMETER Path
        Path to the session directory. If specified, reads and overwrites
        events.jsonl in place (creating a .bak backup first).

    .PARAMETER Id
        Session ID. Resolved to the session directory automatically.

    .PARAMETER InputObject
        A session object from Get-CopilotSession.

    .PARAMETER NoBackup
        Skip creating a .bak backup before overwriting.
        Otherwise, backup failure stops before rewriting events.

    .EXAMPLE
        Repair-CopilotSessionEvents -Id "fb52be08-2f0a-42e1-95cd-bd137f0ad769"
        # Repairs the session's events.jsonl in place.

    .EXAMPLE
        Get-CopilotSession | Repair-CopilotSessionEvents
        # Repairs all sessions for the current directory.

    .EXAMPLE
        $fixed = Repair-CopilotSessionEvents -EventLines (Get-Content events.jsonl)
        # Returns sanitized lines without writing to disk.
    #>
    [CmdletBinding(DefaultParameterSetName = 'ByEventLines', SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Repair-CopilotSessionEvents.html')]
    param(
        [Parameter(ParameterSetName = 'ByEventLines', Mandatory, Position = 0)]
        [string[]]$EventLines,

        [Parameter(ParameterSetName = 'ByPath', Mandatory)]
        [ValidateScript({ Test-Path $_ -PathType Container })]
        [string]$Path,

        [Parameter(ParameterSetName = 'ById', Mandatory)]
        [string]$Id,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject,

        [switch]$NoBackup
    )

    process {
        # Resolve input to an array of raw event lines
        $eventsFile = $null
        switch ($PSCmdlet.ParameterSetName) {
            'ByEventLines' { $lines = $EventLines }
            'ByPath' {
                $eventsFile = Join-Path $Path 'events.jsonl'
                $lines = Get-Content -LiteralPath $eventsFile
            }
            'ById' {
                $s = Get-CopilotSession -Id $Id -SkipEventCount
                if ($null -eq $s) { Write-Error "Session '$Id' not found."; return }
                $eventsFile = Join-Path $s.Path 'events.jsonl'
                $lines = Get-Content -LiteralPath $eventsFile
            }
            'ByObject' {
                $eventsFile = Join-Path $InputObject.Path 'events.jsonl'
                $lines = Get-Content -LiteralPath $eventsFile
            }
        }

        if (-not $lines -or $lines.Count -eq 0) {
            Write-Warning 'No events to repair.'
            return $lines
        }

        # Filter before indexing so relocation cannot reintroduce rejected events.
        $removedErrors = 0
        $removedMalformed = 0
        $parsed = @(for ($i = 0; $i -lt $lines.Count; $i++) {
            $json = $lines[$i] | ConvertFrom-Json
            $isSessionError = $json.type -in @('session.error', 'session.warning')
            $isMalformed = $json.id -eq '' -or
                ($json.type -eq 'tool.execution_complete' -and $json.data.model -eq 'unknown')
            if ($isSessionError) { $removedErrors++ }
            if ($isMalformed) { $removedMalformed++ }
            if ($isSessionError -or $isMalformed) { continue }

            $toolReqs = if ($json.type -eq 'assistant.message' -and $json.data.toolRequests) {
                @($json.data.toolRequests | ForEach-Object { $_.toolCallId })
            } else { @() }
            [PSCustomObject]@{
                Idx          = $i
                Type         = $json.type
                ToolCallId   = $json.data.toolCallId
                ToolRequests = $toolReqs
                Raw          = $lines[$i]
                Json         = $json
            }
        })

        # Build global map: toolCallId -> index of the assistant.message that requested it
        $requestMap = @{}
        for ($i = 0; $i -lt $parsed.Count; $i++) {
            if ($parsed[$i].Type -eq 'assistant.message') {
                foreach ($tid in $parsed[$i].ToolRequests) {
                    $requestMap[$tid] = $i
                }
            }
        }

        # Build maps of all execution_complete and execution_start indices per toolCallId
        $completeMap = @{} # toolCallId -> List[int]
        $startMap    = @{}
        for ($i = 0; $i -lt $parsed.Count; $i++) {
            $ev = $parsed[$i]
            if ($ev.Type -eq 'tool.execution_complete' -and $ev.ToolCallId) {
                if (-not $completeMap[$ev.ToolCallId]) { $completeMap[$ev.ToolCallId] = [System.Collections.Generic.List[int]]::new() }
                $completeMap[$ev.ToolCallId].Add($i)
            }
            if ($ev.Type -eq 'tool.execution_start' -and $ev.ToolCallId) {
                if (-not $startMap[$ev.ToolCallId]) { $startMap[$ev.ToolCallId] = [System.Collections.Generic.List[int]]::new() }
                $startMap[$ev.ToolCallId].Add($i)
            }
        }

        # Identify tool events that appear BEFORE their assistant.message (orphaned)
        $relocate = [System.Collections.Generic.HashSet[int]]::new()
        foreach ($tid in $requestMap.Keys) {
            $reqIdx = $requestMap[$tid]
            if ($completeMap[$tid]) {
                foreach ($ci in $completeMap[$tid]) {
                    if ($ci -lt $reqIdx) { [void]$relocate.Add($ci) }
                }
            }
            if ($startMap[$tid]) {
                foreach ($si in $startMap[$tid]) {
                    if ($si -lt $reqIdx) { [void]$relocate.Add($si) }
                }
            }
        }

        # Build output from retained events, relocating tool events after their assistant.message.
        $output = [System.Collections.Generic.List[string]]::new()
        $outputEvents = [System.Collections.Generic.List[PSObject]]::new()
        for ($i = 0; $i -lt $parsed.Count; $i++) {
            $ev = $parsed[$i]

            # Skip orphaned events (will be re-inserted after their request)
            if ($relocate.Contains($i)) { continue }

            $output.Add($ev.Raw)
            $outputEvents.Add($ev)

            # After an assistant.message, re-insert any relocated tool events for its tools
            if ($ev.Type -eq 'assistant.message' -and $ev.ToolRequests.Count -gt 0) {
                foreach ($tid in $ev.ToolRequests) {
                    if ($startMap[$tid]) {
                        foreach ($si in $startMap[$tid]) {
                            if ($relocate.Contains($si)) {
                                $output.Add($parsed[$si].Raw)
                                $outputEvents.Add($parsed[$si])
                            }
                        }
                    }
                    if ($completeMap[$tid]) {
                        foreach ($ci in $completeMap[$tid]) {
                            if ($relocate.Contains($ci)) {
                                $output.Add($parsed[$ci].Raw)
                                $outputEvents.Add($parsed[$ci])
                            }
                        }
                    }
                }
            }
        }

        # Synthesize missing tool completions (tool_use with no execution_complete anywhere)
        # Inspect retained parsed objects without re-running ConvertFrom-Json.
        $finalRequestMap = @{} # toolCallId -> output index of assistant.message
        $finalCompleteSet = [System.Collections.Generic.HashSet[string]]::new()
        for ($i = 0; $i -lt $outputEvents.Count; $i++) {
            $ev = $outputEvents[$i]
            if ($ev.Type -eq 'assistant.message' -and $ev.ToolRequests.Count -gt 0) {
                foreach ($tid in $ev.ToolRequests) {
                    $finalRequestMap[$tid] = $i
                }
            }
            if ($ev.Type -eq 'tool.execution_complete' -and $ev.ToolCallId) {
                [void]$finalCompleteSet.Add($ev.ToolCallId)
            }
        }

        # Find tool IDs with no completion and synthesize them
        $missingTids = $finalRequestMap.Keys | Where-Object { -not $finalCompleteSet.Contains($_) }
        if ($missingTids) {
            # Group missing TIDs by their assistant.message and find the turn_end after each
            $insertions = [System.Collections.Generic.List[PSObject]]::new()
            foreach ($tid in $missingTids) {
                $assistIdx = $finalRequestMap[$tid]
                $assistJson = $outputEvents[$assistIdx].Json
                $interactionId = $assistJson.data.interactionId
                $model = if ($assistJson.data.model -and $assistJson.data.model -ne 'unknown') { $assistJson.data.model } else { 'claude-sonnet-4' }

                # Find the turn_end after this assistant.message
                for ($j = $assistIdx + 1; $j -lt $outputEvents.Count; $j++) {
                    $ej = $outputEvents[$j]
                    if ($ej.Type -eq 'assistant.turn_end') {
                        $synth = @{
                            type = 'tool.execution_complete'
                            id = [guid]::NewGuid().ToString()
                            timestamp = $ej.Json.timestamp
                            data = @{
                                toolCallId    = $tid
                                model         = $model
                                interactionId = $interactionId
                                success       = $true
                                result        = @{ content = '[Session repair: tool execution data unavailable]' }
                            }
                        }
                        $insertions.Add([PSCustomObject]@{
                            InsertBefore = $j
                            Json         = ($synth | ConvertTo-Json -Depth 5 -Compress)
                        })
                        break
                    }
                }
            }

            # Insert in reverse order so indices remain valid
            $insertions | Sort-Object InsertBefore -Descending | ForEach-Object {
                $output.Insert($_.InsertBefore, $_.Json)
            }
        }

        # Report stats
        $stats = @{
            Relocated  = $relocate.Count
            Removed    = $removedErrors + $removedMalformed
            Synthesized = @($missingTids).Count
        }
        $total = $stats.Relocated + $stats.Removed + $stats.Synthesized
        if ($total -gt 0) {
            Write-Verbose "Repaired: relocated $($stats.Relocated) orphaned tool events, removed $($stats.Removed) error/malformed events, synthesized $($stats.Synthesized) missing completions"
        }

        # Write back to file or return lines
        if ($eventsFile) {
            if (-not $PSCmdlet.ShouldProcess($eventsFile, "Overwrite with $($output.Count) repaired events")) {
                return
            }
            if (-not $NoBackup) {
                Save-CopilotSessionEventsBackup -Path $eventsFile -ErrorAction Stop
            }
            $content = $output -join "`r`n"
            [System.IO.File]::WriteAllText($eventsFile, "$content`r`n", [System.Text.UTF8Encoding]::new($false))
            Invoke-CopilotPredictorCacheInvalidation
            Write-Verbose "Wrote $($output.Count) events (was $($lines.Count))"
        } else {
            return [string[]]$output
        }
    }
}
