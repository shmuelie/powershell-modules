<#
.SYNOPSIS
    Build one independently versioned module into a publishable staging directory.
.PARAMETER Module
    Published module directory name under modules/, or the explicit unpublished
    Shmuelie.AppInstall.Experimental module under experimental/. The latter is
    not part of ordinary Windows builds or the supported validation catalog.
.PARAMETER OutputPath
    Literal filesystem artifact root. Defaults to artifacts/.
    Only the selected module's version directory is replaced.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Shmuelie.Git', 'Shmuelie.GitHub', 'Shmuelie.Copilot', 'Shmuelie.Node', 'Shmuelie.DotNet', 'Shmuelie.Utilities', 'Shmuelie.Dsc', 'Shmuelie.VisualStudio', 'Shmuelie.Windows', 'Shmuelie.WinRT', 'Shmuelie.MicrosoftStore', 'Shmuelie.PackageManagement', 'Shmuelie.DevTunnel', 'Shmuelie.Tui', 'Shmuelie.Tui.Spectre', 'Shmuelie.AppInstall.Experimental')]
    [string]$Module,

    [string]$OutputPath
)

function Invoke-RetryingDelete {
    # Safety net for transient lock errors (e.g. antivirus briefly holding a
    # file).  Only catches IO/access-denied errors; other errors still propagate.
    param(
        [Parameter(Mandatory)][string]$Path,
        [int]$MaxAttempts = 3,
        [int]$DelayMs = 300
    )
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
            return
        }
        catch [System.IO.IOException], [System.UnauthorizedAccessException] {
            if ($attempt -ge $MaxAttempts) { throw }
            Start-Sleep -Milliseconds $DelayMs
        }
    }
}

function Test-BuildModuleManifest {
    param([Parameter(Mandatory)][string]$LiteralPath)

    if ([System.Management.Automation.WildcardPattern]::Escape($LiteralPath) -ceq $LiteralPath) {
        return Test-ModuleManifest -Path $LiteralPath -ErrorAction Stop
    }

    # Test-ModuleManifest also wildcard-resolves files referenced by the manifest.
    # Escaping just -Path is insufficient; validate an isolated copy, never a link.
    $directory = [System.IO.Path]::GetDirectoryName($LiteralPath)
    $items = @((Get-Item -LiteralPath $directory -Force)) +
        @(Get-ChildItem -LiteralPath $directory -Recurse -Force)
    foreach ($item in $items) {
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            throw "Cannot create a manifest validation view from a linked item: '$($item.FullName)'."
        }
    }

    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    if ([System.Management.Automation.WildcardPattern]::Escape($tempRoot) -cne $tempRoot) {
        throw "Manifest validation requires a temporary directory without wildcard or escape characters: '$tempRoot'."
    }
    $viewRoot = Join-Path $tempRoot "psmod-validate-$([guid]::NewGuid().ToString('N'))"
    $created = $false
    try {
        New-Item -Path $viewRoot -ItemType Directory -ErrorAction Stop | Out-Null
        $created = $true
        # Preserve the module/version directory names for framework validation.
        $parentName = [System.IO.Path]::GetFileName([System.IO.Path]::GetDirectoryName($directory))
        $viewParent = Join-Path $viewRoot $parentName
        New-Item -Path $viewParent -ItemType Directory -ErrorAction Stop | Out-Null
        $viewDirectory = Join-Path $viewParent ([System.IO.Path]::GetFileName($directory))
        Copy-Item -LiteralPath $directory -Destination $viewDirectory -Recurse -Force -ErrorAction Stop
        $viewManifest = Join-Path $viewDirectory ([System.IO.Path]::GetFileName($LiteralPath))
        Test-ModuleManifest -Path $viewManifest -ErrorAction Stop
    } finally {
        if ($created) {
            Remove-Item -LiteralPath $viewRoot -Recurse -Force -ErrorAction Stop
        }
    }
}

