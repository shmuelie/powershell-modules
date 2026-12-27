function Uninstall-NodeVersion {
    <#
    .SYNOPSIS
        Uninstalls a specific Node.js version on Windows with nvm-windows
    .DESCRIPTION
        Windows-only wrapper for 'nvm uninstall' command provided by nvm-windows
    .PARAMETER Version
        The Node.js version to uninstall
    .EXAMPLE
        Uninstall-NodeVersion -Version 14.17.0
        Uninstalls Node.js version 14.17.0
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Uninstall-NodeVersion.html')]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Version
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($PSCmdlet.ShouldProcess("Node.js version $Version", "Uninstall")) {
        & nvm uninstall $Version
        if ($LASTEXITCODE -eq 0) {
            Reset-NodePredictorCache
        }
    }
}
