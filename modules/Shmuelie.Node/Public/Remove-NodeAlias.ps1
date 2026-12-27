function Remove-NodeAlias {
    <#
    .SYNOPSIS
        Removes an alias for a Node.js version on Windows with nvm-windows
    .DESCRIPTION
        Windows-only wrapper for 'nvm unalias' command provided by nvm-windows
    .PARAMETER Name
        The alias name to remove
    .EXAMPLE
        Remove-NodeAlias -Name default
        Removes the 'default' alias
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Remove-NodeAlias.html')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name
    )
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    if ($PSCmdlet.ShouldProcess("Alias '$Name'", "Remove")) {
        & nvm unalias $Name
        if ($LASTEXITCODE -eq 0) {
            Reset-NodePredictorCache
        }
    }
}
