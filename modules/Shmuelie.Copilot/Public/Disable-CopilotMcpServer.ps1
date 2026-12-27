function Disable-CopilotMcpServer {
    <#
    .SYNOPSIS
        Disable a configured Copilot CLI MCP server.
    .DESCRIPTION
        Wraps 'copilot mcp disable <name>' to persist an MCP server as disabled
        for future sessions. Accepts -Name or pipeline input from
        Get-CopilotMcpServer. Refuses to invoke the native command when
        ~/.copilot/mcp-config.json is a symbolic link so link-managed
        configuration is never overwritten.
    .PARAMETER InputObject
        A CopilotMcpServer object from Get-CopilotMcpServer.
    .PARAMETER Name
        The MCP server name to disable.
    .EXAMPLE
        Disable-CopilotMcpServer -Name github
        Disables the github MCP server.
    .EXAMPLE
        Get-CopilotMcpServer -Source user | Disable-CopilotMcpServer
        Disables user MCP servers via pipeline.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Disable-CopilotMcpServer.html')]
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
        if ($PSCmdlet.ShouldProcess($targetName, 'copilot mcp disable')) {
            Assert-CopilotMcpConfigNotSymbolicLink
            $output = & $copilotExe mcp disable $targetName 2>&1
            if ($LASTEXITCODE -ne 0) {
                $details = ($output | ForEach-Object { "$_" }) -join [Environment]::NewLine
                $message = "Failed to disable MCP server '$targetName' (exit code $LASTEXITCODE)."
                if ($details) { $message += " $details" }
                Write-Error $message
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
