function Get-GitHubAccount {
    <#
    .SYNOPSIS
    List authenticated GitHub CLI (gh) accounts and host status.
    .DESCRIPTION
    Queries `gh auth status --json hosts` and returns typed account objects for
    each authenticated host and user without invoking interactive login.
    .PARAMETER Hostname
    Optional GitHub hostname to filter results (for example, 'github.com').
    .PARAMETER ActiveOnly
    Return only accounts currently marked active.
    .EXAMPLE
    Get-GitHubAccount
    Lists all configured GitHub CLI accounts across hosts.
    .EXAMPLE
    Get-GitHubAccount -Hostname github.com -ActiveOnly
    Returns the active account on github.com.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubAccount.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Get-GitHubAccount.html')]
    param(
        [string]$Hostname,
        [switch]$ActiveOnly
    )

    if (-not [string]::IsNullOrEmpty($Hostname)) {
        Assert-GitHubHostname -Hostname $Hostname
    }

    $args = [System.Collections.Generic.List[string]]::new()
    $args.Add('auth')
    $args.Add('status')
    $args.Add('--json')
    $args.Add('hosts')
    if (-not [string]::IsNullOrEmpty($Hostname)) {
        $args.Add('--hostname')
        $args.Add($Hostname)
    }

    $result = Invoke-GitHubCli -Arguments $args.ToArray() -AllowedExitCodes @(0, 1) -Sensitive
    if ([string]::IsNullOrWhiteSpace($result.StdOut)) {
        return
    }

    $payload = ConvertFrom-GitHubJsonOutput -Json $result.StdOut
    if ($null -eq $payload -or $null -eq $payload.hosts) {
        return
    }

    foreach ($hostProp in $payload.hosts.PSObject.Properties) {
        $hostNameValue = $hostProp.Name
        if (-not [string]::IsNullOrEmpty($Hostname) -and $hostNameValue -ine $Hostname) {
            continue
        }
        foreach ($entry in @($hostProp.Value)) {
            $isActive = [bool]$entry.active
            if ($ActiveOnly -and -not $isActive) {
                continue
            }
            $scopes = @()
            if ($null -ne $entry.scopes) {
                if ($entry.scopes -is [string]) {
                    $scopes = @($entry.scopes -split ',' | ForEach-Object { $_.Trim().Trim("'") } | Where-Object { $_ })
                } else {
                    $scopes = @($entry.scopes)
                }
            }
            [PSCustomObject]@{
                PSTypeName  = 'Shmuelie.GitHub.Account'
                Hostname    = $hostNameValue
                Login       = [string]$entry.login
                Active      = $isActive
                State       = [string]$entry.state
                TokenSource = [string]$entry.tokenSource
                GitProtocol = [string]$entry.gitProtocol
                Scopes      = $scopes
            }
        }
    }
}
