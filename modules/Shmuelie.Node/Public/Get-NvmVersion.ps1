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
    [CmdletBinding()]
    param()
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    nvm version
}