function Test-RequiresLiteralBuildView {
    param([Parameter(Mandatory)][string]$Path)

    return ($Path.Contains('`') -or
        [System.Management.Automation.WildcardPattern]::Escape($Path) -cne $Path)
}

function Get-WildcardSafeTemporaryRoot {
    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    if ([System.Management.Automation.WildcardPattern]::Escape($tempRoot) -cne $tempRoot) {
        throw "Predictor build requires a temporary directory without wildcard or escape characters: '$tempRoot'."
    }
    return $tempRoot
}

function Get-ProjectAssemblyName {
    param([Parameter(Mandatory)][string]$ProjectPath)

    [xml]$xml = Get-Content -LiteralPath $ProjectPath -Raw -ErrorAction Stop
    foreach ($group in @($xml.Project.PropertyGroup)) {
        foreach ($candidate in @($group.AssemblyName)) {
            $value = [string]$candidate
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                return $value.Trim()
            }
        }
    }
    return [System.IO.Path]::GetFileNameWithoutExtension($ProjectPath)
}

function Build-PredictorProject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProjectPath,
        [Parameter(Mandatory)][string]$BuildOutputPath,
        [Parameter(Mandatory)][string]$DestinationDirectory,
        [Parameter(Mandatory)][string]$ModuleName
    )

    $assemblyName = Get-ProjectAssemblyName -ProjectPath $ProjectPath
    $tempViewRoot = $null
    $projectToBuild = $null
    $buildOutputToUse = $null
    $dotnetScratchRoot = $null
    $savedEnvironment = @{}

    try {
        if ((Test-RequiresLiteralBuildView -Path $ProjectPath) -or
            (Test-RequiresLiteralBuildView -Path $BuildOutputPath)) {
            $tempRoot = Get-WildcardSafeTemporaryRoot
            $tempViewRoot = Join-Path $tempRoot "psmod-predictor-$([guid]::NewGuid().ToString('N'))"
        } else {
            $tempViewRoot = Join-Path ([System.IO.Path]::GetDirectoryName($BuildOutputPath)) ".predictor-view-$([guid]::NewGuid().ToString('N'))"
        }
        $null = [System.IO.Directory]::CreateDirectory($tempViewRoot)
        $viewPredictor = Join-Path $tempViewRoot 'Predictor'
        Copy-Item -LiteralPath ([System.IO.Path]::GetDirectoryName($ProjectPath)) -Destination $viewPredictor -Recurse -Force -ErrorAction Stop
        $projectToBuild = Join-Path $viewPredictor ([System.IO.Path]::GetFileName($ProjectPath))
        $buildOutputToUse = Join-Path $tempViewRoot 'build-output'

        $dotnetScratchRoot = Join-Path $tempViewRoot 'dotnet-temp'
        $null = [System.IO.Directory]::CreateDirectory($dotnetScratchRoot)
        $envOverrides = @{
            TEMP = $dotnetScratchRoot
            TMP = $dotnetScratchRoot
            TMPDIR = $dotnetScratchRoot
            NUGET_SCRATCH = $dotnetScratchRoot
            UseSharedCompilation = 'false'
            MSBUILDDISABLENODEREUSE = '1'
            DOTNET_CLI_DO_NOT_USE_MSBUILD_SERVER = '1'
        }
        foreach ($name in $envOverrides.Keys) {
            $savedEnvironment[$name] = if (Test-Path -LiteralPath "Env:$name") {
                (Get-Item -LiteralPath "Env:$name").Value
            } else {
                $null
            }
            Set-Item -LiteralPath "Env:$name" -Value $envOverrides[$name]
        }

        $buildOutput = @(& dotnet build $projectToBuild `
            --configuration Release `
            --output $buildOutputToUse `
            --nologo 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "$assemblyName build failed for $ModuleName.`n$($buildOutput -join [Environment]::NewLine)"
        }
        Copy-Item -LiteralPath (Join-Path $buildOutputToUse "$assemblyName.dll") -Destination (Join-Path $DestinationDirectory "$assemblyName.dll") -ErrorAction Stop
    } finally {
        foreach ($name in $savedEnvironment.Keys) {
            if ($null -eq $savedEnvironment[$name]) {
                Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
            } else {
                Set-Item -LiteralPath "Env:$name" -Value $savedEnvironment[$name]
            }
        }
        if ($dotnetScratchRoot -and (Test-Path -LiteralPath $dotnetScratchRoot)) {
            Remove-Item -LiteralPath $dotnetScratchRoot -Recurse -Force -ErrorAction Stop
        }
        if ($tempViewRoot -and (Test-Path -LiteralPath $tempViewRoot)) {
            Remove-Item -LiteralPath $tempViewRoot -Recurse -Force -ErrorAction Stop
        }
    }
}

