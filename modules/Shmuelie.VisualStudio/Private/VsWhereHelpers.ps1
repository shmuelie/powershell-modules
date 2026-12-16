function Invoke-VsWhere {
    [CmdletBinding()]
    param(
        [switch]$MSBuild,
        [switch]$Prerelease
    )

    if ($MSBuild) {
        $installerPath = Get-VsInstallerPath
        $vsWhere = if ($installerPath) { Join-Path $installerPath 'vswhere.exe' }
        if (-not $vsWhere -or -not (Test-Path -LiteralPath $vsWhere -PathType Leaf -ErrorAction Stop)) {
            throw 'Cannot discover Visual Studio MSBuild: vswhere.exe was not found in the Visual Studio Installer directory. Install or repair Visual Studio Installer.'
        }

        $json = Invoke-MSBuildVsWhere -Path $vsWhere
        if (-not $json) {
            throw 'Cannot discover Visual Studio MSBuild: vswhere.exe returned no JSON.'
        }
        $instances = ConvertFrom-Json -InputObject ($json -join "`n") -NoEnumerate -ErrorAction Stop
        if ($instances -isnot [array]) {
            throw 'Cannot discover Visual Studio MSBuild: vswhere.exe did not return a JSON array.'
        }
        foreach ($instance in $instances) {
            $installationVersion = $null
            if (-not $instance.installationPath -or
                -not [System.IO.Path]::IsPathFullyQualified([string]$instance.installationPath) -or
                -not [version]::TryParse([string]$instance.installationVersion, [ref]$installationVersion)) {
                throw 'Cannot discover Visual Studio MSBuild: vswhere.exe returned invalid installation metadata.'
            }
            $instance
        }
        return
    }

    $installerPath = Get-VsInstallerPath
    $vsWhere = if ($installerPath) { Join-Path $installerPath 'vswhere.exe' }
    if (-not $vsWhere -or -not (Test-Path -LiteralPath $vsWhere -PathType Leaf -ErrorAction Stop)) {
        throw 'Cannot discover Visual Studio developer environments: vswhere.exe was not found. Install or repair Visual Studio Installer.'
    }

    $json = Invoke-DeveloperVsWhere -Path $vsWhere -Prerelease:$Prerelease
    if (-not $json) {
        throw 'Cannot discover Visual Studio developer environments: vswhere.exe returned no JSON.'
    }
    $instances = ConvertFrom-Json -InputObject ($json -join "`n") -NoEnumerate -ErrorAction Stop
    if ($instances -isnot [array]) {
        throw 'Cannot discover Visual Studio developer environments: vswhere.exe did not return a JSON array.'
    }
    $instances
}

function Invoke-DeveloperVsWhere {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,
        [switch]$Prerelease
    )

    $PSNativeCommandUseErrorActionPreference = $false
    $output = if ($Prerelease) {
        & $Path -products '*' -format json -utf8 -prerelease 2>&1
    } else {
        & $Path -products '*' -format json -utf8 2>&1
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Cannot discover Visual Studio developer environments: vswhere.exe exited with code $LASTEXITCODE. $($output -join "`n")"
    }
    $output
}

function Get-VsDeveloperInstallation {
    [CmdletBinding()]
    param(
        [ValidateSet(2017, 2019, 2022, 2026)]
        [int]$Year,
        [ValidateSet('Release', 'Preview')]
        [string]$Channel = 'Release'
    )

    $installations = foreach ($instance in @(Invoke-VsWhere -Prerelease:($Channel -eq 'Preview') -ErrorAction Stop)) {
        $version = $null
        if (-not [version]::TryParse([string]$instance.installationVersion, [ref]$version) -or
            -not $instance.installationPath -or
            -not [IO.Path]::IsPathFullyQualified([string]$instance.installationPath)) {
            throw 'Cannot discover Visual Studio developer environments: invalid installation metadata.'
        }
        $installedYear = ConvertTo-VsYear -InstallationVersion ([string]$instance.installationVersion)
        if (-not $installedYear -or ($Year -and $Year -ne $installedYear)) { continue }
        if ($instance.isComplete -ne $true -or $instance.isLaunchable -ne $true) { continue }
        if (($instance.isPrerelease -eq $true) -ne ($Channel -eq 'Preview')) { continue }

        $scriptPath = Join-Path $instance.installationPath 'Common7' 'Tools' 'VsDevCmd.bat'
        if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf -ErrorAction Stop)) { continue }
        [pscustomobject]@{
            Year             = $installedYear
            Channel          = $Channel
            Version          = $version.ToString()
            InstallationPath = [IO.Path]::GetFullPath([string]$instance.installationPath)
            ScriptPath       = $scriptPath
        }
    }
    $installations | Sort-Object -Property @(
        @{ Expression = { [version]$_.Version }; Descending = $true },
        @{ Expression = { $_.InstallationPath }; Ascending = $true }
    )
}

function ConvertTo-VsYear {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$InstallationVersion
    )

    $majorText = ($InstallationVersion -split '\.')[0]
    $major = 0
    if (-not [int]::TryParse($majorText, [ref]$major)) { return $null }

    switch ($major) {
        15 { 2017 }
        16 { 2019 }
        17 { 2022 }
        18 { 2026 }
        default { $null }
    }
}

function Invoke-MSBuildVsWhere {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $PSNativeCommandUseErrorActionPreference = $false
    $output = & $Path -products '*' -requires Microsoft.Component.MSBuild -format json -utf8 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Cannot discover Visual Studio MSBuild: vswhere.exe exited with code $LASTEXITCODE. $($output -join "`n")"
    }
    $output
}

function Get-MSBuildDefaultArchitecture {
    [CmdletBinding()]
    param()

    $architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
    if ($architecture -notin @('x86', 'x64', 'arm64')) {
        throw "No supported Visual Studio MSBuild architecture for this operating system: $architecture."
    }
    $architecture
}
