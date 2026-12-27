function Start-DevTunnel {
    <#
    .SYNOPSIS
        Host a temporary or existing tunnel in the foreground.
    .DESCRIPTION
        Omitting TunnelId creates a temporary tunnel, not the last-used tunnel.
        Cancellation stops only the invocation's process tree. Forced termination
        may leave a temporary tunnel until its service expiration; see README.
    .EXAMPLE
        Start-DevTunnel -PortNumber 3000, 5000 -Protocol http -Expiration 1h
    .EXAMPLE
        Start-DevTunnel -TunnelId my-tunnel
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Start-DevTunnel.html')]
    param(
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [ValidateNotNullOrEmpty()][ValidateRange(1, 65535)][int[]]$PortNumber,
        [ValidateSet('http', 'https', 'auto')][string]$Protocol,
        [ValidateNotNullOrEmpty()][string]$Description,
        [ValidateNotNullOrEmpty()][string[]]$Label,
        [ValidateScript({ Test-DevTunnelExpiration $_ })][string]$Expiration,
        [switch]$AllowAnonymous
    )
    if ($PSCmdlet.ShouldProcess($(if ($TunnelId) { $TunnelId } else { 'new temporary tunnel' }), 'Host tunnel in foreground')) {
        if ($AllowAnonymous) { Write-DevTunnelAnonymousWarning }
        Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command host -Parameters $PSBoundParameters) -Stream
    }
}
