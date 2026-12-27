function Enable-Nvm {
    <#
    .SYNOPSIS
        Enables nvm-windows management
    .DESCRIPTION
        Windows-only wrapper for 'nvm on' command provided by nvm-windows
    .EXAMPLE
        Enable-Nvm
        Enables nvm to manage Node.js versions
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Enable-Nvm.html')]
    param()
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($PSCmdlet.ShouldProcess('nvm', 'Enable')) {
        nvm on
    }
}
