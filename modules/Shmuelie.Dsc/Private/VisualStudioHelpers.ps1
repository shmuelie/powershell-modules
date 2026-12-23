function Get-DscVsWherePath {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $programFilesX86 = ${env:ProgramFiles(x86)}
    if (-not [string]::IsNullOrWhiteSpace($programFilesX86)) {
        $candidate = [System.IO.Path]::Combine($programFilesX86, 'Microsoft Visual Studio', 'Installer', 'vswhere.exe')
        if (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction SilentlyContinue) {
            return $candidate
        }
    }
    $resolved = Resolve-DscCliCommand -Command 'vswhere'
    if ($null -ne $resolved) {
        return $resolved.Source
    }
    return $null
}

function Invoke-DscVsWhere {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProductId
    )

    Assert-DscWindowsPlatform -ResourceName 'VsSettings'
    Assert-DscSafeArgument -Value $ProductId -Name 'ProductId'
    $vsWhere = Get-DscVsWherePath
    if ([string]::IsNullOrWhiteSpace($vsWhere)) {
        $PSCmdlet.WriteObject([object[]]@(), $false)
        return
    }

    $previousExitCode = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
    $previousValue = if ($previousExitCode) { $previousExitCode.Value } else { $null }
    $PSNativeCommandUseErrorActionPreference = $false
    try {
        $global:LASTEXITCODE = $null
        $raw = @(& $vsWhere -all -products $ProductId -prerelease -format json -utf8 2>&1)
        $exitCode = $global:LASTEXITCODE
    } finally {
        if ($previousExitCode) { $global:LASTEXITCODE = $previousValue }
        else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore -WhatIf:$false -Confirm:$false }
    }
    $result = [pscustomobject]@{
        Output   = @($raw | ForEach-Object { Remove-DscAnsiEscape ([string]$_) })
        ExitCode = $exitCode
    }
    Assert-DscCliResult -Result $result -Operation 'Visual Studio instance discovery'

    $jsonText = ($result.Output -join "`n").Trim()
    if ([string]::IsNullOrWhiteSpace($jsonText)) {
        $PSCmdlet.WriteObject([object[]]@(), $false)
        return
    }
    $parsed = ConvertFrom-Json -InputObject $jsonText -NoEnumerate -ErrorAction Stop
    $PSCmdlet.WriteObject(@($parsed), $false)
}

function Find-DscVsInstance {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProductId,

        [Parameter(Mandatory)]
        [string]$ChannelId
    )

    $instances = @(Invoke-DscVsWhere -ProductId $ProductId)
    $isVersionPrefix = $ChannelId -match '^(\d+)(?:\.(\d+))?$'
    $matchesList = [System.Collections.Generic.List[pscustomobject]]::new()

    foreach ($inst in $instances) {
        if ($null -eq $inst) { continue }
        $instanceId = [string]$inst.instanceId
        $installPath = [string]$inst.installationPath
        $installVerText = [string]$inst.installationVersion
        $parsedVer = $null
        if ([string]::IsNullOrWhiteSpace($instanceId) -or
            [string]::IsNullOrWhiteSpace($installPath) -or
            -not [version]::TryParse($installVerText, [ref]$parsedVer)) {
            continue
        }

        $instChannel = [string]$inst.channelId
        $matched = [string]::Equals($instChannel, $ChannelId, [System.StringComparison]::OrdinalIgnoreCase)
        if (-not $matched -and $isVersionPrefix) {
            $prefixPattern = "^$([regex]::Escape($ChannelId))(?:\.|$)"
            $matched = $installVerText -match $prefixPattern
        }
        if (-not $matched) { continue }

        $productPath = [string]$inst.productPath
        if ([string]::IsNullOrWhiteSpace($productPath)) {
            $productPath = [System.IO.Path]::Combine($installPath, 'Common7', 'IDE', 'devenv.exe')
        }
        $isCompleteProp = $inst.PSObject.Properties['isComplete']
        $isComplete = if ($null -ne $isCompleteProp -and $null -ne $isCompleteProp.Value) { [bool]$isCompleteProp.Value } else { $true }
        $isLaunchableProp = $inst.PSObject.Properties['isLaunchable']
        $isLaunchable = if ($null -ne $isLaunchableProp -and $null -ne $isLaunchableProp.Value) { [bool]$isLaunchableProp.Value } else { $true }
        $isRebootRequiredProp = $inst.PSObject.Properties['isRebootRequired']
        $isRebootRequired = if ($null -ne $isRebootRequiredProp -and $null -ne $isRebootRequiredProp.Value) { [bool]$isRebootRequiredProp.Value } else { $false }

        $matchesList.Add([pscustomobject]@{
            InstanceId          = $instanceId
            InstallationPath    = $installPath
            InstallationVersion = $parsedVer
            MajorVersion        = $parsedVer.Major
            ChannelId           = $instChannel
            ProductPath         = $productPath
            IsComplete          = $isComplete
            IsLaunchable        = $isLaunchable
            IsRebootRequired    = $isRebootRequired
        })
    }

    if ($matchesList.Count -eq 0) {
        return $null
    }
    return ($matchesList | Sort-Object -Property @(
        @{ Expression = { $_.IsComplete -and -not $_.IsRebootRequired }; Descending = $true }
        @{ Expression = { $_.IsLaunchable }; Descending = $true }
        @{ Expression = { $_.IsComplete }; Descending = $true }
        @{ Expression = { $_.InstallationVersion }; Descending = $true }
    ) | Select-Object -First 1)
}

