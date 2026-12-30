function Protect-GitHubSensitiveText {
    param([AllowEmptyString()][string]$Text)

    if ([string]::IsNullOrEmpty($Text)) {
        return $Text
    }

    $redacted = [regex]::Replace(
        $Text,
        '\b(?:gh[pousr]_[A-Za-z0-9]+|github_pat_[A-Za-z0-9_]+)\b',
        '[REDACTED]'
    )
    $redacted = [regex]::Replace(
        $redacted,
        '(?i)\b(?:Bearer|token)\s+[A-Za-z0-9._~+/=-]{8,}',
        'Bearer [REDACTED]'
    )
    $redacted = [regex]::Replace(
        $redacted,
        '(?i)(\b(?:GH_TOKEN|GITHUB_TOKEN|access[_-]?token|authorization)\b["'']?\s*[:=]\s*["'']?)[^\s"'',;]+',
        '${1}[REDACTED]'
    )
    return $redacted
}

function Resolve-GitHubCli {
    [CmdletBinding()]
    param()

    $command = Get-Command gh -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $command) {
        throw 'GitHub CLI (gh) was not found on PATH. Install it from https://cli.github.com/ and authenticate with `gh auth login`.'
    }
    if ($IsWindows -and [System.IO.Path]::GetExtension($command.Source) -ne '.exe') {
        throw 'GitHub CLI (gh) must resolve to a native .exe executable on Windows, not a batch/command shim.'
    }
    return $command.Source
}

