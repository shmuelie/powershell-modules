<#
.SYNOPSIS
    Lists or searches available DSC v3 resources.

.DESCRIPTION
    Invokes 'dsc --progress-format json resource list --output-format json',
    streams stderr progress JSON into native PowerShell Write-Progress calls,
    parses NDJSON output lines, and returns a structured
    Shmuelie.Dsc.CommandResult object.

.PARAMETER Name
    Optional wildcard resource name filter (defaults to '*').

.PARAMETER Adapter
    Optional DSC adapter filter.

.PARAMETER Description
    Optional keyword to search in resource descriptions.

.PARAMETER Tags
    Optional tag filter.

.PARAMETER TraceLevel
    Optional DSC trace level (error, warn, info, debug, trace).

.EXAMPLE
    Find-DscResource -Name 'Shmuelie.Dsc/*'
#>
function Find-DscResource {
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Dsc/Find-DscResource.html')]
    param(
        [Parameter(Position = 0)]
        [Alias('Type')]
        [string]$Name = '*',

        [string]$Adapter = '',
        [string]$Description = '',
        [string]$Tags = '',

        [ValidateSet('error', 'warn', 'info', 'debug', 'trace')]
        [string]$TraceLevel = ''
    )

    $cliArgs = [System.Collections.Generic.List[string]]::new()
    $cliArgs.Add('resource')
    $cliArgs.Add('list')
    if (-not [string]::IsNullOrWhiteSpace($Adapter)) {
        $cliArgs.Add('--adapter')
        $cliArgs.Add($Adapter)
    }
    if (-not [string]::IsNullOrWhiteSpace($Description)) {
        $cliArgs.Add('--description')
        $cliArgs.Add($Description)
    }
    if (-not [string]::IsNullOrWhiteSpace($Tags)) {
        $cliArgs.Add('--tags')
        $cliArgs.Add($Tags)
    }
    $cliArgs.Add('--output-format')
    $cliArgs.Add('json')
    if (-not [string]::IsNullOrWhiteSpace($Name) -and $Name -ne '*') {
        $cliArgs.Add($Name)
    }

    Invoke-DscCliOperation -Operation 'resource list' -Arguments $cliArgs.ToArray() -TraceLevel $TraceLevel -ExpectJsonLines -AllowEmptyJsonLines
}
