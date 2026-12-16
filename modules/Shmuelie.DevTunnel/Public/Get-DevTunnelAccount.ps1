function Get-DevTunnelAccount {
    <#
    .SYNOPSIS
        Get the current CLI login status as a JSON-derived object.
    .EXAMPLE
        Get-DevTunnelAccount
    #>
    [CmdletBinding()]
    param()
    Invoke-DevTunnelCommand -Arguments @('user', 'show', '--json') -Sensitive
}
