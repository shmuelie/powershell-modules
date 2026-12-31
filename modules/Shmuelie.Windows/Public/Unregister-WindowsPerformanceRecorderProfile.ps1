function Unregister-WindowsPerformanceRecorderProfile {
    <#
    .SYNOPSIS
    Removes registered WPR profile aliases.
    .DESCRIPTION
    Removes one or more WPR profile aliases from the user configuration file.
    .PARAMETER Name
    Alias name to remove. Accepts pipeline input by property name.
    .EXAMPLE
    Unregister-WindowsPerformanceRecorderProfile -Name TeamCpu
    Removes the TeamCpu alias.
    .EXAMPLE
    Get-WindowsPerformanceRecorderProfile -Name Team* | Unregister-WindowsPerformanceRecorderProfile
    Removes aliases from pipeline input.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Unregister-WindowsPerformanceRecorderProfile.html
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Unregister-WindowsPerformanceRecorderProfile.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [Alias('ProfileName')]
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
        [ValidateNotNullOrWhiteSpace()]
        [string[]]$Name
    )

    begin {
        $aliases = Read-WprProfileAliases
        $hasUpdates = $false
    }

    process {
        foreach ($aliasName in $Name) {
            Assert-WprProfileAliasName -Name $aliasName

            if (-not $aliases.Contains($aliasName)) {
                $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                    [System.Management.Automation.ItemNotFoundException]::new("No WPR profile alias named '$aliasName' exists."),
                    'WprProfileAliasNotFound',
                    [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                    $aliasName))
                continue
            }

            $path = [string]$aliases[$aliasName]
            if ($PSCmdlet.ShouldProcess("$aliasName -> $path", 'Unregister WPR profile alias')) {
                $null = $aliases.Remove($aliasName)
                $hasUpdates = $true
            }
        }
    }

    end {
        if ($hasUpdates) {
            Write-WprProfileAliases -Aliases $aliases
        }
    }
}
