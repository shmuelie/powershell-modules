function Get-DevTunnelVersion {
    <#
    .SYNOPSIS
        Get the supported devtunnel CLI version and executable path.
    .EXAMPLE
        Get-DevTunnelVersion
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Get-DevTunnelVersion.html')]
    [OutputType('Shmuelie.DevTunnel.Version')]
    param()
    $filePath = Resolve-DevTunnelCli
    [pscustomobject]@{
        PSTypeName = 'Shmuelie.DevTunnel.Version'
        Version = Get-DevTunnelCliVersion -FilePath $filePath
        Path = $filePath
    }
}
