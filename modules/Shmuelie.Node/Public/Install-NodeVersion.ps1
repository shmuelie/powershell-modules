function Install-NodeVersion {
    <#
    .SYNOPSIS
        Installs a specific Node.js version on Windows with nvm-windows
    .DESCRIPTION
        Windows-only wrapper for 'nvm install' command provided by nvm-windows
    .PARAMETER Version
        The Node.js version to install (e.g., '18.17.0', 'latest', 'lts')
    .PARAMETER Architecture
        The architecture to install (32 or 64 bit). Defaults to system architecture
    .EXAMPLE
        Install-NodeVersion -Version 18.17.0
        Installs Node.js version 18.17.0
    .EXAMPLE
        Install-NodeVersion -Version latest
        Installs the latest Node.js version
    .EXAMPLE
        Install-NodeVersion -Version lts -Architecture 64
        Installs the latest LTS version for 64-bit
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Install-NodeVersion.html')]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Version,
        
        [Parameter()]
        [ValidateSet('32', '64')]
        [string]$Architecture
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    $arguments = @('install', $Version)
    if ($Architecture) {
        $arguments += $Architecture
    }
    
    if ($PSCmdlet.ShouldProcess("Node.js version $Version", 'Install')) {
        & nvm @arguments
        if ($LASTEXITCODE -eq 0) {
            Reset-NodePredictorCache
        }
    }
}
