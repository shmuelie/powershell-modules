function New-PathVariable {
    <#
    .SYNOPSIS
    Create a global constant variable if the given path exists.
    .DESCRIPTION
    Validates that the path exists before creating the variable via New-GlobalConstant.
    By default, AllScope is not set so child functions can safely define local
    variables with the same name.
    .PARAMETER Name
    The name of the variable to create.
    .PARAMETER Path
    The filesystem path to validate and assign. Variable is only created if the path exists.
    .PARAMETER AllScope
    Forward -AllScope to New-GlobalConstant so the constant is copied into every
    child scope.
    .EXAMPLE
    New-PathVariable 'RepoRoot' 'D:\source\repos'
    Creates a global constant RepoRoot if the path exists.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/New-PathVariable.html')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [string]$Path,

        [switch]$AllScope
    )
    if ($null -ne $Path -and (Test-Path -Path $Path) -eq $true) {
        New-GlobalConstant -Name $Name -Value $Path -AllScope:$AllScope
    }
}
