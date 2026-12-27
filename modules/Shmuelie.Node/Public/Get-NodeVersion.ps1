function Get-NodeVersion {
    <#
    .SYNOPSIS
        Lists installed Node.js versions or shows current version on Windows with nvm-windows
    .DESCRIPTION
        Windows-only wrapper for 'nvm list' and 'nvm current' commands provided by nvm-windows
    .PARAMETER Current
        If specified, shows only the currently active Node.js version
    .PARAMETER Available
        If specified, shows available Node.js versions for download
    .EXAMPLE
        Get-NodeVersion
        Lists all installed Node.js versions
    .EXAMPLE
        Get-NodeVersion -Current
        Shows the currently active Node.js version
    .EXAMPLE
        Get-NodeVersion -Available
        Lists available Node.js versions for download
    #>
    [CmdletBinding(DefaultParameterSetName = 'List', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Get-NodeVersion.html')]
    param(
        [Parameter(ParameterSetName = 'Current')]
        [switch]$Current,
        
        [Parameter(ParameterSetName = 'Available')]
        [switch]$Available
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($Current) {
        nvm current
    }
    elseif ($Available) {
        nvm list available
    }
    else {
        nvm list
    }
}
