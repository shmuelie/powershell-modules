function Enable-CopilotMcpServer {
    <#
    .SYNOPSIS
        Enable a configured Copilot CLI MCP server.
    .DESCRIPTION
        Wraps 'copilot mcp enable <name>' to persist an MCP server as enabled
        for future sessions. Accepts -Name or pipeline input from
        Get-CopilotMcpServer. Refuses to invoke the native command when
        ~/.copilot/mcp-config.json is a symbolic link so link-managed
        configuration is never overwritten.
    .PARAMETER InputObject
        A CopilotMcpServer object from Get-CopilotMcpServer.
    .PARAMETER Name
        The MCP server name to enable.
    .EXAMPLE
        Enable-CopilotMcpServer -Name github
        Enables the github MCP server.
    .EXAMPLE
        Get-CopilotMcpServer | Where-Object { -not $_.Enabled } | Enable-CopilotMcpServer
        Enables disabled MCP servers via pipeline.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Enable-CopilotMcpServer.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )
    process {
        $targetName = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { [string]$InputObject.Name }
        Assert-CopilotShimArgument -Value $targetName -ParameterName 'Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'

        $copilotExe = Resolve-CliExe -Name copilot
        if ($PSCmdlet.ShouldProcess($targetName, 'copilot mcp enable')) {
            Assert-CopilotMcpConfigNotSymbolicLink
            $output = & $copilotExe mcp enable $targetName 2>&1
            if ($LASTEXITCODE -ne 0) {
                $details = ($output | ForEach-Object { "$_" }) -join [Environment]::NewLine
                $message = "Failed to enable MCP server '$targetName' (exit code $LASTEXITCODE)."
                if ($details) { $message += " $details" }
                Write-Error $message
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
