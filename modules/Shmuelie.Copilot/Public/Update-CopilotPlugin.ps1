function Update-CopilotPlugin {
    <#
    .SYNOPSIS
        Update installed Copilot CLI plugins to the latest version.
    .DESCRIPTION
        Calls 'copilot plugin update <name>' for each plugin, or
        'copilot plugin update --all' when -All is specified. Accepts pipeline
        input from Get-CopilotPlugin or explicit plugin names.

        When the update fails with EBUSY (file lock), retries once after a short
        delay and warns about running Copilot sessions that may hold locks.
    .PARAMETER InputObject
        A CopilotPlugin object from Get-CopilotPlugin.
    .PARAMETER Name
        The plugin name to update. For marketplace plugins, use the full
        'plugin@marketplace' format.
    .PARAMETER All
        Update all installed plugins using native 'copilot plugin update --all'.
        Mutually exclusive with -Name and -InputObject.
    .EXAMPLE
        Get-CopilotPlugin | Update-CopilotPlugin
        Updates all installed plugins individually.
    .EXAMPLE
        Update-CopilotPlugin -All
        Updates all installed plugins in one CLI invocation.
    .EXAMPLE
        Update-CopilotPlugin -Name my-plugin
        Updates a specific plugin by name.
    #>
    [OutputType('CopilotPluginUpdateResult')]
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Update-CopilotPlugin.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [string]$Name,

        [Parameter(ParameterSetName = 'All', Mandatory)]
        [switch]$All
    )
    process {
        $isAll = $PSCmdlet.ParameterSetName -eq 'All'
        $updateName = if ($isAll) {
            'all'
        } elseif ($PSCmdlet.ParameterSetName -eq 'ByName') {
            $Name
        } else {
            $InputObject.FullName
        }

        if (-not $isAll) {
            Assert-CopilotShimArgument -Value $updateName -ParameterName 'Name'
        }

        if ($PSCmdlet.ParameterSetName -eq 'ByObject' -and
            $InputObject.PSObject.Properties['Managed'] -and
            -not [bool]$InputObject.Managed) {
            $errorMsg = Get-CopilotUnmanagedPluginMessage -Name $updateName -Source ([string]$InputObject.Source)
            Write-Warning $errorMsg
            [PSCustomObject]@{
                PSTypeName = 'CopilotPluginUpdateResult'
                Name       = $updateName
                Success    = $false
                Error      = $errorMsg
            }
            return
        }

        $cliArgs = if ($isAll) { @('plugin', 'update', '--all') } else { @('plugin', 'update', $updateName) }
        $target = if ($isAll) { 'all plugins' } else { $updateName }
        $action = if ($isAll) { 'copilot plugin update --all' } else { 'copilot plugin update' }

        $exe = Resolve-CliExe -Name copilot
        if (-not $PSCmdlet.ShouldProcess($target, $action)) {
            return
        }

        Write-Verbose "Updating plugin: $target"
        $output = & $exe @cliArgs 2>&1
        $success = $LASTEXITCODE -eq 0
        $errorMsg = $null

        if (-not $success) {
            $errorMsg = ($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] -or $_ -match 'Failed|Error' }) -join '; '
            if (-not $errorMsg) { $errorMsg = ($output | Out-String).Trim() }

            # Retry once on EBUSY (file lock from running sessions)
            if ($errorMsg -match 'EBUSY') {
                Write-Verbose "EBUSY detected for $target — retrying in 2 seconds..."
                Start-Sleep -Seconds 2
                $output = & $exe @cliArgs 2>&1
                $success = $LASTEXITCODE -eq 0
                if (-not $success) {
                    $errorMsg = ($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] -or $_ -match 'Failed|Error' }) -join '; '
                    if (-not $errorMsg) { $errorMsg = ($output | Out-String).Trim() }
                } else {
                    $errorMsg = $null
                }
            }
        }

        if (-not $success) {
            if ($errorMsg -match 'EBUSY') {
                $sessionPids = Get-Process -Name copilot -ErrorAction SilentlyContinue |
                    Where-Object { $_.Id -ne $PID } |
                    ForEach-Object {
                        $cmdLine = (Get-CimInstance Win32_Process -Filter "ProcessId=$($_.Id)" -ErrorAction SilentlyContinue).CommandLine
                        $sessionId = if ($cmdLine -match '--resume\s+(\S+)') { $Matches[1].Substring(0, 8) } else { $null }
                        "PID $($_.Id)$(if ($sessionId) { " (session $sessionId)" })"
                    }
                $pidList = ($sessionPids | Select-Object -Unique) -join ', '
                Write-Warning "Failed to update $target — plugin directory is locked by running sessions. Close other sessions and retry. Running: $pidList"
            } else {
                Write-Warning "Failed to update plugin: $target — $errorMsg"
            }
        }
        else {
            Invoke-CopilotPredictorCacheInvalidation
        }

        [PSCustomObject]@{
            PSTypeName = 'CopilotPluginUpdateResult'
            Name       = $updateName
            Success    = $success
            Error      = $errorMsg
        }
    }
}
