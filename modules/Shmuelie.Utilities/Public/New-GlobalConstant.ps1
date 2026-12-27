function New-GlobalConstant {
    <#
    .SYNOPSIS
    Create a global constant variable.
    .DESCRIPTION
    Creates a variable with Constant and AllScope options in the Global scope.
    .PARAMETER Name
    The name of the variable to create.
    .PARAMETER Value
    The value to assign to the variable.
    .EXAMPLE
    New-GlobalConstant 'MyConst' 42
    Creates a global constant variable named MyConst with value 42.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/New-GlobalConstant.html')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        $Value
    )
	New-Variable -Name $Name -Value $Value -Option Constant,AllScope -Scope Global
}
