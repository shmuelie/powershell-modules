function Get-DevTunnelCluster {
    <#
    .SYNOPSIS
        List service clusters, optionally measuring latency.
    .EXAMPLE
        Get-DevTunnelCluster -Ping
    #>
    [CmdletBinding()]
    param([switch]$Ping)
    Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command clusters -Parameters $PSBoundParameters -Json)
}
