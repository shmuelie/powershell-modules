function Get-WindowsPerformanceRecorderProfile {
    <#
    .SYNOPSIS
    Gets registered WPR profile aliases.
    .DESCRIPTION
    Reads user-defined WPR profile aliases from JSON configuration and returns
    typed alias records.
    .PARAMETER Name
    Optional alias name filter. Supports wildcard matching.
    .EXAMPLE
    Get-WindowsPerformanceRecorderProfile
    Lists all registered WPR profile aliases.
    .EXAMPLE
    Get-WindowsPerformanceRecorderProfile -Name Team*
    Lists aliases whose names start with Team.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Get-WindowsPerformanceRecorderProfile.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Get-WindowsPerformanceRecorderProfile.html')]
    param(
        [Parameter(Position = 0)]
        [ArgumentCompleter({
                param($commandName, $parameterName, $wordToComplete, $commandAst, $boundParameters)
                $module = Get-Module -Name Shmuelie.Windows
                if ($module) {
                    & $module {
                        param($word)
                        Get-WprProfileAliasCompletions -WordToComplete $word
                    } $wordToComplete
                }
            })]
        [string[]]$Name
    )

    process {
        $aliases = Read-WprProfileAliases
        if ($aliases.Count -eq 0) {
            return
        }

        $filters = if ($PSBoundParameters.ContainsKey('Name')) { $Name } else { @('*') }
        foreach ($aliasName in @($aliases.Keys) | Sort-Object) {
            $include = $false
            foreach ($filter in $filters) {
                if ($aliasName -like $filter) {
                    $include = $true
                    break
                }
            }
            if (-not $include) {
                continue
            }

            New-WprProfileAliasObject -Name $aliasName -Path ([string]$aliases[$aliasName])
        }
    }
}
