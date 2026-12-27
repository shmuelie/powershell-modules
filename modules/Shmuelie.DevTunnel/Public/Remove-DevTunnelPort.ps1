function Remove-DevTunnelPort {
    <#
    .SYNOPSIS
        Delete a tunnel port.
    .EXAMPLE
        Remove-DevTunnelPort -TunnelId my-tunnel -PortNumber 3000
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Remove-DevTunnelPort.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [Parameter(Mandatory)][ValidateRange(1, 65535)][int]$PortNumber
    )
    process {
        if ($PSCmdlet.ShouldProcess("$TunnelId port $PortNumber (omitted ID uses last-used tunnel)", 'Delete port')) {
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command port, delete -Parameters $PSBoundParameters -Json)
        }
    }
}
