function Set-NvmNodeMirror {
    <#
    .SYNOPSIS
        Sets the Node.js download mirror for nvm-windows
    .DESCRIPTION
        Windows-only wrapper for 'nvm node_mirror' command provided by nvm-windows
    .PARAMETER Url
        The mirror URL. If not specified, shows current mirror
    .EXAMPLE
        Set-NvmNodeMirror -Url "https://nodejs.org/dist/"
        Sets the Node.js download mirror for nvm-windows
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Set-NvmNodeMirror.html')]
    param(
        [Parameter()]
        [string]$Url
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($Url) {
        if ($PSCmdlet.ShouldProcess('nvm node_mirror', "Set to '$Url'")) {
            nvm node_mirror $Url
        }
    }
    else {
        nvm node_mirror
    }
}
