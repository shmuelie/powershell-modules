function Clear-DevTunnelDefault {
    <#
    .SYNOPSIS
        Clear the CLI's last-used tunnel selection.
    .EXAMPLE
        Clear-DevTunnelDefault
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Clear-DevTunnelDefault.html')]
    param()
    if ($PSCmdlet.ShouldProcess('last-used tunnel', 'Clear default tunnel')) {
        Invoke-DevTunnelCommand -Arguments @('unset', '--json')
    }
}
