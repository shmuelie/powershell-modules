function Unregister-CopilotMcpServer {
    <#
    .SYNOPSIS
        Remove an MCP server from the Copilot CLI configuration.
    .DESCRIPTION
        Removes a server by name. Accepts pipeline input from Get-CopilotMcpServer.
        Refuses to invoke the native command when ~/.copilot/mcp-config.json is a
        symbolic link, including relative, chained, and dangling links, because
        the native command would replace the link. Manage the target file directly
        or use the tool that manages the link. The check applies to each pipeline
        item. Regular files retain native CLI behavior and validation. WhatIf only
        previews the operation.
    .PARAMETER InputObject
        A CopilotMcpServer object from Get-CopilotMcpServer.
    .PARAMETER Name
        The server name to remove.
    .EXAMPLE
        Unregister-CopilotMcpServer -Name old-server
        Removes the specified MCP server.
    .EXAMPLE
        Get-CopilotMcpServer old* | Unregister-CopilotMcpServer
        Removes servers matching the filter.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Unregister-CopilotMcpServer.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [string]$Name
    )
    process {
        $removeName = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { $InputObject.Name }
        Assert-CopilotShimArgument -Value $removeName -ParameterName 'Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'

        $copilotExe = Resolve-CliExe -Name copilot
        if ($PSCmdlet.ShouldProcess($removeName, 'copilot mcp remove')) {
            Assert-CopilotMcpConfigNotSymbolicLink
            & $copilotExe mcp remove $removeName 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Error "Failed to remove MCP server: $removeName"
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
