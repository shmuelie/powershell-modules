function Set-NvmNpmMirror {
    <#
    .SYNOPSIS
        Sets the npm download mirror for nvm-windows
    .DESCRIPTION
        Windows-only wrapper for 'nvm npm_mirror' command provided by nvm-windows
    .PARAMETER Url
        The mirror URL. If not specified, shows current mirror
    .EXAMPLE
        Set-NvmNpmMirror -Url "https://github.com/npm/cli/archive/"
        Sets the npm download mirror for nvm-windows
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Set-NvmNpmMirror.html')]
    param(
        [Parameter()]
        [string]$Url
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($Url) {
        if ($PSCmdlet.ShouldProcess('nvm npm_mirror', "Set to '$Url'")) {
            nvm npm_mirror $Url
        }
    }
    else {
        nvm npm_mirror
    }
}
