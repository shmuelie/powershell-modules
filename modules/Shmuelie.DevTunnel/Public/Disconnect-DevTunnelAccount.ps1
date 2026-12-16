function Disconnect-DevTunnelAccount {
    <#
    .SYNOPSIS
        Clear the credentials cached by the devtunnel CLI.
    .EXAMPLE
        Disconnect-DevTunnelAccount
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param()
    if ($PSCmdlet.ShouldProcess('devtunnel account', 'Log out')) {
        Invoke-DevTunnelCommand -Arguments @('user', 'logout', '--json') -Sensitive
    }
}
