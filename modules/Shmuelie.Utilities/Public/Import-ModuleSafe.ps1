function Import-ModuleSafe {
    <#
    .SYNOPSIS
    Import a PowerShell module if its path exists.
    .DESCRIPTION
    Checks whether the specified path exists before attempting to import the module.
    Silently does nothing if the path is not found.
    .PARAMETER Path
    The path to the module file or directory. The module is only imported if the path exists.
    .EXAMPLE
    Import-ModuleSafe 'D:\PowerShell\Modules\MyModule\MyModule.psd1'
    Imports the module if the file exists.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Import-ModuleSafe.html')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )
    if ((Test-Path -Path $Path) -eq $true) {
        Import-Module $Path
    }
}
