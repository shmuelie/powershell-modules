function Get-VsInstallerPath {
    [CmdletBinding()]
    param()

    $programFilesX86 = ${env:ProgramFiles(x86)}
    if (-not $programFilesX86) {
        $programFilesX86 = [Environment]::GetFolderPath('ProgramFilesX86')
    }
    if (-not $programFilesX86) { return $null }

    Join-Path $programFilesX86 'Microsoft Visual Studio\Installer'
}

function Resolve-VsDevShellWorkingDirectory {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [string]$Path,

        [switch]$PathProvided
    )

    if (-not $PathProvided) {
        $location = Get-Location
        if ($location.Provider.Name -ne 'FileSystem') {
            throw 'Start-DevShell requires a filesystem working directory.'
        }
        return $location.ProviderPath
    }

    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw 'Start-DevShell -WorkingDirectory cannot be empty or whitespace.'
    }

    $resolved = @(Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue)
    if ($resolved.Count -eq 0) {
        throw "Start-DevShell -WorkingDirectory '$Path' was not found."
    }
    if ($resolved[0].Provider.Name -ne 'FileSystem') {
        throw "Start-DevShell -WorkingDirectory '$Path' must resolve to an existing FileSystem directory."
    }

    $directory = Get-Item -LiteralPath $resolved[0].ProviderPath -ErrorAction Stop
    if (-not $directory.PSIsContainer) {
        throw "Start-DevShell -WorkingDirectory '$Path' must resolve to an existing FileSystem directory."
    }

    $directory.FullName
}

function Get-CleanLoginPath {
    [CmdletBinding()]
    param()

    $separator = [System.IO.Path]::PathSeparator
    $segments = foreach ($pathValue in @(
            [Environment]::GetEnvironmentVariable('Path', 'Machine'),
            [Environment]::GetEnvironmentVariable('Path', 'User')
        )) {
        if ($pathValue) {
            $pathValue -split [regex]::Escape($separator) | Where-Object { $_ }
        }
    }

    $installerPath = Get-VsInstallerPath
    if ($installerPath) {
        $segments += $installerPath
    }

    ($segments | Select-Object -Unique) -join $separator
}

function ConvertTo-VsDevShellLaunchOptions {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [string[]]$ArgumentList
    )

    if ($null -eq $ArgumentList) {
        $ArgumentList = @()
    }

    foreach ($argument in $ArgumentList) {
        if ($null -eq $argument) {
            throw 'Start-DevShell -ArgumentList cannot contain null elements.'
        }
        if ($argument.Contains([char]0)) {
            throw 'Start-DevShell -ArgumentList cannot contain null characters.'
        }
    }

    $invocationMode = 'Interactive'
    $invocationTarget = $null
    $invocationArguments = @()
    $startupArguments = @()

    $entryPointIndex = -1
    $entryPointMode = $null
    for ($index = 0; $index -lt $ArgumentList.Count; $index++) {
        if ($ArgumentList[$index] -match '^(?i)-{1,2}(command|c|file|f)$') {
            $entryPointIndex = $index
            $entryPointMode = if ($ArgumentList[$index] -match '^(?i)-{1,2}(file|f)$') { 'File' } else { 'Command' }
            break
        }
    }

    if ($entryPointIndex -ge 0) {
        if ($entryPointIndex -ge ($ArgumentList.Count - 1)) {
            throw "Start-DevShell -ArgumentList $($ArgumentList[$entryPointIndex]) requires a following value."
        }
        if ($entryPointIndex -gt 0) {
            $startupArguments = @($ArgumentList[0..($entryPointIndex - 1)])
        }
        $invocationMode = $entryPointMode
        $invocationTarget = $ArgumentList[$entryPointIndex + 1]
        if ($null -eq $invocationTarget) {
            throw "Start-DevShell -ArgumentList $($ArgumentList[$entryPointIndex]) requires a non-null value."
        }
        if (($entryPointIndex + 2) -lt $ArgumentList.Count) {
            $invocationArguments = @($ArgumentList[($entryPointIndex + 2)..($ArgumentList.Count - 1)])
        }
    } else {
        $startupArguments = @($ArgumentList)
    }

    foreach ($argument in $startupArguments) {
        if ($argument -match '^(?i)-{1,2}(encodedcommand|ec|encodedarguments)$') {
            throw "Start-DevShell -ArgumentList does not support passing $argument because Start-DevShell uses -EncodedCommand internally."
        }
    }

    $hasNoLogo = $startupArguments | Where-Object { $_ -match '^(?i)-{1,2}nologo$' } | Select-Object -First 1
    $hasNoExit = $startupArguments | Where-Object { $_ -match '^(?i)-{1,2}noexit$' } | Select-Object -First 1
    $keepSessionOpen = $invocationMode -eq 'Interactive' -or [bool]$hasNoExit

    $launchArguments = @()
    if (-not $hasNoLogo) {
        $launchArguments += '-NoLogo'
    }
    if ($invocationMode -eq 'Interactive' -and -not $hasNoExit) {
        $launchArguments += '-NoExit'
    }
    if ($startupArguments.Count -gt 0) {
        $launchArguments += $startupArguments
    }

    [pscustomobject]@{
        LaunchArguments    = @($launchArguments)
        InvocationMode     = $invocationMode
        InvocationTarget   = $invocationTarget
        InvocationArgs     = @($invocationArguments)
        KeepSessionOpen    = $keepSessionOpen
    }
}

