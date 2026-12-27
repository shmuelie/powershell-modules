<#
.SYNOPSIS
    Resolves includes, parameters, and expressions in a DSC v3 configuration document.

.DESCRIPTION
    Invokes 'dsc --progress-format json config resolve --output-format json',
    streams stderr progress JSON into native PowerShell Write-Progress calls,
    and returns a structured Shmuelie.Dsc.CommandResult object.

.PARAMETER File
    Path to a DSC v3 configuration document (YAML or JSON).

.PARAMETER Document
    Inline DSC v3 configuration document string (YAML or JSON).

.PARAMETER Parameters
    Configuration parameters as a hashtable/dictionary or JSON/YAML string.

.PARAMETER ParametersFile
    Path to a JSON or YAML parameters file.

.PARAMETER SystemRoot
    Optional operating system root path when targeting another OS root.

.PARAMETER TraceLevel
    Optional DSC trace level (error, warn, info, debug, trace).

.EXAMPLE
    Resolve-DscConfig -File .\machine.dsc.yaml
#>
function Resolve-DscConfig {
    [CmdletBinding(DefaultParameterSetName = 'ByFile', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Dsc/Resolve-DscConfig.html')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'ByFile', Position = 0)]
        [string]$File,

        [Parameter(Mandatory, ParameterSetName = 'ByInput')]
        [string]$Document,

        [object]$Parameters,
        [string]$ParametersFile = '',
        [string]$SystemRoot = '',

        [ValidateSet('error', 'warn', 'info', 'debug', 'trace')]
        [string]$TraceLevel = ''
    )

    $cliArgs = Build-DscConfigArguments -Subcommand 'resolve' -File $File -Document $Document `
        -Parameters $Parameters -ParametersFile $ParametersFile -SystemRoot $SystemRoot
    Invoke-DscCliOperation -Operation 'config resolve' -Arguments $cliArgs -TraceLevel $TraceLevel
}
