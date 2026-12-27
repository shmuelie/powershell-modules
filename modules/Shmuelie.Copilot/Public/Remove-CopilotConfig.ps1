function Remove-CopilotConfig {
    <#
    .SYNOPSIS
        Remove a GitHub Copilot CLI configuration key or one item from a list setting.
    .DESCRIPTION
        Wraps 'copilot config [--repo|--local] --rm <key> [[--] <value>]'.
        Omit -Value to remove the entire setting key, or supply -Value to
        remove a single item from a list setting.
    .PARAMETER Key
        Setting key in dot notation to remove.
    .PARAMETER Value
        Optional item value to remove from a list setting.
    .PARAMETER Scope
        Configuration scope: Global (default), Repo, or Local.
    .EXAMPLE
        Remove-CopilotConfig -Key theme
        Removes the theme setting from user configuration.
    .EXAMPLE
        Remove-CopilotConfig -Key allowedUrls -Value github.com
        Removes a single URL from the allowedUrls list setting.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Remove-CopilotConfig.html')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Key,

        [Parameter(Position = 1)]
        [ValidateNotNullOrEmpty()]
        [string]$Value,

        [ValidateSet('Global', 'Repo', 'Local')]
        [string]$Scope = 'Global'
    )

    Assert-CopilotShimArgument -Value $Key -ParameterName 'Key' -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
    $cliArgs = @('config') + @(Get-CopilotConfigScopeArguments -Scope $Scope) + @('--rm', $Key)
    if ($PSBoundParameters.ContainsKey('Value')) {
        Assert-CopilotShimTextArgument -Value $Value -ParameterName 'Value'
        if ($Value.StartsWith('-', [System.StringComparison]::Ordinal)) {
            $cliArgs += '--'
        }
        $cliArgs += $Value
    }

    $action = if ($PSBoundParameters.ContainsKey('Value')) { "copilot config --rm '$Value'" } else { 'copilot config --rm' }
    if ($PSCmdlet.ShouldProcess("$Key ($Scope)", $action)) {
        $result = Invoke-CopilotCliCapture -Arguments $cliArgs
        if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
            Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
        } else {
            Invoke-CopilotPredictorCacheInvalidation
        }
    }
}
