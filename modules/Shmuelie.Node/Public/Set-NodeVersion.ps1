function Set-NodeVersion {
    <#
    .SYNOPSIS
        Switches to a specific Node.js version on Windows with nvm-windows
    .DESCRIPTION
        Windows-only wrapper for 'nvm use' command provided by nvm-windows
    .PARAMETER Version
        The Node.js version to use
    .PARAMETER Architecture
        The architecture to use (32 or 64 bit)
    .PARAMETER Latest
        Switch to the newest available Node.js version.
    .EXAMPLE
        Set-NodeVersion -Version 18.17.0
        Switches to Node.js version 18.17.0
    .EXAMPLE
        Set-NodeVersion -Version 16.20.1 -Architecture 64
        Switches to Node.js version 16.20.1 64-bit
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Set-NodeVersion.html')]
    param(
        [Parameter(Mandatory = $true, Position = 0, ParameterSetName = 'ExplicitVersion')]
        [string]$Version,
        
        [Parameter(ParameterSetName = 'ExplicitVersion')]
        [ValidateSet('32', '64')]
        [string]$Architecture,

        [Parameter(ParameterSetName = 'LatestVersion')]
        [switch]$Latest
    )


    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($Latest) {
        $Version = 'newest'
    }
    
    $arguments = @('use', $Version)
    if ($Architecture) {
        $arguments += $Architecture
    }
    
    if ($PSCmdlet.ShouldProcess("Node.js version $Version", 'Use')) {
        & nvm @arguments
        if ($LASTEXITCODE -eq 0) {
            Reset-NodePredictorCache
        }
    }
}
