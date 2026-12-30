<#
.SYNOPSIS
    Invokes the 'test' operation on a specific DSC v3 resource.

.DESCRIPTION
    Invokes 'dsc --progress-format json resource test --output-format json',
    streams stderr progress JSON into native PowerShell Write-Progress calls,
    and returns a structured Shmuelie.Dsc.CommandResult object.

.PARAMETER Resource
    Fully qualified DSC v3 resource type name.

.PARAMETER RequiredVersion
    Optional semantic version requirement.

.PARAMETER Properties
    Desired resource properties as a hashtable/dictionary or JSON/YAML string.

.PARAMETER File
    Path to a JSON or YAML file containing desired resource properties.

.PARAMETER TraceLevel
    Optional DSC trace level (error, warn, info, debug, trace).

.EXAMPLE
    Test-DscResourceState -Resource 'Shmuelie.Dsc/SavePSResource' -Properties @{ Name = 'Pester'; Path = 'C:\Modules' }
#>
function Test-DscResourceState {
    [CmdletBinding(DefaultParameterSetName = 'ByProperties', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Dsc/Test-DscResourceState.html')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [Alias('Type')]
        [string]$Resource,

        [string]$RequiredVersion = '',

        [Parameter(ParameterSetName = 'ByProperties')]
        [object]$Properties,

        [Parameter(ParameterSetName = 'ByFile')]
        [string]$File = '',

        [ValidateSet('error', 'warn', 'info', 'debug', 'trace')]
        [string]$TraceLevel = ''
    )

    $cliArgs = Build-DscResourceArguments -Subcommand 'test' -Resource $Resource `
        -RequiredVersion $RequiredVersion -Properties $Properties -File $File
    Invoke-DscCliOperation -Operation 'resource test' -Arguments $cliArgs -TraceLevel $TraceLevel
}
