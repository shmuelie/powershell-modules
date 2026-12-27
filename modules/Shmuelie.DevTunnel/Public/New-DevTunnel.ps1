function New-DevTunnel {
    <#
    .SYNOPSIS
        Create a persistent tunnel with authenticated access by default.
    .EXAMPLE
        New-DevTunnel -TunnelId my-tunnel -Description 'Local web service' -Label web
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/New-DevTunnel.html')]
    param(
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [ValidateNotNullOrEmpty()][string]$Description,
        [ValidateNotNullOrEmpty()][string[]]$Label,
        [ValidateScript({ Test-DevTunnelExpiration $_ })][string]$Expiration,
        [switch]$AllowAnonymous
    )
    if ($PSCmdlet.ShouldProcess($(if ($TunnelId) { $TunnelId } else { 'new persistent tunnel' }), 'Create tunnel')) {
        if ($AllowAnonymous) { Write-DevTunnelAnonymousWarning }
        $result = Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command create -Parameters $PSBoundParameters -Json)
        Reset-DevTunnelPredictionCache
        $result
    }
}
