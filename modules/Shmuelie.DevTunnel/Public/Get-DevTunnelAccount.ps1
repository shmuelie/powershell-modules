function Get-DevTunnelAccount {
    <#
    .SYNOPSIS
        Get the current CLI login status as a JSON-derived object.
    .EXAMPLE
        Get-DevTunnelAccount
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Get-DevTunnelAccount.html')]
    param()
    Invoke-DevTunnelCommand -Arguments @('user', 'show', '--json') -Sensitive
}
