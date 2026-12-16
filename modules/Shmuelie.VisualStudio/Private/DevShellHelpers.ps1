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
        [string]$WorkingDirectory
    )

    $request = @{
        Installation     = $Installation
        Architecture     = $Architecture
        HostArchitecture = $HostArchitecture
        WorkingDirectory = $WorkingDirectory
        ModuleManifest   = Join-Path (Split-Path $PSScriptRoot -Parent) 'Shmuelie.VisualStudio.psd1'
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
} catch {
    [Console]::Error.WriteLine("Cannot initialize Visual Studio developer shell: $_")
    exit 1
}
'@
    $bootstrap = $bootstrap.Replace('__REQUEST__', $data)
    @('-NoLogo', '-NoExit', '-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap)))
}
