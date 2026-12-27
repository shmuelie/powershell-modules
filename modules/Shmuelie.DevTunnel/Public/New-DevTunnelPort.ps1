function New-DevTunnelPort {
    <#
    .SYNOPSIS
        Add a port to a persistent or last-used tunnel.
    .EXAMPLE
        New-DevTunnelPort -TunnelId my-tunnel -PortNumber 3000 -Protocol http
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/New-DevTunnelPort.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [Parameter(Mandatory)][ValidateRange(1, 65535)][int]$PortNumber,
        [ValidateSet('http', 'https', 'auto')][string]$Protocol,
        [ValidateNotNullOrEmpty()][string]$Description,
        [ValidateNotNullOrEmpty()][string[]]$Label
    )
    process {
        if ($PSCmdlet.ShouldProcess("$TunnelId port $PortNumber (omitted ID uses last-used tunnel)", 'Create port')) {
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command port, create -Parameters $PSBoundParameters -Json)
        }
    }
}
