function Get-CopilotMarketplace {
    <#
    .SYNOPSIS
        List registered Copilot CLI plugin marketplaces.
    .DESCRIPTION
        Parses the output of 'copilot plugin marketplace list' into typed objects
        with Name and Repository properties. Includes both built-in and registered marketplaces.
        Native failures write a PowerShell error with the exit code and diagnostics
        and emit no marketplaces. Use -ErrorAction Stop to terminate on failure.
        A successful empty list emits no marketplaces and no error.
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
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*'
    )
    $output = Invoke-CopilotDiscovery -Arguments 'plugin', 'marketplace', 'list'
    foreach ($line in $output) {
        if ($line -match '^\s+[◆•]\s+(\S+)\s+\((GitHub|URL):\s+(.+?)\)') {
            $mktName = $Matches[1]
            $source = $Matches[3]
            if ($mktName -like $Name) {
                [PSCustomObject]@{
                    PSTypeName = 'CopilotMarketplace'
                    Name       = $mktName
                    Repository = $source
                }
            }
        }
    }
}
