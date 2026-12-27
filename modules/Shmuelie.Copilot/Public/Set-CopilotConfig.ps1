function Set-CopilotConfig {
    <#
    .SYNOPSIS
        Set or append a GitHub Copilot CLI configuration setting.
    .DESCRIPTION
        Wraps 'copilot config [--repo|--local] <key> [--] <value>' to set a
        scalar setting or append an item to a list setting. Automatically
        inserts '--' before values starting with '-' so flag-like values are
        passed safely.
    .PARAMETER Key
        Setting key in dot notation (e.g., 'theme' or 'footer.showQuota').
    .PARAMETER Value
        Value to set or append.
    .PARAMETER Scope
        Configuration scope: Global (default), Repo, or Local.
    .EXAMPLE
        Set-CopilotConfig -Key footer.showQuota -Value off
        Disables quota display in the Copilot CLI footer.
    .EXAMPLE
        Set-CopilotConfig -Key powershellFlags -Value '-NoProfile'
        Appends a dash-prefixed value safely using '--'.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Set-CopilotConfig.html')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Key,

        [Parameter(Position = 1, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Value,

        [ValidateSet('Global', 'Repo', 'Local')]
        [string]$Scope = 'Global'
    )

    Assert-CopilotShimArgument -Value $Key -ParameterName 'Key' -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
    Assert-CopilotShimTextArgument -Value $Value -ParameterName 'Value'

    $cliArgs = @('config') + @(Get-CopilotConfigScopeArguments -Scope $Scope) + @($Key)
    if ($Value.StartsWith('-', [System.StringComparison]::Ordinal)) {
        $cliArgs += '--'
    }
    $cliArgs += $Value

    if ($PSCmdlet.ShouldProcess("$Key ($Scope)", "copilot config set '$Value'")) {
        $result = Invoke-CopilotCliCapture -Arguments $cliArgs
        if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
            Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
        } else {
            Invoke-CopilotPredictorCacheInvalidation
        }
    }
}