function Invoke-DevShellProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Environment,

        [Parameter(Mandatory)]
        [string[]]$ArgumentList,

        [Parameter(Mandatory)]
        [string]$WorkingDirectory
    )

    $process = [Diagnostics.Process]::new()
    try {
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = Join-Path $PSHOME 'pwsh.exe'
        $start.UseShellExecute = $false
        $start.WorkingDirectory = $WorkingDirectory
        foreach ($argument in $ArgumentList) { $start.ArgumentList.Add($argument) }
        foreach ($key in $Environment.Keys) {
            if ($null -eq $Environment[$key]) {
                $null = $start.Environment.Remove($key)
            } else {
                $start.Environment[$key] = [string]$Environment[$key]
            }
        }
        $process.StartInfo = $start
        if (-not $process.Start()) { throw 'Could not start the Visual Studio developer shell.' }
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) {
            throw "Visual Studio developer shell exited with code $($process.ExitCode)."
        }
    } finally {
        $process.Dispose()
    }
}

function Get-VsCleanChildEnvironment {
    [CmdletBinding()]
    param()

    $environment = @{}
    foreach ($entry in (Get-VsEnvironmentSnapshot).GetEnumerator()) {
        if ($entry.Key -match '^(?:VSCMD_|__VSCMD_|VSINSTALLDIR$|VCINSTALLDIR$|VCTools|DevEnvDir$|VisualStudioVersion$|WindowsSDK|WindowsSdk|UniversalCRTSdkDir$|UCRTVersion$|ExtensionSdkDir$|NETFXSDKDir$|FrameworkDir|FrameworkVersion|Framework40Version$|DevShellId$|INCLUDE$|LIB$|LIBPATH$|__DOTNET_)') {
            $value = [Environment]::GetEnvironmentVariable($entry.Key, 'User')
            if ($null -eq $value) { $value = [Environment]::GetEnvironmentVariable($entry.Key, 'Machine') }
            $environment[$entry.Key] = $value
        }
    }
    $originals = Get-Variable -Name VsEnvironmentOriginals -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($originals) {
        foreach ($key in $originals.Keys) { $environment[$key] = $originals[$key] }
    }
    $environment['PATH'] = Get-CleanLoginPath
    $environment
}

function Get-VsDevShellArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Installation,
        [Parameter(Mandatory)]
        [string]$Architecture,
        [Parameter(Mandatory)]
        [string]$HostArchitecture,
        [Parameter(Mandatory)]
        [string]$WorkingDirectory,
        [AllowNull()]
        [string[]]$ArgumentList
    )

    $launchOptions = ConvertTo-VsDevShellLaunchOptions -ArgumentList $ArgumentList

    $request = @{
        Installation     = $Installation
        Architecture     = $Architecture
        HostArchitecture = $HostArchitecture
        WorkingDirectory = $WorkingDirectory
        ModuleManifest   = Join-Path (Split-Path $PSScriptRoot -Parent) 'Shmuelie.VisualStudio.psd1'
        InvocationMode   = $launchOptions.InvocationMode
        InvocationTarget = $launchOptions.InvocationTarget
        InvocationArgs   = $launchOptions.InvocationArgs
        KeepSessionOpen  = $launchOptions.KeepSessionOpen
    } | ConvertTo-Json -Depth 5 -Compress
    $data = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($request))
    $bootstrap = @'
try {
    $request = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__REQUEST__')) | ConvertFrom-Json -ErrorAction Stop
    $module = Import-Module -Name $request.ModuleManifest -PassThru -ErrorAction Stop
    Set-Location -LiteralPath $request.WorkingDirectory -ErrorAction Stop
    & $module {
        param($request)
        Initialize-VsDeveloperEnvironment -Installation $request.Installation -Architecture $request.Architecture -HostArchitecture $request.HostArchitecture
    } $request
    if ($request.InvocationMode -ne 'Interactive') {
        $global:LASTEXITCODE = $null
    }
    if ($request.InvocationMode -eq 'Command') {
        & ([scriptblock]::Create([string]$request.InvocationTarget)) @($request.InvocationArgs)
    } elseif ($request.InvocationMode -eq 'File') {
        & ([string]$request.InvocationTarget) @($request.InvocationArgs)
    }
    if ($request.InvocationMode -ne 'Interactive') {
        $success = $?
        if (-not $success) {
            $exitCode = if ($null -ne $global:LASTEXITCODE -and [int]$global:LASTEXITCODE -ne 0) { [int]$global:LASTEXITCODE } else { 1 }
        } else {
            $exitCode = if ($null -ne $global:LASTEXITCODE) { [int]$global:LASTEXITCODE } else { 0 }
        }
        $global:LASTEXITCODE = $exitCode
        if (-not $request.KeepSessionOpen) {
            exit $exitCode
        }
    }
} catch {
    [Console]::Error.WriteLine("Cannot initialize Visual Studio developer shell: $_")
    exit 1
}
'@
    $bootstrap = $bootstrap.Replace('__REQUEST__', $data)
    @($launchOptions.LaunchArguments + @('-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))))
}
