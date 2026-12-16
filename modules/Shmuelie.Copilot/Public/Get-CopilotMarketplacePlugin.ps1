function Get-CopilotMarketplacePlugin {
    <#
    .SYNOPSIS
        Browse available plugins in a Copilot CLI marketplace.
    .DESCRIPTION
        Lists all plugins available in the specified marketplace.
        Accepts pipeline input from Get-CopilotMarketplace.
        Native failures write a PowerShell error with the exit code and diagnostics
        and emit no entries for that marketplace. Use -ErrorAction Stop to terminate
        on failure. A successful empty marketplace emits no entries and no error.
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
    [CmdletBinding(DefaultParameterSetName = 'ByName')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [string]$Name
    )
    process {
        $mktName = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { $InputObject.Name }
        Assert-CopilotShimArgument -Value $mktName -ParameterName 'Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._#/-]*$'

        $output = Invoke-CopilotDiscovery -Arguments 'plugin', 'marketplace', 'browse', $mktName
        foreach ($line in $output) {
            if ($line -match '^\s+[•]\s+(\S+)\s+-\s+(.+)$') {
                [PSCustomObject]@{
                    PSTypeName  = 'CopilotMarketplaceEntry'
                    Name        = $Matches[1]
                    Description = $Matches[2].Trim()
                    Marketplace = $mktName
                }
            }
        }
    }
}
