function Get-NvmRoot {
    <#
    .SYNOPSIS
        Shows the nvm-windows installation root directory
    .DESCRIPTION
        Windows-only wrapper for 'nvm root' command provided by nvm-windows
    .PARAMETER Path
        If specified, sets a new root directory
    .EXAMPLE
        Get-NvmRoot
        Shows the current nvm root directory
    .EXAMPLE
        Get-NvmRoot -Path "C:\nvm"
        Sets a new nvm root directory
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Get-NvmRoot.html')]
    param(
        [Parameter()]
        [string]$Path
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($Path) {
        if ($PSCmdlet.ShouldProcess('nvm root', "Set to '$Path'")) {
            nvm root $Path
        }
    }
    else {
        nvm root
    }
}
