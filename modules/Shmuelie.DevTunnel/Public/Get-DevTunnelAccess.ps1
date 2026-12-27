function Get-DevTunnelAccess {
    <#
    .SYNOPSIS
        Get access control entries for a tunnel or port.
    .EXAMPLE
        Get-DevTunnelAccess -TunnelId my-tunnel
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Get-DevTunnelAccess.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [ValidateRange(1, 65535)][int]$PortNumber
    )
    process {
        Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command access, list -Parameters $PSBoundParameters -Json)
    }
}