function Get-OwnedBuildDirectory {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$RelativePath
    )

    $path = [System.IO.Path]::GetFullPath((Join-Path $Root $RelativePath))
    $relative = [System.IO.Path]::GetRelativePath($Root, $path)
    if ($relative -cne $RelativePath -or [System.IO.Path]::IsPathRooted($relative) -or
        $relative -in '.', '..' -or $relative.StartsWith("..$([System.IO.Path]::DirectorySeparatorChar)")) {
        throw "Build directory must be exactly '$RelativePath' beneath '$Root'."
    }
    $current = $path
    while ($true) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if (-not $item.PSIsContainer -or ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
                throw "Build directory must be an ordinary filesystem directory: '$current'."
            }
        }
        if ($current -eq $Root) { break }
        $current = [System.IO.Path]::GetDirectoryName($current)
    }
    return $path
}

$ErrorActionPreference = 'Stop'
$repoRoot = [System.IO.Path]::GetDirectoryName($PSScriptRoot)
$sourceRoot = if ($Module -eq 'Shmuelie.AppInstall.Experimental') { 'experimental' } else { 'modules' }
$source = Join-Path $repoRoot $sourceRoot $Module
$manifestPath = Join-Path $source "$Module.psd1"
$manifest = Test-BuildModuleManifest -LiteralPath $manifestPath

if (-not $OutputPath) {
    $OutputPath = Join-Path $repoRoot 'artifacts'
}

$provider = $null
$drive = $null
$OutputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath, [ref]$provider, [ref]$drive)
if ($provider.Name -ne 'FileSystem') {
    throw 'OutputPath must refer to the filesystem.'
}
$OutputPath = [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath($OutputPath))
$stage = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath (Join-Path $Module $manifest.Version.ToString())
if (Test-Path -LiteralPath $stage) {
    Invoke-RetryingDelete $stage
}
New-Item -Path $stage -ItemType Directory -Force | Out-Null

foreach ($name in @("$Module.psd1", 'README.md', 'CHANGELOG.md')) {
    Copy-Item -LiteralPath (Join-Path $source $name) -Destination (Join-Path $stage $name)
}

$sourcePsm1 = Join-Path $source "$Module.psm1"
$stagedPsm1 = Join-Path $stage "$Module.psm1"
$dscResourcesDir = Join-Path $source 'DscResources'
$dscResourceFiles = if (Test-Path -LiteralPath $dscResourcesDir -PathType Container) {
    @(Get-ChildItem -LiteralPath $dscResourcesDir -Filter '*.ps1' -File | Sort-Object Name)
} else {
    @()
}
if ($dscResourceFiles.Count -gt 0) {
    # PowerShell class-based DSC resources must be defined directly in the root
    # .psm1 AST so `using module` and the DSC v3 PowerShell adapter can discover
    # them. Assemble the per-resource source files into the staged root module
    # and omit DscResources/ from the staged output so the source loader does
    # not dot-source duplicate class definitions.
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($resourceFile in $dscResourceFiles) {
        $parts.Add((Get-Content -LiteralPath $resourceFile.FullName -Raw).TrimEnd())
    }
    $parts.Add((Get-Content -LiteralPath $sourcePsm1 -Raw).TrimEnd())
    $assembled = ($parts -join "`r`n`r`n") + "`r`n"
    [System.IO.File]::WriteAllText($stagedPsm1, $assembled, [System.Text.UTF8Encoding]::new($false))
} else {
    Copy-Item -LiteralPath $sourcePsm1 -Destination $stagedPsm1
}

