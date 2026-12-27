function Get-CopilotMarketplace {
    <#
    .SYNOPSIS
        List registered Copilot CLI plugin marketplaces.
    .DESCRIPTION
        Uses 'copilot plugin marketplace list --json' when available and falls
        back to legacy text parsing on older CLIs. Returns typed
        CopilotMarketplace objects with Name, Repository, and IsDefault
        properties, including both built-in and registered marketplaces.
        Native failures or invalid JSON write a PowerShell error with
        diagnostics and emit no marketplaces. Use -ErrorAction Stop to
        terminate on failure. A successful empty list emits no marketplaces and
        no error.
    .PARAMETER Name
        Filter by marketplace name. Supports wildcards.
    .EXAMPLE
        Get-CopilotMarketplace
        Lists all marketplaces.
    .EXAMPLE
        Get-CopilotMarketplace dotnet*
        Lists marketplaces matching the filter.
    #>
    [OutputType('CopilotMarketplace')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotMarketplace.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*'
    )
    $jsonResult = Invoke-CopilotCliCapture -Arguments @('plugin', 'marketplace', 'list', '--json')
    $marketplaces = if ($jsonResult.ExitCode -is [int] -and $jsonResult.ExitCode -eq 0) {
        try {
            @(ConvertFrom-CopilotMarketplaceJsonOutput -Output $jsonResult.Output)
        } catch {
            $jsonText = ($jsonResult.Output | ForEach-Object { "$_" }) -join [Environment]::NewLine
            $message = "copilot plugin marketplace list --json returned an invalid result. $($_.Exception.Message)"
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message, $_.Exception),
                'CopilotDiscoveryInvalidResult',
                [System.Management.Automation.ErrorCategory]::InvalidData,
                $jsonText)
            $PSCmdlet.WriteError($errorRecord)
            return
        }
    } elseif (Test-CopilotJsonFlagUnsupported -Result $jsonResult) {
        @(ConvertFrom-CopilotMarketplaceTextOutput -Output (Invoke-CopilotDiscovery -Arguments @('plugin', 'marketplace', 'list')))
    } else {
        Write-CopilotDiscoveryFailure -Arguments @('plugin', 'marketplace', 'list', '--json') -Result $jsonResult
        return
    }

    foreach ($marketplace in $marketplaces) {
        if ($marketplace.Name -like $Name) {
            $marketplace
        }
    }
}
