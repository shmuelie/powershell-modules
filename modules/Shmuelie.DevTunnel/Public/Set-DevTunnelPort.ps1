function Set-DevTunnelPort {
    <#
    .SYNOPSIS
        Update a tunnel port's description or labels.
    .EXAMPLE
        Set-DevTunnelPort -TunnelId my-tunnel -PortNumber 3000 -Description 'Frontend'
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Set-DevTunnelPort.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [Parameter(Mandatory)][ValidateRange(1, 65535)][int]$PortNumber,
        [AllowEmptyString()][string]$Description,
        [ValidateNotNullOrEmpty()][string[]]$AddLabel,
        [ValidateNotNullOrEmpty()][string[]]$RemoveLabel
    )
    process {
        if ($PSCmdlet.ShouldProcess("$TunnelId port $PortNumber (omitted ID uses last-used tunnel)", 'Update port')) {
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command port, update -Parameters $PSBoundParameters -Json)
        }
    }
}
