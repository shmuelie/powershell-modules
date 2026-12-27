function Get-DevTunnel {
    <#
    .SYNOPSIS
        List tunnels or show an explicitly selected tunnel.
    .DESCRIPTION
        With no TunnelId, lists tunnels. Specify LastUsed to show the CLI default.
        Preserves the CLI JSON envelope rather than parsing display tables.
    .EXAMPLE
        Get-DevTunnel -Label web
    .EXAMPLE
        Get-DevTunnel -TunnelId my-tunnel
    #>
    [CmdletBinding(DefaultParameterSetName = 'List', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Get-DevTunnel.html')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Show', ValueFromPipelineByPropertyName)]
        [Alias('Id')][ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [Parameter(Mandatory, ParameterSetName = 'LastUsed')][switch]$LastUsed,
        [Parameter(ParameterSetName = 'List')][ValidateNotNullOrEmpty()][string[]]$Label,
        [Parameter(ParameterSetName = 'List')][ValidateNotNullOrEmpty()][string[]]$AllLabel,
        [Parameter(ParameterSetName = 'List')][ValidateRange(1, [int]::MaxValue)][int]$Limit
    )
    process {
        if ($PSCmdlet.ParameterSetName -eq 'LastUsed' -and -not $LastUsed) {
            throw 'LastUsed must be explicitly enabled.'
        }
        $command = if ($PSCmdlet.ParameterSetName -eq 'List') { 'list' } else { 'show' }
        Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command $command -Parameters $PSBoundParameters -Json)
    }
}
