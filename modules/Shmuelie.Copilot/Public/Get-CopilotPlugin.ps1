function Get-CopilotPlugin {
    <#
    .SYNOPSIS
        List installed Copilot CLI plugins.
    .DESCRIPTION
        Uses 'copilot plugin list --json' when available and falls back to the
        legacy text list on older CLIs. Returns typed CopilotPlugin objects with
        Name, FullName, Marketplace, Version, Enabled, Source, InstalledFrom,
        and Managed properties.
        Native failures write a PowerShell error with the exit code and diagnostics
        and emit no plugins. Use -ErrorAction Stop to terminate on failure.
        A successful empty list emits no plugins and no error. Invalid JSON or
        schema failures also write a PowerShell error and emit no plugins.
    .PARAMETER Name
        Filter by plugin name. Supports wildcards.
    .EXAMPLE
        Get-CopilotPlugin
        Lists all installed plugins.
    .EXAMPLE
        Get-CopilotPlugin dotnet*
        Lists plugins whose name starts with 'dotnet'.
    .EXAMPLE
        Get-CopilotPlugin | Where-Object Marketplace
        Lists only marketplace-sourced plugins.
    #>
    [OutputType('CopilotPlugin')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotPlugin.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*'
    )
    $jsonResult = Invoke-CopilotCliCapture -Arguments @('plugin', 'list', '--json')
    $plugins = if ($jsonResult.ExitCode -is [int] -and $jsonResult.ExitCode -eq 0) {
        try {
            @(ConvertFrom-CopilotPluginJsonOutput -Output $jsonResult.Output)
        } catch {
            $jsonText = ($jsonResult.Output | ForEach-Object { "$_" }) -join [Environment]::NewLine
            $message = "copilot plugin list --json returned an invalid result. $($_.Exception.Message)"
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message, $_.Exception),
                'CopilotDiscoveryInvalidResult',
                [System.Management.Automation.ErrorCategory]::InvalidData,
                $jsonText)
            $PSCmdlet.WriteError($errorRecord)
            return
        }
    } elseif (Test-CopilotPluginListJsonUnsupported -Result $jsonResult) {
        @(ConvertFrom-CopilotPluginTextOutput -Output (Invoke-CopilotDiscovery -Arguments @('plugin', 'list')))
    } else {
        Write-CopilotDiscoveryFailure -Arguments @('plugin', 'list', '--json') -Result $jsonResult
        return
    }

    foreach ($plugin in $plugins) {
        if ($plugin.Name -like $Name -or $plugin.FullName -like $Name) {
            $plugin
        }
    }
}
