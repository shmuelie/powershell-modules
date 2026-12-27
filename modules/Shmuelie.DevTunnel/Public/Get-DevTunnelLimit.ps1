function Get-DevTunnelLimit {
    <#
    .SYNOPSIS
        Get the current user's service limits.
    .EXAMPLE
        Get-DevTunnelLimit
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Get-DevTunnelLimit.html')]
    param()
    Invoke-DevTunnelCommand -Arguments @('limits', '--json')
}
