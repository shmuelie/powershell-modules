function Disconnect-DevTunnelAccount {
    <#
    .SYNOPSIS
        Clear the credentials cached by the devtunnel CLI.
    .EXAMPLE
        Disconnect-DevTunnelAccount
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Disconnect-DevTunnelAccount.html')]
    param()
    if ($PSCmdlet.ShouldProcess('devtunnel account', 'Log out')) {
        Invoke-DevTunnelCommand -Arguments @('user', 'logout', '--json') -Sensitive
    }
}
