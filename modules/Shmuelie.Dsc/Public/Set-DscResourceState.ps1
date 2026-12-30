<#
.SYNOPSIS
    Invokes the 'set' operation on a specific DSC v3 resource.

.DESCRIPTION
    Invokes 'dsc --progress-format json resource set --output-format json',
    streams stderr progress JSON into native PowerShell Write-Progress calls,
    and returns a structured Shmuelie.Dsc.CommandResult object.

    When -WhatIf is specified, invokes dsc.exe with --what-if to perform a
    read-only preview without mutating system state. -Confirm gates mutating
    calls before invoking dsc.exe.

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
    Set-DscResourceState -Resource 'Shmuelie.Dsc/SavePSResource' -Properties @{ Name = 'Pester'; Path = 'C:\Modules' } -WhatIf
#>
function Set-DscResourceState {
    [CmdletBinding(DefaultParameterSetName = 'ByProperties', SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Dsc/Set-DscResourceState.html')]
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

    $isWhatIf = [bool]$WhatIfPreference
    $cliArgs = Build-DscResourceArguments -Subcommand 'set' -Resource $Resource `
        -RequiredVersion $RequiredVersion -Properties $Properties -File $File -WhatIfMode:$isWhatIf

    if (-not $isWhatIf) {
        if (-not $PSCmdlet.ShouldProcess($Resource, 'Set DSC v3 resource state')) {
            return
        }
    }

    Invoke-DscCliOperation -Operation 'resource set' -Arguments $cliArgs -TraceLevel $TraceLevel -WhatIfMode:$isWhatIf
}
