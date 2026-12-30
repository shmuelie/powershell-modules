<#
.SYNOPSIS
    Invokes the 'get' operation on a specific DSC v3 resource.

.DESCRIPTION
    Invokes 'dsc --progress-format json resource get --output-format json',
    streams stderr progress JSON into native PowerShell Write-Progress calls,
    and returns a structured Shmuelie.Dsc.CommandResult object.

.PARAMETER Resource
    Fully qualified DSC v3 resource type name.

.PARAMETER RequiredVersion
    Optional semantic version requirement (for example, '^1.0').

.PARAMETER Properties
    Resource input properties as a hashtable/dictionary or JSON/YAML string.

.PARAMETER File
    Path to a JSON or YAML file containing resource input properties.

.PARAMETER All
    Retrieve all instances of the resource (NDJSON output).

.PARAMETER TraceLevel
    Optional DSC trace level (error, warn, info, debug, trace).

.EXAMPLE
    Get-DscResourceState -Resource 'Shmuelie.Dsc/SavePSResource' -Properties @{ Name = 'Pester'; Path = 'C:\Modules' }
#>
function Get-DscResourceState {
    [CmdletBinding(DefaultParameterSetName = 'ByProperties', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Dsc/Get-DscResourceState.html')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [Alias('Type')]
        [string]$Resource,

        [string]$RequiredVersion = '',

        [Parameter(ParameterSetName = 'ByProperties')]
        [object]$Properties,

        [Parameter(ParameterSetName = 'ByFile')]
        [string]$File = '',

        [Parameter(ParameterSetName = 'All')]
        [switch]$All,

        [ValidateSet('error', 'warn', 'info', 'debug', 'trace')]
        [string]$TraceLevel = ''
    )

    $cliArgs = Build-DscResourceArguments -Subcommand 'get' -Resource $Resource `
        -RequiredVersion $RequiredVersion -Properties $Properties -File $File -All:$All
    Invoke-DscCliOperation -Operation 'resource get' -Arguments $cliArgs -TraceLevel $TraceLevel `
        -ExpectJsonLines:$All -AllowEmptyJsonLines:$All
}
