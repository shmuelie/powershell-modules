<#
.SYNOPSIS
    Idempotently imports a Visual Studio .vssettings file for a target instance.

.DESCRIPTION
    Class-based DSC v3 resource (Windows-only) that locates a Visual Studio
    installation via vswhere.exe using ProductId and ChannelId (or major-version
    prefix), verifies whether CurrentSettings.vssettings exists and matches a
    per-instance SHA-256 stamp of SettingsFile, refuses to disrupt a running
    devenv.exe for that installation, and imports settings via
    'devenv.exe /NoSplash /ResetSettings "<SettingsFile>" /Command "File.Exit"'
    with a bounded timeout.

    Writes the per-instance SHA-256 stamp only after devenv.exe exits cleanly
    with code 0.

.PROPERTY ProductId
    Visual Studio product ID passed to vswhere -products (for example,
    Microsoft.VisualStudio.Product.Enterprise). Part of the composite key.

.PROPERTY ChannelId
    Visual Studio channel ID (for example, VisualStudio.18.Release) or
    major-version prefix (for example, 18 or 18.0). Part of the composite key.

.PROPERTY SettingsFile
    Path to the source .vssettings file to import.

.PROPERTY TimeoutSeconds
    Maximum number of seconds to wait for devenv.exe to finish importing and
    exiting. Defaults to 180.

.PROPERTY LocalAppDataDir
    Optional override for the LOCALAPPDATA directory used to locate the target
    instance's Settings folder. Defaults to $env:LOCALAPPDATA.

.PROPERTY InSync
    Read-only. Reports whether CurrentSettings.vssettings exists for the target
    instance and its recorded SHA-256 stamp matches SettingsFile.

.EXAMPLE
    - name: Import Visual Studio Enterprise settings
      type: Shmuelie.Dsc/VsSettings
      properties:
        ProductId: Microsoft.VisualStudio.Product.Enterprise
        ChannelId: VisualStudio.18.Release
        SettingsFile: C:\dotfiles\vs\settings.vssettings
#>
[DscResource()]
class VsSettings {
    [DscProperty(Key)]
    [string] $ProductId

    [DscProperty(Key)]
    [string] $ChannelId

    [DscProperty(Mandatory)]
    [string] $SettingsFile

    [DscProperty()]
    [int] $TimeoutSeconds = 180

