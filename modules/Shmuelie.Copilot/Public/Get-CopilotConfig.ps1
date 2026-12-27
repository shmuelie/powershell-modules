function Get-CopilotConfig {
    <#
    .SYNOPSIS
        Read GitHub Copilot CLI configuration settings.
    .DESCRIPTION
        Lists Copilot CLI settings from 'copilot config --list --json' as typed
        CopilotConfigSetting objects (Key, Value, Scope), or reads a single
        dot-notation setting key via 'copilot config <key>'. Use -Scope to
        target Global (user settings, default), Repo (.github/copilot/settings.json),
        or Local (.github/copilot/settings.local.json).
    .PARAMETER Name
        Wildcard filter applied to setting keys when listing settings. Defaults
        to '*'.
    .PARAMETER Key
        Exact dot-notation setting key to query directly (e.g., 'theme' or
        'footer.showQuota').
    .PARAMETER Scope
        Configuration scope: Global (default), Repo, or Local.
    .EXAMPLE
        Get-CopilotConfig
        Lists all user-scope Copilot CLI configuration settings.
    .EXAMPLE
        Get-CopilotConfig -Key footer.showQuota
        Reads the footer.showQuota setting value.
    .EXAMPLE
        Get-CopilotConfig -Scope Repo -Name 'auto*'
        Lists repository settings whose key starts with 'auto'.
    #>
    [OutputType('CopilotConfigSetting', [string])]
    [CmdletBinding(DefaultParameterSetName = 'List', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotConfig.html')]
    param(
        [Parameter(ParameterSetName = 'List', Position = 0)]
        [string]$Name = '*',

        [Parameter(ParameterSetName = 'ByKey', Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Key,

        [ValidateSet('Global', 'Repo', 'Local')]
        [string]$Scope = 'Global'
    )

    $scopeArgs = @(Get-CopilotConfigScopeArguments -Scope $Scope)

    if ($PSCmdlet.ParameterSetName -eq 'ByKey') {
        Assert-CopilotShimArgument -Value $Key -ParameterName 'Key' -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
        $cliArgs = @('config') + $scopeArgs + @($Key)
        $result = Invoke-CopilotCliCapture -Arguments $cliArgs
        if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
            Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
            return
        }
        $result.Output
        return
    }

    $cliArgs = @('config') + $scopeArgs + @('--list', '--json')
    $result = Invoke-CopilotCliCapture -Arguments $cliArgs
    if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
        Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
        return
    }

    try {
        $settings = @(ConvertFrom-CopilotConfigListJson -Output $result.Output -Scope $Scope)
    } catch {
        $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
            $_.Exception,
            'CopilotDiscoveryInvalidResult',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            ($result.Output -join [Environment]::NewLine)))
        return
    }

    foreach ($setting in $settings) {
        if ($setting.Key -like $Name) {
            $setting
        }
    }
}
