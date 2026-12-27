function Register-CopilotMcpServer {
    <#
    .SYNOPSIS
        Add an MCP server to the Copilot CLI user configuration.
    .DESCRIPTION
        Wraps 'copilot mcp add' with typed parameters for stdio and HTTP/SSE servers.
        Refuses to invoke the native command when ~/.copilot/mcp-config.json is a
        symbolic link, including relative, chained, and dangling links, because
        the native command would replace the link. Manage the target file directly
        or use the tool that manages the link. Regular files retain native CLI
        behavior and validation. WhatIf only previews the operation.
    .PARAMETER Name
        The server name.
    .PARAMETER Transport
        The transport type: stdio, http, or sse. Defaults to stdio.
    .PARAMETER Command
        The command to run for stdio servers.
    .PARAMETER ArgumentList
        Arguments for the stdio command.
    .PARAMETER Url
        The URL for http/sse servers.
    .PARAMETER Env
        Environment variables as KEY=VALUE strings.
    .PARAMETER Header
        HTTP headers for remote servers.
    .PARAMETER Tools
        Tool filter: '*' for all, an empty string for none, or a comma-separated
        list of tool names.
    .PARAMETER TimeoutMilliseconds
        Timeout in milliseconds. Must be between 1 and 4294967295.
    .PARAMETER ShowSecrets
        Include unmasked environment variable and header values in the CLI
        output (maps to --show-secrets).
    .PARAMETER PassThru
        Pass --json to 'copilot mcp add' and return the parsed added server
        configuration object.
    .EXAMPLE
        Register-CopilotMcpServer -Name context7 -Transport http -Url https://mcp.context7.com/mcp
        Adds a remote HTTP MCP server.
    .EXAMPLE
        Register-CopilotMcpServer -Name myserver -Command npx -ArgumentList '-y', '@my/mcp-server'
        Adds a local stdio MCP server.
    .EXAMPLE
        Register-CopilotMcpServer -Name docs -Command npx -ArgumentList '-y', 'docs-mcp' -Tools '' -TimeoutMilliseconds 30000
        Adds a local MCP server with no exposed tools and a 30-second timeout.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Register-CopilotMcpServer.html')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [ValidateSet('stdio', 'http', 'sse')]
        [string]$Transport = 'stdio',

        [string]$Command,

        [string[]]$ArgumentList,

        [string]$Url,

        [string[]]$Env,

        [string[]]$Header,

        [AllowEmptyString()]
        [string]$Tools,

        [Alias('Timeout')]
        [ValidateRange(1, [uint32]::MaxValue)]
        [uint32]$TimeoutMilliseconds,

        [switch]$ShowSecrets,

        [switch]$PassThru
    )
    Assert-CopilotShimArgument -Value $Name -ParameterName 'Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
    if ($Command) { Assert-CopilotShimTextArgument -Value $Command -ParameterName 'Command' }
    if ($ArgumentList) {
        foreach ($argument in $ArgumentList) {
            Assert-CopilotShimTextArgument -Value $argument -ParameterName 'ArgumentList'
        }
    }
    if ($Url) { Assert-CopilotShimTextArgument -Value $Url -ParameterName 'Url' }
    if ($Env) {
        foreach ($entry in $Env) {
            Assert-CopilotShimTextArgument -Value $entry -ParameterName 'Env'
        }
    }
    if ($Header) {
        foreach ($entry in $Header) {
            Assert-CopilotShimTextArgument -Value $entry -ParameterName 'Header'
        }
    }
    if ($PSBoundParameters.ContainsKey('Tools')) {
        Assert-CopilotMcpToolFilter -Tools $Tools -ParameterName 'Tools'
    }

    $copilotExe = Resolve-CliExe -Name copilot
    if ($PSCmdlet.ShouldProcess($Name, 'copilot mcp add')) {
        $addArgs = @('mcp', 'add', '--transport', $Transport)
        if ($Env) { foreach ($e in $Env) { $addArgs += '--env', $e } }
        if ($Header) { foreach ($h in $Header) { $addArgs += '--header', $h } }
        if ($PSBoundParameters.ContainsKey('Tools')) {
            # An empty native argument can disappear when copilot resolves to a .cmd shim.
            if ($Tools -eq '') { $addArgs += '--tools=' } else { $addArgs += '--tools', $Tools }
        }
        if ($PSBoundParameters.ContainsKey('TimeoutMilliseconds')) { $addArgs += '--timeout', "$TimeoutMilliseconds" }
        if ($ShowSecrets) { $addArgs += '--show-secrets' }
        if ($PassThru) { $addArgs += '--json' }
        $addArgs += $Name
        if ($Transport -eq 'stdio') {
            $addArgs += '--'
            if ($Command) { $addArgs += $Command }
            if ($ArgumentList) { $addArgs += $ArgumentList }
        } else {
            if ($Url) { $addArgs += $Url }
        }
        Assert-CopilotMcpConfigNotSymbolicLink
        $output = & $copilotExe @addArgs 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Error "Failed to add MCP server: $Name"
        } else {
            Invoke-CopilotPredictorCacheInvalidation
            if ($PassThru) {
                $json = ($output | ForEach-Object { "$_" }) -join [Environment]::NewLine
                try {
                    ConvertFrom-CopilotMcpServerDetailJson -Json $json -Name $Name
                } catch {
                    Write-Error -Exception $_.Exception -ErrorId CopilotMcpServerJsonInvalid -Category InvalidData
                }
            } else {
                $output
            }
        }
    }
}
