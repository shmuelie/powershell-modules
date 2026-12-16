function Clear-DevTunnelDefault {
    <#
    .SYNOPSIS
        Clear the CLI's last-used tunnel selection.
    .EXAMPLE
        Clear-DevTunnelDefault
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param()
    if ($PSCmdlet.ShouldProcess('last-used tunnel', 'Clear default tunnel')) {
        Invoke-DevTunnelCommand -Arguments @('unset', '--json')
    }
}
