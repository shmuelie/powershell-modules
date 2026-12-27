function Set-DevTunnel {
    <#
    .SYNOPSIS
        Update tunnel metadata; an omitted ID uses the CLI's last-used tunnel.
    .EXAMPLE
        Set-DevTunnel -TunnelId my-tunnel -Description 'Updated description' -AddLabel web
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Set-DevTunnel.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [AllowEmptyString()][string]$Description,
        [ValidateNotNullOrEmpty()][string[]]$AddLabel,
        [ValidateNotNullOrEmpty()][string[]]$RemoveLabel,
        [ValidateScript({ Test-DevTunnelExpiration $_ })][string]$Expiration
    )
    process {
        if ($PSCmdlet.ShouldProcess($(if ($TunnelId) { $TunnelId } else { 'last-used tunnel' }), 'Update tunnel')) {
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command update -Parameters $PSBoundParameters -Json)
        }
    }
}