$stagedScripts = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
foreach ($script in @(Get-ChildItem -LiteralPath $source -Filter '*.ps1' -File)) {
    Copy-Item -LiteralPath $script.FullName -Destination (Join-Path $stage $script.Name)
    $stagedScripts.Add($script)
}
foreach ($scriptFolder in @('Private', 'Public')) {
    $folderPath = Join-Path $source $scriptFolder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        Copy-Item -LiteralPath $folderPath -Destination (Join-Path $stage $scriptFolder) -Recurse
        foreach ($script in @(Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File -Recurse)) {
            $stagedScripts.Add($script)
        }
    }
}
if ($manifest.ExportedFunctions.Count -gt 0 -and $stagedScripts.Count -eq 0) {
    throw "$Module declares FunctionsToExport but has no script files to stage."
}
$classes = Join-Path $source 'Classes'
if (Test-Path -LiteralPath $classes) {
    Copy-Item -LiteralPath $classes -Destination (Join-Path $stage 'Classes') -Recurse
}
foreach ($format in Get-ChildItem -LiteralPath $source -Filter '*.format.ps1xml') {
    Copy-Item -LiteralPath $format.FullName -Destination (Join-Path $stage $format.Name)
}

if (Test-Path -LiteralPath (Join-Path $source 'Predictor')) {
    $predictorProjects = @(Get-ChildItem -LiteralPath (Join-Path $source 'Predictor') -Filter '*.csproj' -File | Sort-Object Name)
    if ($predictorProjects.Count -gt 0) {
        $bin = Join-Path $stage 'bin'
        New-Item -Path $bin -ItemType Directory -Force | Out-Null
        foreach ($index in 0..($predictorProjects.Count - 1)) {
            $project = $predictorProjects[$index]
            $predictorBuildRelative = if ($predictorProjects.Count -eq 1) {
                '.predictor-build'
            } else {
                ".predictor-build-$([System.IO.Path]::GetFileNameWithoutExtension($project.Name))"
            }
            $predictorBuild = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath $predictorBuildRelative
            if (Test-Path -LiteralPath $predictorBuild) {
                Invoke-RetryingDelete $predictorBuild
            }
            try {
                Build-PredictorProject -ProjectPath $project.FullName -BuildOutputPath $predictorBuild -DestinationDirectory $bin -ModuleName $Module
            } finally {
                if (Test-Path -LiteralPath $predictorBuild) {
                    Invoke-RetryingDelete $predictorBuild
                }
            }
        }
    }
}

