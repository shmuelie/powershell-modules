function Switch-GitHubAccount {
    <#
    .SYNOPSIS
    Switch the active GitHub CLI (gh) account for a host.
    .DESCRIPTION
    Calls `gh auth switch` to change the globally active GitHub CLI account.
    Supports `-WhatIf` and `-Confirm`. For per-command account selection without
    mutating global CLI state, pass `-Account` to individual `Shmuelie.GitHub`
    cmdlets instead.
    .PARAMETER Account
    The authenticated GitHub login to activate.
    .PARAMETER Hostname
    Target GitHub hostname. Defaults to 'github.com'.
    .EXAMPLE
    Switch-GitHubAccount -Account octocat
    Switches the active github.com account to octocat.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Switch-GitHubAccount.html
    #>
    [CmdletBinding(
        SupportsShouldProcess,
        HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Switch-GitHubAccount.html'
    )]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipelineByPropertyName)]
        [Alias('Login', 'User')]
        [string]$Account,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Hostname = 'github.com'
    )

    process {
        Assert-GitHubOwner -Owner $Account -ParameterName 'Account'
        Assert-GitHubHostname -Hostname $Hostname

        if ($PSCmdlet.ShouldProcess("$Account@$Hostname", 'Switch active GitHub CLI account')) {
            $null = Invoke-GitHubCli -Arguments @('auth', 'switch', '--hostname', $Hostname, '--user', $Account) -Sensitive
            [PSCustomObject]@{
                PSTypeName = 'Shmuelie.GitHub.AccountSwitchResult'
                Hostname   = $Hostname
                Login      = $Account
                Switched   = $true
            }
        }
    }
}
