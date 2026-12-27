function Set-NvmProxy {
    <#
    .SYNOPSIS
        Sets proxy for nvm-windows downloads
    .DESCRIPTION
        Windows-only wrapper for 'nvm proxy' command provided by nvm-windows
    .PARAMETER Url
        The proxy URL. If not specified, shows current proxy setting
    .EXAMPLE
        Set-NvmProxy -Url "http://proxy.example.com:8080"
        Sets the proxy URL
    .EXAMPLE
        Set-NvmProxy
        Shows the current proxy setting
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Set-NvmProxy.html')]
    param(
        [Parameter()]
        [string]$Url
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($Url) {
        if ($PSCmdlet.ShouldProcess('nvm proxy', "Set to '$Url'")) {
            nvm proxy $Url
        }
    }
    else {
        nvm proxy
    }
}
