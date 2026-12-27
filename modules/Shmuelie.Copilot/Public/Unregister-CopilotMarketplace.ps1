function Unregister-CopilotMarketplace {
    <#
    .SYNOPSIS
        Remove a registered Copilot CLI plugin marketplace.
    .DESCRIPTION
        Removes a marketplace by name. Accepts pipeline input from Get-CopilotMarketplace.
    .PARAMETER InputObject
        A CopilotMarketplace object from Get-CopilotMarketplace.
    .PARAMETER Name
        The marketplace name to remove.
    .EXAMPLE
        Unregister-CopilotMarketplace -Name my-marketplace
        Removes the specified marketplace.
    .EXAMPLE
        Get-CopilotMarketplace old* | Unregister-CopilotMarketplace
        Removes marketplaces matching the filter.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Unregister-CopilotMarketplace.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [string]$Name
    )
    process {
        $removeName = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { $InputObject.Name }
        Assert-CopilotShimArgument -Value $removeName -ParameterName 'Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._#/-]*$'

        $exe = Resolve-CliExe -Name copilot
        if ($PSCmdlet.ShouldProcess($removeName, 'copilot plugin marketplace remove')) {
            & $exe plugin marketplace remove $removeName 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Error "Failed to remove marketplace: $removeName"
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
