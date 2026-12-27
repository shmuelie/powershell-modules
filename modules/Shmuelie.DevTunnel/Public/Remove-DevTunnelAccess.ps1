function Remove-DevTunnelAccess {
    <#
    .SYNOPSIS
        Delete an access control entry by its zero-based index.
    .EXAMPLE
        Remove-DevTunnelAccess -TunnelId my-tunnel -Index 0
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Remove-DevTunnelAccess.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [ValidateRange(1, 65535)][int]$PortNumber,
        [Parameter(Mandatory)][ValidateRange(0, [int]::MaxValue)][int]$Index
    )
    process {
        if ($PSCmdlet.ShouldProcess("$TunnelId access rule $Index (omitted ID uses last-used tunnel)", 'Delete access rule')) {
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command access, delete -Parameters $PSBoundParameters -Json)
        }
    }
}