if ($Module -eq 'Shmuelie.Windows') {
    $bin = Join-Path $stage 'bin'
    $cmdletsBuild = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath '.windows-cmdlets-build'
    if (Test-Path -LiteralPath $cmdletsBuild) {
        Remove-Item -LiteralPath $cmdletsBuild -Recurse -Force
    }
    New-Item -Path $bin -ItemType Directory -Force | Out-Null
    dotnet build (Join-Path $source 'Cmdlets' 'Shmuelie.Windows.Cmdlets.csproj') `
        --configuration Release `
        --output $cmdletsBuild `
        "-bl:$(Join-Path $OutputPath "windows-cmdlets-$([guid]::NewGuid()).binlog")" `
        --nologo
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.Windows.Cmdlets build failed.'
    }
    Copy-Item -LiteralPath (Join-Path $cmdletsBuild 'Shmuelie.Windows.Cmdlets.dll') -Destination (Join-Path $bin 'Shmuelie.Windows.Cmdlets.dll')
    $cmdletsHelpDir = Join-Path $cmdletsBuild 'en-US'
    if (Test-Path -LiteralPath $cmdletsHelpDir -PathType Container) {
        $destHelpDir = Join-Path $bin 'en-US'
        New-Item -Path $destHelpDir -ItemType Directory -Force | Out-Null
        foreach ($helpItem in Get-ChildItem -LiteralPath $cmdletsHelpDir) {
            Copy-Item -LiteralPath $helpItem.FullName -Destination $destHelpDir -Recurse -Force
        }
    }
    Remove-Item -LiteralPath $cmdletsBuild -Recurse -Force

    $appInstallerBuild = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath '.windows-appinstaller-build'
    if (Test-Path -LiteralPath $appInstallerBuild) {
        Remove-Item -LiteralPath $appInstallerBuild -Recurse -Force
    }
    # Publish (not build) so the WinRT projection runtime assemblies
    # (Microsoft.Windows.SDK.NET.dll / WinRT.Runtime.dll) are emitted alongside
    # the cmdlet assembly; a plain build leaves them out and the WinRT calls fail
    # to load at runtime.
    dotnet publish (Join-Path $source 'Cmdlets.AppInstaller' 'Shmuelie.Windows.AppInstaller.csproj') `
        --configuration Release `
        --output $appInstallerBuild `
        "-bl:$(Join-Path $OutputPath "windows-appinstaller-$([guid]::NewGuid()).binlog")" `
        --nologo
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.Windows.AppInstaller publish failed.'
    }
    foreach ($dll in 'Shmuelie.Windows.AppInstaller.dll', 'Microsoft.Windows.SDK.NET.dll', 'WinRT.Runtime.dll') {
        Copy-Item -LiteralPath (Join-Path $appInstallerBuild $dll) -Destination (Join-Path $bin $dll)
    }
    $destHelpDir = Join-Path $bin 'en-US'
    New-Item -Path $destHelpDir -ItemType Directory -Force | Out-Null
    foreach ($helpItem in Get-ChildItem -LiteralPath (Join-Path $appInstallerBuild 'en-US')) {
        Copy-Item -LiteralPath $helpItem.FullName -Destination $destHelpDir -Recurse -Force
    }
    Remove-Item -LiteralPath $appInstallerBuild -Recurse -Force
}

if ($Module -eq 'Shmuelie.WinRT') {
    $bin = Join-Path $stage 'bin'
    New-Item -Path $bin -ItemType Directory -Force | Out-Null
    $winrtBuild = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath '.winrt-cmdlets-build'
    if (Test-Path -LiteralPath $winrtBuild) {
        Remove-Item -LiteralPath $winrtBuild -Recurse -Force
    }
    dotnet publish (Join-Path $source 'Cmdlets' 'Shmuelie.WinRT.Cmdlets.csproj') `
        --configuration Release `
        --output $winrtBuild `
        "-bl:$(Join-Path $OutputPath "winrt-cmdlets-$([guid]::NewGuid()).binlog")" `
        --nologo
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.WinRT.Cmdlets publish failed.'
    }
    foreach ($dll in 'Shmuelie.WinRT.Cmdlets.dll', 'Microsoft.Windows.SDK.NET.dll', 'WinRT.Runtime.dll') {
        Copy-Item -LiteralPath (Join-Path $winrtBuild $dll) -Destination (Join-Path $bin $dll)
    }
    Copy-Item -LiteralPath (Join-Path $winrtBuild 'en-US') -Destination (Join-Path $bin 'en-US') -Recurse
    Remove-Item -LiteralPath $winrtBuild -Recurse -Force
}

