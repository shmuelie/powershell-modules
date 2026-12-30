$script:gitHubCompleterCache = @{}
$script:gitHubCompleterCacheTtlSeconds = 30

function Clear-GitHubCompleterCache {
    [CmdletBinding()]
    param()

    $script:gitHubCompleterCache = @{}
}

function Format-GitHubCompletionText {
    param([Parameter(Mandatory)][string]$Value)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput("_ $Value", [ref]$tokens, [ref]$errors)
    if ($errors.Count -eq 0 -and
        $ast.EndBlock.Statements.Count -eq 1 -and
        $ast.EndBlock.Statements[0] -is [System.Management.Automation.Language.PipelineAst] -and
        $ast.EndBlock.Statements[0].PipelineElements.Count -eq 1 -and
        $ast.EndBlock.Statements[0].PipelineElements[0] -is [System.Management.Automation.Language.CommandAst] -and
        $ast.EndBlock.Statements[0].PipelineElements[0].CommandElements.Count -eq 2 -and
        $ast.EndBlock.Statements[0].PipelineElements[0].Redirections.Count -eq 0 -and
        $ast.EndBlock.Statements[0].PipelineElements[0].CommandElements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
        $ast.EndBlock.Statements[0].PipelineElements[0].CommandElements[1].StringConstantType -eq [System.Management.Automation.Language.StringConstantType]::BareWord -and
        $ast.EndBlock.Statements[0].PipelineElements[0].CommandElements[1].Value -ceq $Value) {
        return $Value
    }

    return "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Value) + "'"
}

function Get-GitHubCachedCompletionValue {
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][scriptblock]$Loader
    )

    $now = [DateTimeOffset]::UtcNow
    if ($script:gitHubCompleterCache.ContainsKey($Key)) {
        $entry = $script:gitHubCompleterCache[$Key]
        if (($now - $entry.Timestamp).TotalSeconds -le $script:gitHubCompleterCacheTtlSeconds) {
            return $entry.Value
        }
    }

    try {
        $value = & $Loader
        $script:gitHubCompleterCache[$Key] = [PSCustomObject]@{
            Timestamp = $now
            Value     = $value
        }
        return $value
    } catch {
        return @()
    }
}

function Get-GitHubAccountCompletion {
    param(
        [string]$WordToComplete = '',
        [hashtable]$BoundParameters = @{}
    )

    try {
        $hostname = if ($BoundParameters -and $BoundParameters.ContainsKey('Hostname') -and -not [string]::IsNullOrWhiteSpace([string]$BoundParameters['Hostname'])) {
            [string]$BoundParameters['Hostname']
        } else {
            ''
        }
        $cacheKey = "accounts:$hostname"
        $accounts = @(Get-GitHubCachedCompletionValue -Key $cacheKey -Loader {
            $params = @{}
            if (-not [string]::IsNullOrWhiteSpace($hostname)) {
                $params['Hostname'] = $hostname
            }
            @(Get-GitHubAccount @params | Where-Object { $_.State -eq 'success' -and -not [string]::IsNullOrWhiteSpace($_.Login) })
        })

        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($acct in $accounts) {
            if ($acct.Login -like "$WordToComplete*" -and $seen.Add($acct.Login)) {
                $text = Format-GitHubCompletionText -Value $acct.Login
                $tooltip = "$($acct.Login) ($($acct.Hostname))$(if ($acct.Active) { ' [active]' } else { '' })"
                [System.Management.Automation.CompletionResult]::new($text, $acct.Login, 'ParameterValue', $tooltip)
            }
        }
    } catch {
        return
    }
}

