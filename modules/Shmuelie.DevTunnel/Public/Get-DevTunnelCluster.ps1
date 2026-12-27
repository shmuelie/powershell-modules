function Get-DevTunnelCluster {
    <#
    .SYNOPSIS
        List service clusters, optionally measuring latency.
    .EXAMPLE
        Get-DevTunnelCluster -Ping
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Get-DevTunnelCluster.html')]
    param([switch]$Ping)
    Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command clusters -Parameters $PSBoundParameters -Json)
}
