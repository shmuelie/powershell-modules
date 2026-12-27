function Connect-DevTunnelAccount {
    <#
    .SYNOPSIS
        Log in through the CLI using browser or device-code authentication.
    .DESCRIPTION
        Uses a Microsoft account by default. GitHub selects GitHub login.
        Streams CLI authentication instructions; credentials remain CLI-owned.
    .EXAMPLE
        Connect-DevTunnelAccount -GitHub -DeviceCode
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Connect-DevTunnelAccount.html')]
    param([switch]$GitHub, [switch]$DeviceCode)
    if ($PSCmdlet.ShouldProcess('devtunnel account', 'Log in')) {
        Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command user, login -Parameters $PSBoundParameters) -Stream -Sensitive
    }
}