function Assert-GitHubHostname {
    param(
        [AllowNull()][AllowEmptyString()][string]$Hostname,
        [string]$ParameterName = 'Hostname'
    )

    if ([string]::IsNullOrWhiteSpace($Hostname) -or
        $Hostname.StartsWith('-') -or
        -not [regex]::IsMatch($Hostname, '\A[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        throw [System.ArgumentException]::new("Invalid GitHub hostname '$Hostname'.", $ParameterName)
    }
}

function Assert-GitHubOwner {
    param(
        [AllowNull()][AllowEmptyString()][string]$Owner,
        [string]$ParameterName = 'Owner'
    )

    if ([string]::IsNullOrWhiteSpace($Owner) -or
        $Owner.StartsWith('-') -or
        -not [regex]::IsMatch($Owner, '\A[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        throw [System.ArgumentException]::new("Invalid GitHub owner or account login '$Owner'.", $ParameterName)
    }
}

function Assert-GitHubRepository {
    param(
        [AllowNull()][AllowEmptyString()][string]$Repository,
        [string]$ParameterName = 'Repository'
    )

    if ([string]::IsNullOrWhiteSpace($Repository) -or
        $Repository.StartsWith('-') -or
        $Repository.Contains('..') -or
        -not [regex]::IsMatch($Repository, '\A(?:[A-Za-z0-9.-]+/)?[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9._-]+\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        throw [System.ArgumentException]::new("Invalid GitHub repository '$Repository'. Expected 'owner/repo' (or 'host/owner/repo').", $ParameterName)
    }
}

function Assert-GitHubRefName {
    param(
        [AllowNull()][AllowEmptyString()][string]$RefName,
        [string]$ParameterName = 'Ref'
    )

    if ([string]::IsNullOrWhiteSpace($RefName) -or
        $RefName.StartsWith('-') -or
        $RefName.StartsWith('/') -or
        $RefName.EndsWith('/') -or
        $RefName.StartsWith('.') -or
        $RefName.EndsWith('.') -or
        $RefName.EndsWith('.lock') -or
        $RefName.Contains('..') -or
        $RefName.Contains('//') -or
        $RefName.Contains('@{') -or
        $RefName.Contains('\') -or
        [regex]::IsMatch($RefName, '[\x00-\x1F\x7F\s~^:?*\[]', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        throw [System.ArgumentException]::new("Invalid Git reference name '$RefName'.", $ParameterName)
    }
}

function Assert-GitHubTokenText {
    param(
        [AllowNull()][AllowEmptyString()][string]$Value,
        [Parameter(Mandatory)][string]$ParameterName,
        [switch]$DisallowLeadingDash,
        [switch]$AllowNewlines
    )

    if ([string]::IsNullOrEmpty($Value)) {
        throw [System.ArgumentException]::new("Parameter '$ParameterName' cannot be null or empty.", $ParameterName)
    }
    if ($Value.Contains([char]0)) {
        throw [System.ArgumentException]::new("Parameter '$ParameterName' cannot contain null characters.", $ParameterName)
    }
    if (-not $AllowNewlines -and [regex]::IsMatch($Value, '[\x00-\x1F\x7F]', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        throw [System.ArgumentException]::new("Parameter '$ParameterName' cannot contain control characters.", $ParameterName)
    }
    if ($DisallowLeadingDash -and $Value.StartsWith('-')) {
        throw [System.ArgumentException]::new("Parameter '$ParameterName' cannot start with '-'.", $ParameterName)
    }
}

function Invoke-GitHubProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][AllowEmptyString()][string[]]$Arguments,
        [int[]]$AllowedExitCodes = @(0),
        [switch]$Sensitive,
        [ValidateRange(1, 3600)][int]$TimeoutSeconds = 120
    )

    end {
        $process = [System.Diagnostics.Process]::new()
        $started = $false
        $process.StartInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $process.StartInfo.FileName = $FilePath
        $process.StartInfo.UseShellExecute = $false
        $process.StartInfo.RedirectStandardOutput = $true
        $process.StartInfo.RedirectStandardError = $true
        $process.StartInfo.RedirectStandardInput = $true
        $process.StartInfo.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $process.StartInfo.StandardErrorEncoding = [System.Text.Encoding]::UTF8
        foreach ($argument in $Arguments) {
            if ($null -eq $argument -or $argument.Contains([char]0)) {
                throw 'GitHub CLI arguments cannot contain null characters.'
            }
            $process.StartInfo.ArgumentList.Add($argument)
        }

        $stdout = [System.Text.StringBuilder]::new()
        $stderr = [System.Text.StringBuilder]::new()
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $started = $process.Start()
        if (-not $started) {
            throw 'Could not start GitHub CLI (gh).'
        }
        $process.StandardInput.Close()
        $outRead = $process.StandardOutput.ReadLineAsync()
        $errRead = $process.StandardError.ReadLineAsync()

        while ($null -ne $outRead -or $null -ne $errRead -or -not $process.HasExited) {
            $readCompleted = $false
            if ($timer.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
                throw "GitHub CLI (gh) timed out after $TimeoutSeconds seconds."
            }
            if ($null -ne $outRead -and $outRead.IsCompleted) {
                $readCompleted = $true
                $line = $outRead.GetAwaiter().GetResult()
                if ($null -eq $line) {
                    $outRead = $null
                } else {
                    $null = $stdout.AppendLine($line)
                    $outRead = $process.StandardOutput.ReadLineAsync()
                }
            }
            if ($null -ne $errRead -and $errRead.IsCompleted) {
                $readCompleted = $true
                $line = $errRead.GetAwaiter().GetResult()
                if ($null -eq $line) {
                    $errRead = $null
                } else {
                    $null = $stderr.AppendLine($line)
                    $errRead = $process.StandardError.ReadLineAsync()
                }
            }
            if (-not $readCompleted) {
                Start-Sleep -Milliseconds 10
            }
        }

        $process.WaitForExit()
        $exitCode = $process.ExitCode
        $stdOutText = $stdout.ToString()
        $stdErrText = $stderr.ToString().TrimEnd()

        if ($exitCode -notin $AllowedExitCodes) {
            $message = "GitHub CLI (gh) failed (exit code $exitCode)."
            if (-not $Sensitive -and -not [string]::IsNullOrWhiteSpace($stdErrText)) {
                $message += [Environment]::NewLine + (Protect-GitHubSensitiveText -Text $stdErrText)
            }
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message),
                'GitHubCliFailed',
                [System.Management.Automation.ErrorCategory]::InvalidOperation,
                $FilePath
            ))
        }

        return [PSCustomObject]@{
            ExitCode = $exitCode
            StdOut   = $stdOutText
            StdErr   = if ($Sensitive) { '' } else { Protect-GitHubSensitiveText -Text $stdErrText }
        }
    }
    clean {
        if ($process) {
            try {
                if ($started -and -not $process.HasExited) {
                    $process.Kill($true)
                    $process.WaitForExit()
                }
            } finally {
                $process.Dispose()
            }
        }
    }
}

