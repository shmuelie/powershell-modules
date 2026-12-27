function Rename-CopilotSession {
    <#
    .SYNOPSIS
        Changes the display name of a Copilot CLI session.

    .DESCRIPTION
        Updates the name and/or summary field in workspace.yaml for the specified
        session. Handles both the newer 'name' field (including YAML block scalars)
        and the legacy 'summary' field. If both exist, both are updated.

        The session is re-resolved by its ID through the session-state root guard
        before workspace.yaml is rewritten, so an untrusted pipeline object's Path
        is never used and an ID that escapes the session-state root is rejected.

    .PARAMETER Id
        The session ID to rename.

    .PARAMETER InputObject
        A session object piped from Get-CopilotSession.

    .PARAMETER Summary
        The new display name for the session.

    .EXAMPLE
        Rename-CopilotSession -Id "abc-123" -Name "Auth module refactor"
        # Sets the session name to "Auth module refactor".

    .EXAMPLE
        Get-CopilotSession | Where-Object Summary -eq '(no summary)' | Rename-CopilotSession -Name "Untitled session"
        # Renames all sessions with no name.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ById', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Rename-CopilotSession.html')]
    param(
        [Parameter(ParameterSetName = 'ById', Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject,

        [Parameter(Mandatory, Position = 1)]
        [ValidateNotNullOrEmpty()]
        [Alias('Name')]
        [string]$Summary
    )

    process {
        $sessionId = if ($PSCmdlet.ParameterSetName -eq 'ById') { $Id } else { $InputObject.Id }
        if ([string]::IsNullOrWhiteSpace($sessionId)) {
            Write-Error 'The pipeline input does not contain a session Id.'
            return
        }

        # Re-resolve by ID so the rewrite target is the guard-validated canonical
        # path, never a caller-supplied InputObject.Path.
        $session = Get-CopilotSession -Id $sessionId -SkipEventCount
        if ($null -eq $session) {
            Write-Error "Session '$sessionId' not found."
            return
        }

        $wsFile = Join-Path $session.Path 'workspace.yaml'
        if (-not (Test-Path -LiteralPath $wsFile -ErrorAction Stop)) {
            Write-Error "workspace.yaml not found for session $($session.Id)."
            return
        }

        if (-not $PSCmdlet.ShouldProcess("$($session.Summary) ($($session.Id.Substring(0,8)))", "Rename to '$Summary'")) {
            return
        }

        $content = Get-Content -LiteralPath $wsFile -Raw -ErrorAction Stop

        $content = Set-CopilotWorkspaceField -Content $content -Field 'name' -Value $Summary
        $content = Set-CopilotWorkspaceField -Content $content -Field 'summary' -Value $Summary

        [System.IO.File]::WriteAllText($wsFile, $content, [System.Text.UTF8Encoding]::new($false))
        Invoke-CopilotPredictorCacheInvalidation
        Write-Verbose "Renamed session $($session.Id.Substring(0,8)) to '$Summary'"

        Get-CopilotSession -Id $session.Id
    }
}
