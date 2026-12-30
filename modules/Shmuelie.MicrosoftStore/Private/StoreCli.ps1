function Test-MicrosoftStoreWindowsPlatform {
    [CmdletBinding()]
    param()

    return [bool]$IsWindows
}

function Resolve-MicrosoftStoreCli {
    [CmdletBinding()]
    param()

    if (-not (Test-MicrosoftStoreWindowsPlatform)) {
        throw [System.PlatformNotSupportedException]::new(
            'Shmuelie.MicrosoftStore requires Windows with the public Microsoft Store CLI (store.exe) enabled.'
        )
    }

    $command = Get-Command store.exe -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $command) {
        throw 'Microsoft Store CLI (store.exe) was not found on PATH. Ensure Microsoft Store is installed and updated on Windows 10 or Windows 11 with the store.exe app execution alias enabled.'
    }
    if ([System.IO.Path]::GetExtension($command.Source) -ine '.exe') {
        throw 'Microsoft Store CLI (store.exe) must resolve to a native .exe executable, not a batch/command shim.'
    }
    return $command.Source
}

function Assert-MicrosoftStoreText {
    param(
        [AllowNull()][AllowEmptyString()][string]$Value,
        [Parameter(Mandatory)][string]$ParameterName,
        [switch]$DisallowLeadingDash
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        throw [System.ArgumentException]::new("Parameter '$ParameterName' cannot be null, empty, or whitespace.", $ParameterName)
    }
    if ([regex]::IsMatch($Value, '[\x00-\x1F\x7F]', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        throw [System.ArgumentException]::new("Parameter '$ParameterName' cannot contain control characters.", $ParameterName)
    }
    if ($DisallowLeadingDash -and $Value.StartsWith('-')) {
        throw [System.ArgumentException]::new("Parameter '$ParameterName' cannot start with '-'.", $ParameterName)
    }
}

function Assert-MicrosoftStoreMarket {
    param([string]$Market)

    if ([string]::IsNullOrEmpty($Market)) { return }
    if (-not [regex]::IsMatch($Market, '\A[A-Za-z]{2}\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        throw [System.ArgumentException]::new("Invalid market code '$Market'. Expected a two-letter ISO country code (for example, 'US').", 'Market')
    }
}

function Assert-MicrosoftStoreLanguage {
    param([string]$Language)

    if ([string]::IsNullOrEmpty($Language)) { return }
    if (-not [regex]::IsMatch($Language, '\A[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})*\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        throw [System.ArgumentException]::new("Invalid language code '$Language'. Expected a BCP-47 language tag (for example, 'en-US').", 'Language')
    }
}

function Add-MicrosoftStoreLocaleArguments {
    param(
        [Parameter(Mandatory)][System.Collections.Generic.List[string]]$Arguments,
        [string]$Market,
        [string]$Language
    )

    if (-not [string]::IsNullOrEmpty($Market)) {
        Assert-MicrosoftStoreMarket -Market $Market
        $Arguments.Add('--market')
        $Arguments.Add($Market)
    }
    if (-not [string]::IsNullOrEmpty($Language)) {
        Assert-MicrosoftStoreLanguage -Language $Language
        $Arguments.Add('--language')
        $Arguments.Add($Language)
    }
}

function Invoke-MicrosoftStoreProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$Arguments,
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
                throw 'Microsoft Store CLI arguments cannot contain null characters.'
            }
            $process.StartInfo.ArgumentList.Add($argument)
        }

        $stdout = [System.Text.StringBuilder]::new()
        $stderr = [System.Text.StringBuilder]::new()
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $started = $process.Start()
        if (-not $started) {
            throw 'Could not start Microsoft Store CLI (store.exe).'
        }
        $process.StandardInput.Close()
        $outRead = $process.StandardOutput.ReadLineAsync()
        $errRead = $process.StandardError.ReadLineAsync()

        while ($null -ne $outRead -or $null -ne $errRead -or -not $process.HasExited) {
            $readCompleted = $false
            if ($timer.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
                throw "Microsoft Store CLI (store.exe) timed out after $TimeoutSeconds seconds."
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

        if ($exitCode -ne 0) {
            $message = "Microsoft Store CLI (store.exe) failed (exit code $exitCode)."
            if (-not [string]::IsNullOrWhiteSpace($stdErrText)) {
                $message += [Environment]::NewLine + $stdErrText
            } elseif (-not [string]::IsNullOrWhiteSpace($stdOutText)) {
                $message += [Environment]::NewLine + $stdOutText.TrimEnd()
            }
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($message),
                'MicrosoftStoreCliFailed',
                [System.Management.Automation.ErrorCategory]::InvalidOperation,
                $FilePath
            ))
        }

        return [PSCustomObject]@{
            ExitCode = $exitCode
            StdOut   = $stdOutText
            StdErr   = $stdErrText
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

function Invoke-MicrosoftStoreCli {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Arguments
    )

    $storePath = Resolve-MicrosoftStoreCli
    $finalArgs = [System.Collections.Generic.List[string]]::new($Arguments.Length + 2)
    foreach ($arg in $Arguments) {
        $finalArgs.Add($arg)
    }
    $finalArgs.Add('--format')
    $finalArgs.Add('jsonl')

    return Invoke-MicrosoftStoreProcess -FilePath $storePath -Arguments $finalArgs.ToArray()
}

function ConvertFrom-MicrosoftStoreJsonLines {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Output,
        [string[]]$ExpectedType = @('item')
    )

    if ([string]::IsNullOrWhiteSpace($Output)) {
        return @()
    }

    $records = [System.Collections.Generic.List[psobject]]::new()
    $lines = $Output -split '\r?\n'
    foreach ($rawLine in $lines) {
        $line = $rawLine.Trim()
        if ([string]::IsNullOrEmpty($line)) {
            continue
        }
        try {
            $envelope = $line | ConvertFrom-Json -Depth 20
        } catch {
            throw [System.FormatException]::new("Unexpected non-JSONL output from Microsoft Store CLI (store.exe): '$line'.", $_.Exception)
        }

        $envelopeType = if ($envelope.PSObject.Properties['type']) { [string]$envelope.type } else { '' }
        if ($envelopeType -ieq 'error') {
            $errMsg = if ($envelope.data -and $envelope.data.PSObject.Properties['message']) {
                [string]$envelope.data.message
            } else {
                $line
            }
            throw [System.InvalidOperationException]::new("Microsoft Store CLI reported an error: $errMsg")
        }
        if ($ExpectedType -icontains $envelopeType -and $null -ne $envelope.data) {
            $records.Add($envelope.data)
        }
    }

    return $records.ToArray()
}

function ConvertTo-MicrosoftStoreProduct {
    param([Parameter(Mandatory)][psobject]$Data)

    [PSCustomObject]@{
        PSTypeName           = 'Shmuelie.MicrosoftStore.Product'
        ProductId            = [string]$Data.productId
        Name                 = [string]$Data.name
        PublisherName        = [string]$Data.publisherName
        Categories           = if ($null -ne $Data.categories) { @($Data.categories | ForEach-Object { [string]$_ }) } else { @() }
        DisplayPrice         = [string]$Data.displayPrice
        Price                = $Data.price
        IncludedWithGamePass = [bool]$Data.includedWithGamepass
        ProductFamilyName    = [string]$Data.productFamilyName
        PackageFamilyNames   = if ($null -ne $Data.packageFamilyNames) { @($Data.packageFamilyNames | ForEach-Object { [string]$_ }) } else { @() }
        Logo                 = [string]$Data.logo
    }
}
