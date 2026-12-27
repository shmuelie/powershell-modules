function Get-CopilotMarketplacePlugin {
    <#
    .SYNOPSIS
        Browse available plugins in a Copilot CLI marketplace.
    .DESCRIPTION
        Uses 'copilot plugin marketplace browse <name> --json' when available
        and falls back to legacy text parsing on older CLIs. Returns typed
        CopilotMarketplaceEntry objects with Name, Description, and Marketplace
        properties. Accepts pipeline input from Get-CopilotMarketplace.
        Native failures or invalid JSON write a PowerShell error with
        diagnostics and emit no entries for that marketplace. Use -ErrorAction
        Stop to terminate on failure. A successful empty marketplace emits no
        entries and no error.
    .PARAMETER InputObject
        A CopilotMarketplace object from Get-CopilotMarketplace.
    .PARAMETER Name
        The marketplace name to browse.
    .EXAMPLE
        Get-CopilotMarketplacePlugin -Name copilot-plugins
        Lists all plugins in the copilot-plugins marketplace.
    .EXAMPLE
        Get-CopilotMarketplace dotnet* | Get-CopilotMarketplacePlugin
        Browses the dotnet marketplace via pipeline.
    #>
    [OutputType('CopilotMarketplaceEntry')]
    [CmdletBinding(DefaultParameterSetName = 'ByName', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotMarketplacePlugin.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [string]$Name
    )
    process {
        $mktName = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { $InputObject.Name }
        Assert-CopilotShimArgument -Value $mktName -ParameterName 'Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._#/-]*$'

        $jsonArgs = @('plugin', 'marketplace', 'browse', $mktName, '--json')
        $jsonResult = Invoke-CopilotCliCapture -Arguments $jsonArgs
        if ($jsonResult.ExitCode -is [int] -and $jsonResult.ExitCode -eq 0) {
            try {
                ConvertFrom-CopilotMarketplacePluginJsonOutput -Output $jsonResult.Output -Marketplace $mktName
            } catch {
                $jsonText = ($jsonResult.Output | ForEach-Object { "$_" }) -join [Environment]::NewLine
                $message = "copilot $($jsonArgs -join ' ') returned an invalid result. $($_.Exception.Message)"
                $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message, $_.Exception),
                    'CopilotDiscoveryInvalidResult',
                    [System.Management.Automation.ErrorCategory]::InvalidData,
                    $jsonText)
                $PSCmdlet.WriteError($errorRecord)
            }
        } elseif (Test-CopilotJsonFlagUnsupported -Result $jsonResult) {
            $output = Invoke-CopilotDiscovery -Arguments @('plugin', 'marketplace', 'browse', $mktName)
            ConvertFrom-CopilotMarketplacePluginTextOutput -Output $output -Marketplace $mktName
        } else {
            Write-CopilotDiscoveryFailure -Arguments $jsonArgs -Result $jsonResult
        }
    }
}
