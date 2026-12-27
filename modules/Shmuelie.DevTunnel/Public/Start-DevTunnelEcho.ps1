function Start-DevTunnelEcho {
    <#
    .SYNOPSIS
        Start a foreground diagnostic echo server, bound to loopback by default.
    .EXAMPLE
        Start-DevTunnelEcho -Protocol http -PortNumber 8080
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Start-DevTunnelEcho.html')]
    param(
        [ValidateSet('http', 'https', 'ssh', 'tcp', 'udp')][string]$Protocol = 'http',
        [Parameter(Mandatory)][ValidateRange(1, 65535)][int]$PortNumber,
        [ValidateScript({ $null = [System.Net.IPAddress]::Parse($_); $true })][string]$Interface = '127.0.0.1'
    )
    if ($PSCmdlet.ShouldProcess("${Interface}:$PortNumber", 'Start foreground echo server')) {
        Invoke-DevTunnelCommand -Arguments @('echo', $Protocol, "--port=$PortNumber", "--interface=$Interface") -Stream
    }
}