    [DscProperty()]
    [string] $LocalAppDataDir = ''

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.ProductId)) {
            throw [System.ArgumentException]::new('ProductId must not be empty.', 'ProductId')
        }
        if ([string]::IsNullOrWhiteSpace($this.ChannelId)) {
            throw [System.ArgumentException]::new('ChannelId must not be empty.', 'ChannelId')
        }
        $null = Resolve-DscFileSystemPath -Path $this.SettingsFile -Name 'SettingsFile'
        if ($this.TimeoutSeconds -le 0) {
            throw [System.ArgumentOutOfRangeException]::new('TimeoutSeconds', 'TimeoutSeconds must be greater than zero.')
        }
    }

    [VsSettings] Get() {
        return [VsSettings]@{
            ProductId       = $this.ProductId
            ChannelId       = $this.ChannelId
            SettingsFile    = $this.SettingsFile
            TimeoutSeconds  = $this.TimeoutSeconds
            LocalAppDataDir = $this.LocalAppDataDir
            InSync          = $this.Test()
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'VsSettings'
        $this.ValidateArguments()

        $resolvedSettings = Resolve-DscFileSystemPath -Path $this.SettingsFile -Name 'SettingsFile'
        if (-not (Test-Path -LiteralPath $resolvedSettings -PathType Leaf -ErrorAction Stop)) {
            return $false
        }

        $instance = Find-DscVsInstance -ProductId $this.ProductId -ChannelId $this.ChannelId
        if ($null -eq $instance -or -not $instance.IsLaunchable) {
            return $false
        }

        $paths = Get-DscVsSettingsPaths -Instance $instance -LocalAppDataDir $this.LocalAppDataDir
        if (-not (Test-Path -LiteralPath $paths.CurrentSettingsPath -PathType Leaf -ErrorAction Stop)) {
            return $false
        }
        if (-not (Test-Path -LiteralPath $paths.StampPath -PathType Leaf -ErrorAction Stop)) {
            return $false
        }

        $expectedHash = (Get-FileHash -LiteralPath $resolvedSettings -Algorithm SHA256 -ErrorAction Stop).Hash
        $recordedHash = (Get-Content -LiteralPath $paths.StampPath -Raw -ErrorAction Stop).Trim()
        return [string]::Equals($recordedHash, $expectedHash, [System.StringComparison]::OrdinalIgnoreCase)
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'VsSettings'
        $this.ValidateArguments()

        $resolvedSettings = Resolve-DscFileSystemPath -Path $this.SettingsFile -Name 'SettingsFile'
        if (-not (Test-Path -LiteralPath $resolvedSettings -PathType Leaf -ErrorAction Stop)) {
            throw [System.IO.FileNotFoundException]::new("Visual Studio settings file '$($this.SettingsFile)' does not exist.", $resolvedSettings)
        }

        $instance = Find-DscVsInstance -ProductId $this.ProductId -ChannelId $this.ChannelId
        if ($null -eq $instance) {
            throw [System.InvalidOperationException]::new("No installed Visual Studio instance matched ProductId '$($this.ProductId)' and ChannelId '$($this.ChannelId)'.")
        }
        if (-not $instance.IsLaunchable) {
            if ($instance.IsRebootRequired) {
                throw [System.InvalidOperationException]::new("Matched Visual Studio instance '$($instance.InstanceId)' at '$($instance.InstallationPath)' is not launchable because a system reboot is required to complete installation. Reboot the machine and retry.")
            }
            throw [System.InvalidOperationException]::new("Matched Visual Studio instance '$($instance.InstanceId)' at '$($instance.InstallationPath)' is incomplete and not launchable (isComplete=$($instance.IsComplete), isLaunchable=$($instance.IsLaunchable)). Repair or finish installing Visual Studio and retry.")
        }

        $paths = Get-DscVsSettingsPaths -Instance $instance -LocalAppDataDir $this.LocalAppDataDir
        $expectedHash = (Get-FileHash -LiteralPath $resolvedSettings -Algorithm SHA256 -ErrorAction Stop).Hash
        if ((Test-Path -LiteralPath $paths.CurrentSettingsPath -PathType Leaf -ErrorAction Stop) -and
            (Test-Path -LiteralPath $paths.StampPath -PathType Leaf -ErrorAction Stop)) {
            $recordedHash = (Get-Content -LiteralPath $paths.StampPath -Raw -ErrorAction Stop).Trim()
            if ([string]::Equals($recordedHash, $expectedHash, [System.StringComparison]::OrdinalIgnoreCase)) {
                return
            }
        }

        if (-not (Test-Path -LiteralPath $instance.ProductPath -PathType Leaf -ErrorAction Stop)) {
            throw [System.IO.FileNotFoundException]::new("Visual Studio executable '$($instance.ProductPath)' was not found.", $instance.ProductPath)
        }

        if (Test-DscVsDevenvRunning -DevenvPath $instance.ProductPath) {
            throw [System.InvalidOperationException]::new("Cannot import Visual Studio settings while devenv.exe is running for '$($instance.InstallationPath)'. Close Visual Studio and retry.")
        }

        $exitCode = Invoke-DscVsDevenvImport -DevenvPath $instance.ProductPath -SettingsFile $resolvedSettings -TimeoutSeconds $this.TimeoutSeconds
        if ($exitCode -ne 0) {
            throw [System.InvalidOperationException]::new("Visual Studio devenv.exe failed to import '$($this.SettingsFile)' (exit $exitCode).")
        }

        Write-DscUtf8NoBomFile -Path $paths.StampPath -Content ($expectedHash + "`n")
    }
}