function Get-GitHubHostnameCompletion {
    param(
        [string]$WordToComplete = ''
    )

    try {
        $hosts = @(Get-GitHubCachedCompletionValue -Key 'hosts' -Loader {
            $discovered = @(Get-GitHubAccount | ForEach-Object { $_.Hostname } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            if ($discovered.Count -eq 0) {
                @('github.com')
            } else {
                $discovered
            }
        })

        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($hostItem in $hosts) {
            if ($hostItem -like "$WordToComplete*" -and $seen.Add($hostItem)) {
                $text = Format-GitHubCompletionText -Value $hostItem
                [System.Management.Automation.CompletionResult]::new($text, $hostItem, 'ParameterValue', "GitHub host: $hostItem")
            }
        }
    } catch {
        return
    }
}

function Get-GitHubLabelCompletion {
    param(
        [string]$WordToComplete = '',
        [hashtable]$BoundParameters = @{}
    )

    try {
        $repo = if ($BoundParameters -and $BoundParameters.ContainsKey('Repository')) { [string]$BoundParameters['Repository'] } else { '' }
        $acct = if ($BoundParameters -and $BoundParameters.ContainsKey('Account')) { [string]$BoundParameters['Account'] } else { '' }
        $hostName = if ($BoundParameters -and $BoundParameters.ContainsKey('Hostname')) { [string]$BoundParameters['Hostname'] } else { '' }
        $cacheKey = "labels:$hostName|$acct|$repo"

        $labels = @(Get-GitHubCachedCompletionValue -Key $cacheKey -Loader {
            $params = @{ Limit = 100 }
            if (-not [string]::IsNullOrWhiteSpace($repo)) { $params['Repository'] = $repo }
            if (-not [string]::IsNullOrWhiteSpace($acct)) { $params['Account'] = $acct }
            if (-not [string]::IsNullOrWhiteSpace($hostName)) { $params['Hostname'] = $hostName }
            @(Get-GitHubLabel @params)
        })

        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($label in $labels) {
            $name = [string]$label.Name
            if (-not [string]::IsNullOrWhiteSpace($name) -and $name -like "$WordToComplete*" -and $seen.Add($name)) {
                $text = Format-GitHubCompletionText -Value $name
                $desc = if (-not [string]::IsNullOrWhiteSpace([string]$label.Description)) { [string]$label.Description } else { "Label: $name" }
                [System.Management.Automation.CompletionResult]::new($text, $name, 'ParameterValue', $desc)
            }
        }
    } catch {
        return
    }
}

function Get-GitHubWorkflowCompletion {
    param(
        [string]$WordToComplete = '',
        [hashtable]$BoundParameters = @{}
    )

    try {
        $repo = if ($BoundParameters -and $BoundParameters.ContainsKey('Repository')) { [string]$BoundParameters['Repository'] } else { '' }
        $acct = if ($BoundParameters -and $BoundParameters.ContainsKey('Account')) { [string]$BoundParameters['Account'] } else { '' }
        $hostName = if ($BoundParameters -and $BoundParameters.ContainsKey('Hostname')) { [string]$BoundParameters['Hostname'] } else { '' }
        $cacheKey = "workflows:$hostName|$acct|$repo"

        $workflows = @(Get-GitHubCachedCompletionValue -Key $cacheKey -Loader {
            $params = @{}
            if (-not [string]::IsNullOrWhiteSpace($repo)) { $params['Repository'] = $repo }
            if (-not [string]::IsNullOrWhiteSpace($acct)) { $params['Account'] = $acct }
            if (-not [string]::IsNullOrWhiteSpace($hostName)) { $params['Hostname'] = $hostName }
            @(Get-GitHubWorkflow @params)
        })

        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($wf in $workflows) {
            $fileName = if (-not [string]::IsNullOrWhiteSpace([string]$wf.Path)) {
                [System.IO.Path]::GetFileName([string]$wf.Path)
            } else {
                [string]$wf.Name
            }
            if (-not [string]::IsNullOrWhiteSpace($fileName) -and $fileName -like "$WordToComplete*" -and $seen.Add($fileName)) {
                $text = Format-GitHubCompletionText -Value $fileName
                $tooltip = if (-not [string]::IsNullOrWhiteSpace([string]$wf.Name)) { "$($wf.Name) ($($wf.Path))" } else { $fileName }
                [System.Management.Automation.CompletionResult]::new($text, $fileName, 'ParameterValue', $tooltip)
            }
        }
    } catch {
        return
    }
}

function Get-GitHubBranchCompletion {
    param(
        [string]$WordToComplete = '',
        [hashtable]$BoundParameters = @{}
    )

    try {
        $repo = if ($BoundParameters -and $BoundParameters.ContainsKey('Repository')) { [string]$BoundParameters['Repository'] } else { '' }
        $acct = if ($BoundParameters -and $BoundParameters.ContainsKey('Account')) { [string]$BoundParameters['Account'] } else { '' }
        $hostName = if ($BoundParameters -and $BoundParameters.ContainsKey('Hostname')) { [string]$BoundParameters['Hostname'] } else { '' }

        $branches = @()
        if (-not [string]::IsNullOrWhiteSpace($repo)) {
            Assert-GitHubRepository -Repository $repo
            $cacheKey = "branches:remote:$hostName|$acct|$repo"
            $branches = @(Get-GitHubCachedCompletionValue -Key $cacheKey -Loader {
                $cliParams = @{ Arguments = @('api', "repos/$repo/branches", '--jq', '.[].name') }
                if (-not [string]::IsNullOrWhiteSpace($acct)) { $cliParams['Account'] = $acct }
                if (-not [string]::IsNullOrWhiteSpace($hostName)) { $cliParams['Hostname'] = $hostName }
                $res = Invoke-GitHubCli @cliParams
                @($res.StdOut -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            })
        } else {
            $cwd = (Get-Location).ProviderPath
            $cacheKey = "branches:local:$cwd"
            $branches = @(Get-GitHubCachedCompletionValue -Key $cacheKey -Loader {
                $gitCmd = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
                if (-not $gitCmd) { return @() }
                if ($IsWindows -and [System.IO.Path]::GetExtension($gitCmd.Source) -ne '.exe') { return @() }
                $res = Invoke-GitHubProcess -FilePath $gitCmd.Source -Arguments @('for-each-ref', '--format=%(refname:short)', 'refs/heads') -AllowedExitCodes @(0, 128) -TimeoutSeconds 3
                if ($res.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($res.StdOut)) { return @() }
                @($res.StdOut -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            })
        }

        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($branch in $branches) {
            if ($branch -like "$WordToComplete*" -and $seen.Add($branch)) {
                $text = Format-GitHubCompletionText -Value $branch
                [System.Management.Automation.CompletionResult]::new($text, $branch, 'ParameterValue', "Branch: $branch")
            }
        }
    } catch {
        return
    }
}

function Get-GitHubNativeCompletion {
    param(
        [string]$WordToComplete = '',
        [System.Management.Automation.Language.CommandAst]$CommandAst,
        [int]$CursorPosition = 0
    )

    try {
        $tokens = [System.Collections.Generic.List[string]]::new()
        if ($null -ne $CommandAst -and $CommandAst.CommandElements.Count -gt 1) {
            for ($i = 1; $i -lt $CommandAst.CommandElements.Count; $i++) {
                $el = $CommandAst.CommandElements[$i]
                if ($CursorPosition -gt 0 -and $el.Extent.StartOffset -ge $CursorPosition) {
                    break
                }
                if ($el -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $tokens.Add($el.Value)
                } else {
                    $tokens.Add($el.Extent.Text)
                }
            }
        }

        # Ensure the trailing partial (or empty slot when cursor follows whitespace) is passed to `gh __complete`.
        if ($tokens.Count -eq 0 -or [string]::IsNullOrEmpty($WordToComplete)) {
            $tokens.Add($WordToComplete)
        } elseif ($tokens[$tokens.Count - 1] -cne $WordToComplete) {
            $tokens.Add($WordToComplete)
        }

        $ghPath = $null
        try {
            $ghPath = Resolve-GitHubCli
        } catch {
            $ghPath = $null
        }

        if ($null -ne $ghPath) {
            $completeArgs = [System.Collections.Generic.List[string]]::new()
            $completeArgs.Add('__complete')
            foreach ($tok in $tokens) {
                $completeArgs.Add($tok)
            }

            $res = Invoke-GitHubProcess -FilePath $ghPath -Arguments $completeArgs.ToArray() -AllowedExitCodes @(0, 1) -TimeoutSeconds 3
            if ($res.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($res.StdOut)) {
                $results = [System.Collections.Generic.List[System.Management.Automation.CompletionResult]]::new()
                foreach ($line in ($res.StdOut -split "`r?`n")) {
                    if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith(':')) {
                        continue
                    }
                    $parts = $line -split "`t", 2
                    $candidate = $parts[0].Trim()
                    if ([string]::IsNullOrEmpty($candidate)) { continue }
                    $tooltip = if ($parts.Count -gt 1 -and -not [string]::IsNullOrWhiteSpace($parts[1])) { $parts[1].Trim() } else { $candidate }
                    $formatted = Format-GitHubCompletionText -Value $candidate
                    $results.Add([System.Management.Automation.CompletionResult]::new($formatted, $candidate, 'ParameterValue', $tooltip))
                }
                if ($results.Count -gt 0) {
                    return $results.ToArray()
                }
            }
        }

        # Fail-closed static fallback for top-level subcommands when gh is unavailable.
        if ($tokens.Count -le 1) {
            $fallback = @('api', 'auth', 'browse', 'cache', 'config', 'extension', 'gist', 'issue', 'label', 'pr', 'release', 'repo', 'run', 'search', 'secret', 'status', 'variable', 'workflow')
            foreach ($cmd in $fallback) {
                if ($cmd -like "$WordToComplete*") {
                    [System.Management.Automation.CompletionResult]::new($cmd, $cmd, 'ParameterValue', "gh $cmd")
                }
            }
        }
    } catch {
        return
    }
}