if ($Module -eq 'Shmuelie.Tui') {
    $bin = Join-Path $stage 'bin'
    New-Item -Path $bin -ItemType Directory -Force | Out-Null
    $tuiBuild = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath '.tui-cmdlets-build'
    if (Test-Path -LiteralPath $tuiBuild) {
        Remove-Item -LiteralPath $tuiBuild -Recurse -Force
    }
    dotnet build (Join-Path $source 'Cmdlets' 'Shmuelie.Tui.Cmdlets.csproj') `
        --configuration Release `
        --output $tuiBuild `
        "-bl:$(Join-Path $OutputPath "tui-cmdlets-$([guid]::NewGuid()).binlog")" `
        --nologo
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.Tui.Cmdlets build failed.'
    }
    Copy-Item -LiteralPath (Join-Path $tuiBuild 'Shmuelie.Tui.Cmdlets.dll') -Destination (Join-Path $bin 'Shmuelie.Tui.Cmdlets.dll')
    $tuiHelpDir = Join-Path $tuiBuild 'en-US'
    if (Test-Path -LiteralPath $tuiHelpDir -PathType Container) {
        $destHelpDir = Join-Path $bin 'en-US'
        New-Item -Path $destHelpDir -ItemType Directory -Force | Out-Null
        foreach ($helpItem in Get-ChildItem -LiteralPath $tuiHelpDir) {
            Copy-Item -LiteralPath $helpItem.FullName -Destination $destHelpDir -Recurse -Force
        }
    }
    Remove-Item -LiteralPath $tuiBuild -Recurse -Force
}

if ($Module -eq 'Shmuelie.Tui.Spectre') {
    $bin = Join-Path $stage 'bin'
    $lib = Join-Path $bin 'lib'
    New-Item -Path $lib -ItemType Directory -Force | Out-Null

    $spectreCmdletsBuild = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath '.spectre-cmdlets-build'
    if (Test-Path -LiteralPath $spectreCmdletsBuild) {
        Remove-Item -LiteralPath $spectreCmdletsBuild -Recurse -Force
    }
    dotnet build (Join-Path $source 'Cmdlets' 'Shmuelie.Tui.Spectre.Cmdlets.csproj') `
        --configuration Release `
        --output $spectreCmdletsBuild `
        "-bl:$(Join-Path $OutputPath "spectre-cmdlets-$([guid]::NewGuid()).binlog")" `
        --nologo
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.Tui.Spectre.Cmdlets build failed.'
    }
    Copy-Item -LiteralPath (Join-Path $spectreCmdletsBuild 'Shmuelie.Tui.Spectre.Cmdlets.dll') -Destination (Join-Path $bin 'Shmuelie.Tui.Spectre.Cmdlets.dll')
    $spectreHelpDir = Join-Path $spectreCmdletsBuild 'en-US'
    if (Test-Path -LiteralPath $spectreHelpDir -PathType Container) {
        $destHelpDir = Join-Path $bin 'en-US'
        New-Item -Path $destHelpDir -ItemType Directory -Force | Out-Null
        foreach ($helpItem in Get-ChildItem -LiteralPath $spectreHelpDir) {
            Copy-Item -LiteralPath $helpItem.FullName -Destination $destHelpDir -Recurse -Force
        }
    }
    Remove-Item -LiteralPath $spectreCmdletsBuild -Recurse -Force

    $spectreEngineBuild = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath '.spectre-engine-build'
    if (Test-Path -LiteralPath $spectreEngineBuild) {
        Remove-Item -LiteralPath $spectreEngineBuild -Recurse -Force
    }
    dotnet publish (Join-Path $source 'Engine' 'Shmuelie.Tui.Spectre.Engine.csproj') `
        --configuration Release `
        --output $spectreEngineBuild `
        "-bl:$(Join-Path $OutputPath "spectre-engine-$([guid]::NewGuid()).binlog")" `
        --nologo
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.Tui.Spectre.Engine publish failed.'
    }
    foreach ($libFile in 'Shmuelie.Tui.Spectre.Engine.dll', 'Shmuelie.Tui.Spectre.Engine.deps.json', 'Spectre.Console.dll', 'Spectre.Console.Ansi.dll') {
        Copy-Item -LiteralPath (Join-Path $spectreEngineBuild $libFile) -Destination (Join-Path $lib $libFile)
    }
    Remove-Item -LiteralPath $spectreEngineBuild -Recurse -Force
}

