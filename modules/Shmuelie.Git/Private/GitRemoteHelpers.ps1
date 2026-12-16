function Get-GitFetchParseEnvironment {
    <#
    .SYNOPSIS
    Return locale environment variables that keep parsed git fetch output stable.
    #>
    [OutputType([hashtable])]
    [CmdletBinding()]
    param([hashtable]$Environment)

    $merged = @{}
    if ($Environment) {
        foreach ($key in $Environment.Keys) {
            $merged[$key] = $Environment[$key]
        }
    }
    $merged['LC_ALL'] = 'C'
    $merged['LANG'] = 'C'
    $merged
}

function Invoke-GitHubTokenedFetch {
    <#
    .SYNOPSIS
    Fetch a single remote using a gh account that can access it.
    .DESCRIPTION
    Tries candidate accounts in priority order (explicit mapping, then the
    session-cached winner, then the host's active account, then the rest),
    acquiring each account's token and running git with GH_TOKEN/GH_HOST set on
    the child only. Stops at the first success (caching it) or at a non-auth
    error; keeps trying on auth/access failures. Never changes the active
    account. Returns a GitInvocationResult.
    #>
    [OutputType('GitInvocationResult')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][psobject]$Plan
    )

    $gitHost = $Plan.Info.Host

    # Build the ordered, de-duplicated candidate list.
    $ordered = [System.Collections.Generic.List[string]]::new()
    $add = {
        param($name)
        if ($name -and -not ($ordered -contains $name)) { $ordered.Add($name) }
    }
    & $add $Plan.Explicit
    & $add $Plan.Cached
    foreach ($a in ($Plan.HostAccounts | Where-Object Active)) { & $add $a.Account }
    foreach ($a in $Plan.HostAccounts) { & $add $a.Account }

    $last = $null
    foreach ($account in $ordered) {
        $token = Get-GitHubAccountToken -HostName $gitHost -Account $account
        if (-not $token) { continue }

        $result = Invoke-GitWithEnvironment -Arguments $Arguments -Environment (Get-GitFetchParseEnvironment @{
                GH_TOKEN            = $token
                GH_HOST             = $gitHost
                # The fallback deliberately fetches with accounts that may be denied;
                # forbid any interactive credential prompt so a redirected git can
                # never hang and a denied account fails fast to the next candidate.
                GIT_TERMINAL_PROMPT = '0'
                GCM_INTERACTIVE     = 'never'
            })
        $last = $result

        if ($result.ExitCode -eq 0) {
            $script:GitHubAccountCache[$Plan.CacheKey] = $account
            Write-Verbose "Fetched $($Plan.CacheKey) using gh account '$account'."
            return $result
        }

        if (-not (Test-GitHubAuthFailure -Output $result.Output)) {
            # A real error (not an access problem) — don't burn other accounts.
            return $result
        }
        Write-Verbose "gh account '$account' cannot access $($Plan.CacheKey); trying next."
    }

    if ($null -ne $last) { return $last }

    # No usable token for any candidate: fall back to a plain fetch so behavior
    # matches a machine where account resolution never engaged.
    Invoke-GitWithEnvironment -Arguments $Arguments -Environment (Get-GitFetchParseEnvironment)
}
