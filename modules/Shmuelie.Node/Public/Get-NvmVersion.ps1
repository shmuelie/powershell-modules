function Get-NvmVersion {
    <#
    .SYNOPSIS
        Shows the nvm-windows version
    .DESCRIPTION
        Windows-only wrapper for 'nvm version' command provided by nvm-windows
    .EXAMPLE
        Get-NvmVersion
        Shows the current nvm for Windows version
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Get-NvmVersion.html')]
    param()
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    nvm version
}
