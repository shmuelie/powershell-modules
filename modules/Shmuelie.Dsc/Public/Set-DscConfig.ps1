<#
.SYNOPSIS
    Applies a DSC v3 configuration document.

.DESCRIPTION
    Invokes 'dsc --progress-format json config set --output-format json',
    streams stderr progress JSON into native PowerShell Write-Progress calls,
    and returns a structured Shmuelie.Dsc.CommandResult object.

    When -WhatIf is specified, invokes dsc.exe with --what-if to perform a
    read-only preview without mutating system state. -Confirm gates mutating
    calls before invoking dsc.exe.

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
    Set-DscConfig -File .\machine.dsc.yaml -WhatIf
#>
function Set-DscConfig {
    [CmdletBinding(DefaultParameterSetName = 'ByFile', SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Dsc/Set-DscConfig.html')]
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

    $isWhatIf = [bool]$WhatIfPreference
    $cliArgs = Build-DscConfigArguments -Subcommand 'set' -File $File -Document $Document `
        -Parameters $Parameters -ParametersFile $ParametersFile -SystemRoot $SystemRoot -WhatIfMode:$isWhatIf

    if (-not $isWhatIf) {
        $target = if ($File) { $File } else { 'inline DSC configuration' }
        if (-not $PSCmdlet.ShouldProcess($target, 'Apply DSC v3 configuration')) {
            return
        }
    }

    Invoke-DscCliOperation -Operation 'config set' -Arguments $cliArgs -TraceLevel $TraceLevel -WhatIfMode:$isWhatIf
}
