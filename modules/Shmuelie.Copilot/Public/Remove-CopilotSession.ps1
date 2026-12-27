function Remove-CopilotSession {
    <#
    .SYNOPSIS
        Removes one or more GitHub Copilot CLI sessions.

    .DESCRIPTION
        Deletes session-state directories by ID or by pipeline input from
        Get-CopilotSession. Supports -WhatIf and -Confirm via ShouldProcess.

        Each target is re-resolved by its ID through the session-state root guard
        before deletion, so an untrusted pipeline object's Path is never used and
        an ID that escapes the session-state root is rejected.

    .PARAMETER Id
        One or more session IDs to remove.

    .PARAMETER InputObject
        Session objects piped from Get-CopilotSession.

    .EXAMPLE
        Remove-CopilotSession -Id "abc-123"
        # Removes a single session by ID.

    .EXAMPLE
        Get-CopilotSession -All | Remove-CopilotSession
        # Removes all sessions.

    .EXAMPLE
        Get-CopilotSession | Remove-CopilotSession -WhatIf
        # Shows which sessions would be removed for the current directory.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'ById', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Remove-CopilotSession.html')]
    param(
        [Parameter(ParameterSetName = 'ById', Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Id,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject
    )

    process {
        $ids = if ($PSCmdlet.ParameterSetName -eq 'ById') {
            $Id
        } elseif ($null -ne $InputObject) {
            @($InputObject.Id)
        } else {
            @()
        }

        foreach ($sid in $ids) {
            if ([string]::IsNullOrWhiteSpace($sid)) {
                Write-Error 'The pipeline input does not contain a session Id.'
                continue
            }
            # Re-resolve by ID so the deletion target is the guard-validated
            # canonical path, never a caller-supplied InputObject.Path.
            $s = Get-CopilotSession -Id $sid -SkipEventCount
            if ($null -eq $s) {
                Write-Error "Session '$sid' not found."
                continue
            }
            if ($PSCmdlet.ShouldProcess("$($s.Summary) ($($s.Id))", 'Remove session')) {
                Remove-Item -LiteralPath $s.Path -Recurse -Force
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
