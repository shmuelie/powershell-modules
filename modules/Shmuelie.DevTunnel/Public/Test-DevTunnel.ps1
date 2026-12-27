function Test-DevTunnel {
    <#
    .SYNOPSIS
        Send foreground diagnostic messages to an explicit echo server URI.
    .DESCRIPTION
        Streams CLI text rather than returning a Boolean connectivity result.
        Cancel the pipeline to stop sending messages.
    .EXAMPLE
        Test-DevTunnel -Uri http://localhost:8080 -Size 64 -Interval 1000
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DevTunnel/Test-DevTunnel.html')]
    param(
        [Parameter(Mandatory)][ValidateScript({
            if (-not $_.IsAbsoluteUri -or $_.Scheme -notin 'http', 'https', 'ws', 'wss', 'tcp', 'udp', 'ssh' -or $_.UserInfo) {
                throw 'Specify an absolute echo server URI without embedded credentials.'
            }
            $true
        })][uri]$Uri,
        [ValidateRange(1, [int]::MaxValue)][int]$Size,
        [ValidateRange(1, [int]::MaxValue)][int]$Interval
    )
    if ($PSCmdlet.ShouldProcess($Uri.AbsoluteUri, 'Send diagnostic messages')) {
        Invoke-DevTunnelCommand -Arguments (New-DevTunnelArguments -Command @('ping', $Uri.AbsoluteUri) -Parameters $PSBoundParameters) -Stream
    }
}
