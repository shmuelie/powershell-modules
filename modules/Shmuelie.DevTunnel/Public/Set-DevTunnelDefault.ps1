function Set-DevTunnelDefault {
    <#
    .SYNOPSIS
        Set the CLI's last-used tunnel.
    .EXAMPLE
        Set-DevTunnelDefault -TunnelId my-tunnel
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Set-DevTunnelDefault.html')]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId
    )
    process {
        if ($PSCmdlet.ShouldProcess($TunnelId, 'Set default tunnel')) {
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command set -Parameters $PSBoundParameters -Json)
        }
    }
}
