function New-DevTunnelToken {
    <#
    .SYNOPSIS
        Issue an access token for explicitly selected scopes.
    .DESCRIPTION
        The returned CLI JSON object contains a secret. Do not log or publish it.
        This module does not cache tokens or accept tokens on the command line.
    .EXAMPLE
        $token = New-DevTunnelToken -TunnelId my-tunnel -Scope connect
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/New-DevTunnelToken.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()]
        [ValidateSet('create', 'manage', 'manage:ports', 'host', 'inspect', 'connect')][string[]]$Scope
    )
    process {
        if ($PSCmdlet.ShouldProcess($(if ($TunnelId) { $TunnelId } else { 'last-used tunnel' }), 'Issue access token')) {
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command token -Parameters $PSBoundParameters -Json) -Sensitive
        }
    }
}
