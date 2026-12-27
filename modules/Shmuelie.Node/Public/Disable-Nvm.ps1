function Disable-Nvm {
    <#
    .SYNOPSIS
        Disables nvm-windows management
    .DESCRIPTION
        Windows-only wrapper for 'nvm off' command provided by nvm-windows
    .EXAMPLE
        Disable-Nvm
        Disables nvm version management
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Disable-Nvm.html')]
    param()
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($PSCmdlet.ShouldProcess('nvm', 'Disable')) {
        nvm off
    }
}