function Invoke-GitHubCli {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string[]]$Arguments,
        [string]$Account,
        [string]$Hostname,
        [int[]]$AllowedExitCodes = @(0),
        [switch]$Sensitive
    )

    if (-not [string]::IsNullOrEmpty($Hostname)) {
        Assert-GitHubHostname -Hostname $Hostname
    }
    if (-not [string]::IsNullOrEmpty($Account)) {
        Assert-GitHubOwner -Owner $Account -ParameterName 'Account'
    }

    $ghPath = Resolve-GitHubCli
    $hadGhToken = Test-Path -Path 'Env:GH_TOKEN'
    $previousGhToken = if ($hadGhToken) { $env:GH_TOKEN } else { $null }
    $hadGhHost = Test-Path -Path 'Env:GH_HOST'
    $previousGhHost = if ($hadGhHost) { $env:GH_HOST } else { $null }

    try {
        if (-not [string]::IsNullOrEmpty($Account)) {
            $tokenHost = if (-not [string]::IsNullOrEmpty($Hostname)) { $Hostname } else { 'github.com' }
            $tokenResult = Invoke-GitHubProcess -FilePath $ghPath -Arguments @('auth', 'token', '--hostname', $tokenHost, '--user', $Account) -Sensitive
            $resolvedToken = $tokenResult.StdOut.Trim()
            if ([string]::IsNullOrEmpty($resolvedToken)) {
                throw "GitHub CLI returned an empty token for account '$Account' on '$tokenHost'."
            }
            $env:GH_TOKEN = $resolvedToken
        }
        if (-not [string]::IsNullOrEmpty($Hostname)) {
            $env:GH_HOST = $Hostname
        }

        return Invoke-GitHubProcess -FilePath $ghPath -Arguments $Arguments -AllowedExitCodes $AllowedExitCodes -Sensitive:$Sensitive
    } finally {
        if ($hadGhToken) {
            $env:GH_TOKEN = $previousGhToken
        } else {
            Remove-Item -Path 'Env:GH_TOKEN' -ErrorAction SilentlyContinue
        }
        if ($hadGhHost) {
            $env:GH_HOST = $previousGhHost
        } else {
            Remove-Item -Path 'Env:GH_HOST' -ErrorAction SilentlyContinue
        }
    }
}

function Add-GitHubRepositoryArgument {
    param(
        [Parameter(Mandatory)][System.Collections.Generic.List[string]]$Arguments,
        [string]$Repository
    )

    if (-not [string]::IsNullOrEmpty($Repository)) {
        Assert-GitHubRepository -Repository $Repository
        $Arguments.Add('--repo')
        $Arguments.Add($Repository)
    }
}

function ConvertFrom-GitHubJsonOutput {
    param(
        [AllowEmptyString()][string]$Json,
        [string]$TypeName
    )

    if ([string]::IsNullOrWhiteSpace($Json)) {
        return @()
    }

    $parsed = $Json | ConvertFrom-Json -Depth 20
    if ($null -eq $parsed) {
        return @()
    }

    if (-not [string]::IsNullOrEmpty($TypeName)) {
        foreach ($item in @($parsed)) {
            if ($item -is [psobject] -and $item.PSObject -and $item.PSObject.TypeNames) {
                $item.PSObject.TypeNames.Insert(0, $TypeName)
            }
        }
    }
    return $parsed
}