function Get-DscVsSettingsPaths {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Instance,

        [AllowEmptyString()]
        [string]$LocalAppDataDir = ''
    )

    $localAppData = if (-not [string]::IsNullOrWhiteSpace($LocalAppDataDir)) {
        Resolve-DscFileSystemPath -Path $LocalAppDataDir -Name 'LocalAppDataDir'
    } else {
        if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
            $env:LOCALAPPDATA
        } else {
            [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData)
        }
    }
    $settingsDir = [System.IO.Path]::Combine($localAppData, 'Microsoft', 'VisualStudio', "$($Instance.MajorVersion).0_$($Instance.InstanceId)", 'Settings')
    return [pscustomobject]@{
        SettingsDir         = $settingsDir
        CurrentSettingsPath = Join-Path $settingsDir 'CurrentSettings.vssettings'
        StampPath           = Join-Path $settingsDir 'Shmuelie.Dsc.vssettings.sha256'
    }
}

function Test-DscVsDevenvRunning {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$DevenvPath
    )

    $targetFull = [System.IO.Path]::GetFullPath($DevenvPath)
    foreach ($proc in @(Get-Process -Name 'devenv' -ErrorAction SilentlyContinue)) {
        try {
            $procPath = $proc.Path
            if (-not [string]::IsNullOrWhiteSpace($procPath) -and
                [string]::Equals([System.IO.Path]::GetFullPath($procPath), $targetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        } catch {
            # Ignore inaccessible processes owned by other sessions.
        }
    }
    return $false
}

function Invoke-DscVsDevenvImport {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [string]$DevenvPath,

        [Parameter(Mandatory)]
        [string]$SettingsFile,

        [Parameter(Mandatory)]
        [int]$TimeoutSeconds
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $DevenvPath
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    foreach ($arg in @('/NoSplash', '/ResetSettings', $SettingsFile, '/Command', 'File.Exit')) {
        $null = $psi.ArgumentList.Add($arg)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $psi
    $started = $false
    try {
        $started = $process.Start()
        if (-not $started) {
            throw [System.InvalidOperationException]::new("Failed to start Visual Studio executable '$DevenvPath'.")
        }
        $exited = $process.WaitForExit($TimeoutSeconds * 1000)
        if (-not $exited) {
            try {
                $process.Kill($true)
                $process.WaitForExit(5000) | Out-Null
            } catch {
                # Best-effort termination after timeout.
            }
            throw [System.TimeoutException]::new("Visual Studio settings import timed out after $TimeoutSeconds seconds for '$SettingsFile'.")
        }
        return [int]$process.ExitCode
    } finally {
        $process.Dispose()
    }
}
