function Connect-DevTunnel {
    <#
    .SYNOPSIS
        Connect local forwarding ports to an existing tunnel in the foreground.
    .EXAMPLE
        Connect-DevTunnel -TunnelId my-tunnel
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Connect-DevTunnel.html')]
    param(
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId
    )
    if ($PSCmdlet.ShouldProcess($(if ($TunnelId) { $TunnelId } else { 'last-used tunnel' }), 'Connect tunnel in foreground')) {
        Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command connect -Parameters $PSBoundParameters) -Stream
    }
}
