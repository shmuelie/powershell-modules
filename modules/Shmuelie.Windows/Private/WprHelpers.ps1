function ConvertTo-WprCompletionText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Value
    )

    if ($Value -match '^[A-Za-z0-9._-]+$') {
        return $Value
    }

    return "'" + $Value.Replace("'", "''") + "'"
}

function Get-WprProfileAliasConfigPath {
    [CmdletBinding()]
    param()

    $override = [Environment]::GetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH')
    if (-not [string]::IsNullOrWhiteSpace($override)) {
        return [System.IO.Path]::GetFullPath($override)
    }

    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        return Join-Path $env:LOCALAPPDATA 'Shmuelie.Windows\wpr-profiles.json'
    }

    $configRoot = if (-not [string]::IsNullOrWhiteSpace($env:XDG_CONFIG_HOME)) {
        $env:XDG_CONFIG_HOME
    } elseif (-not [string]::IsNullOrWhiteSpace($HOME)) {
        Join-Path $HOME '.config'
    } else {
        $null
    }

    if ([string]::IsNullOrWhiteSpace($configRoot)) {
        throw 'Unable to determine the WPR profile alias configuration path. Set SHMUELIE_WPR_PROFILES_PATH explicitly.'
    }

    return Join-Path $configRoot 'Shmuelie.Windows/wpr-profiles.json'
}

function Assert-WprProfileAliasName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Name
    )

    if ([string]::IsNullOrWhiteSpace($Name)) {
        throw 'Alias name cannot be null, empty, or whitespace.'
    }
    if ($Name -match '[\\/]') {
        throw "Alias name '$Name' cannot contain path separators."
    }
    if ($Name.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) {
        throw "Alias name '$Name' contains one or more invalid characters."
    }
}

function Read-WprProfileAliases {
    [CmdletBinding()]
    param()

    $configPath = Get-WprProfileAliasConfigPath
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        return [ordered]@{}
    }

    $content = Get-Content -LiteralPath $configPath -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($content)) {
        return [ordered]@{}
    }

    try {
        $parsed = $content | ConvertFrom-Json -AsHashtable -NoEnumerate -Depth 16 -ErrorAction Stop
    } catch {
        throw "Failed to parse WPR profile alias configuration at '$configPath': $($_.Exception.Message)"
    }

    if ($parsed -isnot [System.Collections.IDictionary]) {
        throw "WPR profile alias configuration at '$configPath' must be a JSON object that maps alias names to .wprp paths."
    }

    $aliases = [ordered]@{}
    foreach ($entry in $parsed.GetEnumerator()) {
        $name = [string]$entry.Key
        Assert-WprProfileAliasName -Name $name

        $path = [string]$entry.Value
        if ([string]::IsNullOrWhiteSpace($path)) {
            throw "WPR profile alias '$name' in '$configPath' must map to a non-empty .wprp path."
        }

        $aliases[$name] = $path
    }

    return $aliases
}

function Write-WprProfileAliases {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Aliases
    )

    $configPath = Get-WprProfileAliasConfigPath
    $configDirectory = Split-Path -Path $configPath -Parent
    if (-not [string]::IsNullOrWhiteSpace($configDirectory)) {
        $null = New-Item -ItemType Directory -Path $configDirectory -Force -ErrorAction Stop
    }

    $ordered = [ordered]@{}
    foreach ($name in @($Aliases.Keys) | Sort-Object) {
        $ordered[[string]$name] = [string]$Aliases[$name]
    }

    $json = $ordered | ConvertTo-Json -Depth 8
    $tempPath = Join-Path $configDirectory ([System.IO.Path]::GetRandomFileName() + '.tmp')
    try {
        [System.IO.File]::WriteAllText($tempPath, $json, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::Move($tempPath, $configPath, $true)
    }
    finally {
        if ($tempPath -and (Test-Path -LiteralPath $tempPath -PathType Leaf)) {
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function New-WprProfileAliasObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,
        [Parameter(Mandatory)]
        [string]$Path
    )

    [PSCustomObject]@{
        PSTypeName = 'Shmuelie.Windows.WprProfileAlias'
        Name       = $Name
        Path       = $Path
        Exists     = Test-Path -LiteralPath $Path -PathType Leaf
    }
}

function Get-WprProfileAliasCompletions {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$WordToComplete
    )

    try {
        $aliases = Read-WprProfileAliases
    } catch {
        return @()
    }

    if ($aliases.Count -eq 0) {
        return @()
    }

    $word = if ($null -eq $WordToComplete) {
        ''
    } else {
        $WordToComplete.TrimStart([char[]]@("'", '"'))
    }
    $results = [System.Collections.Generic.List[System.Management.Automation.CompletionResult]]::new()
    foreach ($name in @($aliases.Keys) | Sort-Object) {
        if ($word -and $name -notlike "$word*") {
            continue
        }

        $path = [string]$aliases[$name]
        $results.Add([System.Management.Automation.CompletionResult]::new(
            (ConvertTo-WprCompletionText -Value $name),
            $name,
            [System.Management.Automation.CompletionResultType]::ParameterValue,
            $path))
    }

    return $results
}

