function Get-DevTunnelPort {
    <#
    .SYNOPSIS
        List tunnel ports or show a specified port.
    .EXAMPLE
        Get-DevTunnelPort -TunnelId my-tunnel -PortNumber 3000
    #>
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [ValidateRange(1, 65535)][int]$PortNumber
    )
    process {
        $verb = if ($PSBoundParameters.ContainsKey('PortNumber')) { 'show' } else { 'list' }
        Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command port, $verb -Parameters $PSBoundParameters -Json)
    }
}
