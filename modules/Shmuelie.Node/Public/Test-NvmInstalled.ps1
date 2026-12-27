function Test-NvmInstalled {
    <#
    .SYNOPSIS
        Tests if nvm-windows is installed and available
    .DESCRIPTION
        Windows-only check for the nvm-windows command in the system
    .EXAMPLE
        Test-NvmInstalled
        Returns $true if nvm is installed, $false otherwise
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Test-NvmInstalled.html')]
    param()
    

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name
    try {
        $null = Get-Command nvm -ErrorAction Stop
        return $true
    }
    catch {
        Write-Warning "nvm is not installed or not in PATH. Install from: https://github.com/coreybutler/nvm-windows"
        return $false
    }
}
