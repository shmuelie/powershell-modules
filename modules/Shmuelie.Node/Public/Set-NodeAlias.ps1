function Set-NodeAlias {
    <#
    .SYNOPSIS
        Sets an alias for a Node.js version on Windows with nvm-windows
    .DESCRIPTION
        Windows-only wrapper for 'nvm alias' command provided by nvm-windows
    .PARAMETER Name
        The alias name
    .PARAMETER Version
        The Node.js version to alias
    .EXAMPLE
        Set-NodeAlias -Name default -Version 18.17.0
        Creates an alias 'default' for Node.js version 18.17.0
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Set-NodeAlias.html')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        
        [Parameter(Mandatory = $true)]
        [string]$Version
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($PSCmdlet.ShouldProcess("Alias '$Name' -> $Version", 'Set')) {
        & nvm alias $Name $Version
        if ($LASTEXITCODE -eq 0) {
            Reset-NodePredictorCache
        }
    }
}