if ($Module -eq 'Shmuelie.AppInstall.Experimental') {
    $bin = Join-Path $stage 'bin'
    New-Item -Path $bin -ItemType Directory -Force | Out-Null
    $appInstallBuild = Get-OwnedBuildDirectory -Root $OutputPath -RelativePath '.experimental-appinstall-build'
    if (Test-Path -LiteralPath $appInstallBuild) {
        Remove-Item -LiteralPath $appInstallBuild -Recurse -Force
    }
    dotnet publish (Join-Path $source 'Cmdlets.AppInstall' 'Shmuelie.Windows.AppInstall.csproj') `
        --configuration Release `
        --output $appInstallBuild `
        "-bl:$(Join-Path $OutputPath "windows-appinstall-$([guid]::NewGuid()).binlog")" `
        --nologo
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.Windows.AppInstall publish failed.'
    }
    foreach ($dependency in 'Shmuelie.Windows.AppInstall.dll', 'Microsoft.Windows.SDK.NET.dll', 'WinRT.Runtime.dll') {
        Copy-Item -LiteralPath (Join-Path $appInstallBuild $dependency) -Destination (Join-Path $bin $dependency)
    }
    Copy-Item -LiteralPath (Join-Path $appInstallBuild 'en-US') -Destination (Join-Path $bin 'en-US') -Recurse
    Remove-Item -LiteralPath $appInstallBuild -Recurse -Force
}

if ($Module -eq 'Shmuelie.Windows') {
    & (Join-Path $PSScriptRoot 'Assert-ModulePublishable.ps1') -Module $Module -Path $stage
}

# Validate the staged module in a short-lived child pwsh process so that every
# DLL file handle is released when the child exits.  The stage directory is
# never locked in the parent process, allowing a same-process rebuild to delete
# it freely. Manifest validation views are removed before importing the actual stage.
# The manifest path is forwarded through an environment variable rather than
# interpolated into the command string, eliminating any path-injection risk.
$stagedManifest = Join-Path $stage "$Module.psd1"
$envKey = 'PSMOD_VALIDATE_MANIFEST'
$hadSavedEnv = Test-Path -LiteralPath "Env:$envKey"
$savedEnv = if ($hadSavedEnv) { (Get-Item -LiteralPath "Env:$envKey").Value } else { $null }
try {
    Set-Item -LiteralPath "Env:$envKey" -Value $stagedManifest
    $childCommand = [scriptblock]::Create("function Test-BuildModuleManifest {`n${function:Test-BuildModuleManifest}`n}`n" + {
        $ErrorActionPreference = 'Stop'
        Test-BuildModuleManifest -LiteralPath $env:PSMOD_VALIDATE_MANIFEST | Out-Null
        $imported = Import-Module -Name $env:PSMOD_VALIDATE_MANIFEST -Force -PassThru -ErrorAction Stop
        Remove-Module -ModuleInfo $imported -Force -ErrorAction Stop
    }.ToString())
    $childOut = & pwsh -NoProfile -NonInteractive -Command $childCommand 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Staged module validation failed (exit $LASTEXITCODE):`n$($childOut -join [System.Environment]::NewLine)"
    }
} finally {
    if ($hadSavedEnv) {
        Set-Item -LiteralPath "Env:$envKey" -Value $savedEnv
    } else {
        Remove-Item -LiteralPath "Env:$envKey" -ErrorAction SilentlyContinue
    }
}

Get-Item -LiteralPath $stage