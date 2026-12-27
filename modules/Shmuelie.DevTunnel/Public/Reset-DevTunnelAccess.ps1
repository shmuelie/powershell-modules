function Reset-DevTunnelAccess {
    <#
    .SYNOPSIS
        Reset a tunnel or port to the CLI's default access controls.
    .EXAMPLE
        Reset-DevTunnelAccess -TunnelId my-tunnel -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Reset-DevTunnelAccess.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [ValidateRange(1, 65535)][int]$PortNumber
    )
    process {
        if ($PSCmdlet.ShouldProcess("$TunnelId access (omitted ID uses last-used tunnel)", 'Reset access rules')) {
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command access, reset -Parameters $PSBoundParameters -Json)
        }
    }
}
