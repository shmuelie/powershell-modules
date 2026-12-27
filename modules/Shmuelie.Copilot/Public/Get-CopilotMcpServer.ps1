function Get-CopilotMcpServer {
    <#
    .SYNOPSIS
        List configured Copilot CLI MCP servers or inspect one server in detail.
    .DESCRIPTION
        By default, parses the JSON output of 'copilot mcp list --json' into
        typed CopilotMcpServer objects with Name, Type, Source, Enabled, Tools,
        and connection details (Command/Args or URL).

        With -Detailed, invokes 'copilot mcp get <name> --json' (optionally with
        --show-secrets via -ShowSecrets) and returns a CopilotMcpServerDetail
        object containing environment variables, headers, working directory,
        source plugin, and timeout details.

        Native failures and invalid JSON fail closed and emit no server objects
        from that invocation.
    .PARAMETER Name
        Filter by server name (supports wildcards in list mode; must be an exact
        server name when -Detailed is specified).
    .PARAMETER Source
        Filter by source: user, workspace, plugin, or builtin. Only valid in
        list mode.
    .PARAMETER Detailed
        Fetch full configuration details for the named server using
        'copilot mcp get <name> --json'.
    .PARAMETER ShowSecrets
        Include unmasked environment variable and header values when used with
        -Detailed (maps to --show-secrets).
    .EXAMPLE
        Get-CopilotMcpServer
        Lists all configured MCP servers.
    .EXAMPLE
        Get-CopilotMcpServer -Source user
        Lists only user-configured servers.
    .EXAMPLE
        Get-CopilotMcpServer -Name github -Detailed
        Shows full configuration details for the github MCP server with secrets masked.
    .EXAMPLE
        Get-CopilotMcpServer -Name github -Detailed -ShowSecrets
        Shows full configuration details for the github MCP server with unmasked secrets.
    #>
    [OutputType('CopilotMcpServer', 'CopilotMcpServerDetail')]
    [CmdletBinding(DefaultParameterSetName = 'List', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotMcpServer.html')]
    param(
        [Parameter(ParameterSetName = 'List', Position = 0)]
        [Parameter(ParameterSetName = 'Detail', Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name = '*',

        [Parameter(ParameterSetName = 'List')]
        [ValidateSet('user', 'workspace', 'plugin', 'builtin')]
        [string]$Source,

        [Parameter(ParameterSetName = 'Detail', Mandatory)]
        [switch]$Detailed,

        [Parameter(ParameterSetName = 'Detail')]
        [switch]$ShowSecrets
    )

    if ($Detailed) {
        Assert-CopilotShimArgument -Value $Name -ParameterName 'Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
        $getArgs = @('mcp', 'get', $Name, '--json')
        if ($ShowSecrets) { $getArgs += '--show-secrets' }

        $discoveryErrors = @()
        $output = @(Invoke-CopilotDiscovery -Arguments $getArgs -ErrorVariable discoveryErrors)
        if ($discoveryErrors.Count -gt 0) {
            return
        }

        $json = $output | Out-String
        if ([string]::IsNullOrWhiteSpace($json)) {
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                [System.IO.InvalidDataException]::new('copilot mcp get --json returned an empty response.'),
                'CopilotMcpServerJsonInvalid', [System.Management.Automation.ErrorCategory]::InvalidData, $null))
            return
        }

        try {
            ConvertFrom-CopilotMcpServerDetailJson -Json $json -Name $Name
        } catch {
            Write-Error -Exception $_.Exception -ErrorId CopilotMcpServerJsonInvalid -Category InvalidData
        }
        return
    }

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
