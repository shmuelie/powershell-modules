function Remove-DevTunnel {
    <#
    .SYNOPSIS
        Delete the selected tunnel, or all owned tunnels with All.
    .DESCRIPTION
        Uses PowerShell confirmation; CLI force only suppresses a second prompt.
        Omitting TunnelId selects the last-used tunnel.
    .EXAMPLE
        Remove-DevTunnel -TunnelId my-tunnel
    .EXAMPLE
        Remove-DevTunnel -All -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Single', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Remove-DevTunnel.html')]
    param(
        [Parameter(ParameterSetName = 'Single', ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [Parameter(Mandatory, ParameterSetName = 'All')][switch]$All
    )
    process {
        if ($PSCmdlet.ParameterSetName -eq 'All' -and -not $All) { throw 'All must be explicitly enabled.' }
        $target = if ($All) { 'all owned tunnels' } elseif ($TunnelId) { $TunnelId } else { 'last-used tunnel' }
        if ($PSCmdlet.ShouldProcess($target, 'Delete tunnel')) {
            $command = if ($All) { 'delete-all' } else { 'delete' }
            $arguments = @(New-DevTunnelArguments -Command $command -Parameters $PSBoundParameters -Json) + '--force'
            $result = Invoke-DevTunnelCommand -Arguments $arguments
            Reset-DevTunnelPredictionCache
            $result
        }
    }
}
