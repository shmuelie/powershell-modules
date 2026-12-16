function Get-CopilotMcpServer {
    <#
    .SYNOPSIS
        List configured Copilot CLI MCP servers.
    .DESCRIPTION
        Parses the JSON output of 'copilot mcp list' into typed objects with
        Name, Type, Source, Enabled, Tools, and connection details
        (Command/Args or URL). Native failures and invalid JSON fail closed and
        emit no server objects from that invocation.
    .PARAMETER Name
        Filter by server name. Supports wildcards.
    .PARAMETER Source
        Filter by source: user, workspace, plugin, or builtin.
    .EXAMPLE
        Get-CopilotMcpServer
        Lists all configured MCP servers.
    .EXAMPLE
        Get-CopilotMcpServer -Source user
        Lists only user-configured servers.
    .EXAMPLE
        Get-CopilotMcpServer Azure*
        Lists servers matching the filter.
    #>
    [OutputType('CopilotMcpServer')]
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*',

        [ValidateSet('user', 'workspace', 'plugin', 'builtin')]
        [string]$Source
    )
    $discoveryErrors = @()
    $output = @(Invoke-CopilotDiscovery -Arguments 'mcp', 'list', '--json' -ErrorVariable discoveryErrors)
    if ($discoveryErrors.Count -gt 0) {
        return
    }

    $json = $output | Out-String
    if ([string]::IsNullOrWhiteSpace($json)) {
        $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
            [System.IO.InvalidDataException]::new('copilot mcp list --json returned an empty response.'),
            'CopilotMcpServerJsonInvalid', [System.Management.Automation.ErrorCategory]::InvalidData, $null))
        return
    }

    try {
        $servers = @(ConvertFrom-CopilotMcpServerListJson -Json $json)
    } catch {
        Write-Error -Exception $_.Exception -ErrorId CopilotMcpServerJsonInvalid -Category InvalidData
        return
    }

    foreach ($server in $servers) {
        if ($server.Name -notlike $Name) { continue }
        if ($Source -and $server.Source -ne $Source) { continue }
        $server
    }
}
