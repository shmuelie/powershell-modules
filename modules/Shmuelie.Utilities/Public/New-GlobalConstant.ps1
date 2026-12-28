function New-GlobalConstant {
    <#
    .SYNOPSIS
    Create a global constant variable.
    .DESCRIPTION
    Creates a variable with the Constant option in the Global scope. By default,
    AllScope is not set so child functions can safely shadow the name with local
    variables while still reading the global constant dynamically. Pass
    -AllScope to propagate the constant into every child scope.
    .PARAMETER Name
    The name of the variable to create.
    .PARAMETER Value
    The value to assign to the variable.
    .PARAMETER AllScope
    Also apply the AllScope option so the constant is copied into every child
    scope and cannot be shadowed locally.
    .EXAMPLE
    New-GlobalConstant 'MyConst' 42
    Creates a global constant variable named MyConst with value 42.
    .EXAMPLE
    New-GlobalConstant 'MyConst' 42 -AllScope
    Creates a global constant variable named MyConst with both Constant and AllScope options.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/New-GlobalConstant.html')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        $Value,

        [switch]$AllScope
    )
    $options = if ($AllScope) {
        [System.Management.Automation.ScopedItemOptions]::Constant -bor [System.Management.Automation.ScopedItemOptions]::AllScope
    } else {
        [System.Management.Automation.ScopedItemOptions]::Constant
    }
    New-Variable -Name $Name -Value $Value -Option $options -Scope Global
}
