function Add-DevTunnelAccess {
    <#
    .SYNOPSIS
        Add an explicit anonymous, tenant, organization, or repository access rule.
    .DESCRIPTION
        Exactly one access subject is required. Anonymous access is never implicit.
        Deny changes the selected rule from allow to deny.
    .EXAMPLE
        Add-DevTunnelAccess -TunnelId my-tunnel -Organization example -Scope connect
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Anonymous', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Add-DevTunnelAccess.html')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)][Alias('Id')]
        [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')][string]$TunnelId,
        [ValidateRange(1, 65535)][int]$PortNumber,
        [Parameter(Mandatory, ParameterSetName = 'Anonymous')][switch]$Anonymous,
        [Parameter(Mandatory, ParameterSetName = 'Tenant')][switch]$Tenant,
        [Parameter(Mandatory, ParameterSetName = 'Organization')][ValidateNotNullOrEmpty()][string]$Organization,
        [Parameter(Mandatory, ParameterSetName = 'Repository')][ValidateNotNullOrEmpty()][string]$Repository,
        [switch]$Deny,
        [ValidateSet('create', 'manage', 'manage:ports', 'host', 'inspect', 'connect')][string[]]$Scope,
        [ValidateScript({ Test-DevTunnelExpiration $_ })][string]$Expiration,
        [ValidateRange(0, [int]::MaxValue)][int]$Index
    )
    process {
        if (($PSCmdlet.ParameterSetName -eq 'Anonymous' -and -not $Anonymous) -or
            ($PSCmdlet.ParameterSetName -eq 'Tenant' -and -not $Tenant)) {
            throw 'The selected access subject must be explicitly enabled.'
        }
        if ($PSCmdlet.ShouldProcess("$TunnelId access (omitted ID uses last-used tunnel)", 'Add access rule')) {
            if ($Anonymous -and -not $Deny) { Write-DevTunnelAnonymousWarning }
            Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command access, create -Parameters $PSBoundParameters -Json)
        }
    }
}
