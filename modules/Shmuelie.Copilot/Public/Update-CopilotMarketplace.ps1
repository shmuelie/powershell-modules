function Update-CopilotMarketplace {
    <#
    .SYNOPSIS
        Update one or all registered Copilot CLI plugin marketplace catalogs.
    .DESCRIPTION
        Wraps 'copilot plugin marketplace update [name]' to re-fetch plugin
        catalogs. Omit -Name to update all registered marketplaces, pass a
        specific marketplace name, or pipe CopilotMarketplace objects from
        Get-CopilotMarketplace.
    .PARAMETER Name
        Optional marketplace name to update. Omit to update all registered
        marketplaces.
    .PARAMETER InputObject
        A CopilotMarketplace object from Get-CopilotMarketplace.
    .EXAMPLE
        Update-CopilotMarketplace
        Updates all registered marketplaces.
    .EXAMPLE
        Update-CopilotMarketplace -Name awesome-copilot
        Updates the awesome-copilot marketplace catalog.
    .EXAMPLE
        Get-CopilotMarketplace dotnet* | Update-CopilotMarketplace
        Updates matching marketplaces via pipeline.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByName', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Update-CopilotMarketplace.html')]
    param(
        [Parameter(ParameterSetName = 'ByName', Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject
    )
    process {
        $mktName = if ($PSCmdlet.ParameterSetName -eq 'ByObject') {
            [string]$InputObject.Name
        } elseif ($PSBoundParameters.ContainsKey('Name')) {
            $Name
        } else {
            $null
        }

        if ($null -ne $mktName) {
            Assert-CopilotShimArgument -Value $mktName -ParameterName 'Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._#/-]*$'
        }

        $target = if ($null -ne $mktName) { $mktName } else { 'all marketplaces' }
        $cliArgs = if ($null -ne $mktName) {
            @('plugin', 'marketplace', 'update', $mktName)
        } else {
            @('plugin', 'marketplace', 'update')
        }

        $exe = Resolve-CliExe -Name copilot
        if ($PSCmdlet.ShouldProcess($target, 'copilot plugin marketplace update')) {
            $output = & $exe @cliArgs 2>&1
            if ($LASTEXITCODE -ne 0) {
                $details = ($output | ForEach-Object { "$_" }) -join [Environment]::NewLine
                $message = "Failed to update marketplace '$target' (exit code $LASTEXITCODE)."
                if ($details) { $message += " $details" }
                Write-Error $message
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
