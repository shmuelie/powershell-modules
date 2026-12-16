function Get-DevTunnelLimit {
    <#
    .SYNOPSIS
        Get the current user's service limits.
    .EXAMPLE
        Get-DevTunnelLimit
    #>
    [CmdletBinding()]
    param()
    Invoke-DevTunnelCommand -Arguments @('limits', '--json')
}