function Test-WprBuiltInProfileName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )

    if (-not $script:WprBuiltInProfileNames) {
        $script:WprBuiltInProfileNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($builtInName in @(
            'GeneralProfile', 'CPU', 'DiskIO', 'FileIO', 'GPU', 'Heap', 'Handle',
            'InternetClient', 'Network', 'Power', 'Registry', 'Video',
            'VirtualAllocation', 'Audio'
        )) {
            $null = $script:WprBuiltInProfileNames.Add($builtInName)
        }
    }

    return $script:WprBuiltInProfileNames.Contains($Name)
}

function Test-WprProfilePathLike {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$PerformanceProfile
    )

    return $PerformanceProfile -match '[\\/]' -or $PerformanceProfile -match '(?i)\.wprp(?:$|!)'
}

function Resolve-WprPerformanceProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$PerformanceProfile
    )

    if (Test-WprProfilePathLike -PerformanceProfile $PerformanceProfile) {
        return [PSCustomObject]@{
            ProfileArgument     = $PerformanceProfile
            ShouldProcessTarget = $PerformanceProfile
        }
    }

    if (Test-WprBuiltInProfileName -Name $PerformanceProfile) {
        return [PSCustomObject]@{
            ProfileArgument     = $PerformanceProfile
            ShouldProcessTarget = $PerformanceProfile
        }
    }

    $aliases = Read-WprProfileAliases

    if ($aliases.Contains($PerformanceProfile)) {
        $aliasPath = [string]$aliases[$PerformanceProfile]
        if (-not (Test-Path -LiteralPath $aliasPath -PathType Leaf)) {
            throw "Registered WPR profile alias '$PerformanceProfile' points to a missing file: '$aliasPath'."
        }

        return [PSCustomObject]@{
            ProfileArgument     = $aliasPath
            ShouldProcessTarget = "alias '$PerformanceProfile' ($aliasPath)"
        }
    }

    if ($aliases.Count -gt 0) {
        throw "Unknown WPR profile alias '$PerformanceProfile'. Use Get-WindowsPerformanceRecorderProfile to list aliases, or pass a built-in WPR profile name or .wprp path."
    }

    return [PSCustomObject]@{
        ProfileArgument     = $PerformanceProfile
        ShouldProcessTarget = $PerformanceProfile
    }
}

function Invoke-WprNative {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments,
        [Parameter(Mandatory)]
        [string]$Operation
    )

    # Convert native failures ourselves, without changing caller preferences or exit state.
    $PSNativeCommandUseErrorActionPreference = $false
    $ErrorActionPreference = 'Stop'
    $previousExitCode = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
    $previousValue = if ($previousExitCode) { $previousExitCode.Value } else { $null }
    try {
        $global:LASTEXITCODE = $null
        try {
            $output = @(& sudo @Arguments 2>&1)
            $exitCode = $global:LASTEXITCODE
        }
        catch {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new("WPR $Operation could not be invoked through sudo: $($_.Exception.Message)", $_.Exception),
                'WprInvocationFailed', [System.Management.Automation.ErrorCategory]::ResourceUnavailable, $Arguments))
        }
    }
    finally {
        if ($previousExitCode) { $global:LASTEXITCODE = $previousValue }
        else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Stop -WhatIf:$false -Confirm:$false }
    }

    if ($exitCode -isnot [int]) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new("WPR $Operation did not report a native exit code; the outcome is unknown."),
            'WprExitCodeUnavailable', [System.Management.Automation.ErrorCategory]::InvalidResult, $Arguments))
    }
    if ($exitCode -ne 0) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new("WPR $Operation failed with sudo exit code $exitCode. $($output -join [Environment]::NewLine)"),
            'WprCommandFailed', [System.Management.Automation.ErrorCategory]::InvalidOperation, $Arguments))
    }

    $output
}
