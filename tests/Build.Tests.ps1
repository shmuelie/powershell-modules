#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }
<#
.SYNOPSIS
    Validates that Build-Module.ps1 can be called multiple times in the same
    PowerShell process without hitting DLL-lock errors on the stage directory,
    treats source/output paths literally, and cleans temporary validation views.

    Regression test for GitHub issue #154: a second Build-Module call would fail
    with "access denied" trying to delete the stage directory because the binary
    module DLL was held in the parent process's non-collectible ALC.  The fix
    uses a short-lived child pwsh process for staged-module validation so that
    every DLL handle is released on child exit.
#>

BeforeAll {
    $script:repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $script:buildScript = Join-Path $script:repoRoot 'build' 'Build-Module.ps1'
    $script:tempRoot = [System.IO.Path]::GetTempPath()
}

Describe 'Build-Module literal paths' -Tag 'LiteralPaths' {
    BeforeAll {
        $script:caseRoots = [System.Collections.Generic.List[string]]::new()

        function New-LiteralBuildFixture {
            param(
                [string]$RepositoryName = 'repo-[ab]',
                [string]$Module = 'Shmuelie.Dsc'
            )

            $repository = Join-Path $script:caseRoot $RepositoryName
            $build = Join-Path $repository 'build'
            $source = Join-Path $repository 'modules' $Module
            $null = [System.IO.Directory]::CreateDirectory($build)
            $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($source))
            Copy-Item -LiteralPath $script:buildScript -Destination (Join-Path $build 'Build-Module.ps1')
            Copy-Item -LiteralPath (Join-Path $script:repoRoot 'build' 'Assert-ModulePublishable.ps1') -Destination $build
            if ($Module -eq 'Shmuelie.Dsc') {
                Copy-Item -LiteralPath (Join-Path $script:repoRoot 'modules' $Module) -Destination $source -Recurse
            } else {
                $null = [System.IO.Directory]::CreateDirectory($source)
                Set-Content -LiteralPath (Join-Path $source "$Module.psd1") -Value "@{ RootModule = '$Module.psm1'; ModuleVersion = '0.1.0'; FunctionsToExport = @() }"
                Set-Content -LiteralPath (Join-Path $source "$Module.psm1") -Value '# Isolated build fixture.'
                Set-Content -LiteralPath (Join-Path $source 'README.md') -Value 'Fixture'
                Set-Content -LiteralPath (Join-Path $source 'CHANGELOG.md') -Value 'Fixture'
                switch ($Module) {
                    'Shmuelie.Git' {
                        $predictor = Join-Path $source 'Predictor'
                        $null = [System.IO.Directory]::CreateDirectory($predictor)
                        Set-Content -LiteralPath (Join-Path $predictor 'WorktreePredictor.csproj') -Value @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
  </PropertyGroup>
</Project>
'@
                    }
                    'Shmuelie.Windows' {
                        $predictor = Join-Path $source 'Predictor'
                        $null = [System.IO.Directory]::CreateDirectory($predictor)
                        Set-Content -LiteralPath (Join-Path $predictor 'WindowsTerminalPredictor.csproj') -Value @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
  </PropertyGroup>
</Project>
'@
                        $cmdlets = Join-Path $source 'Cmdlets'
                        $null = [System.IO.Directory]::CreateDirectory($cmdlets)
                        Set-Content -LiteralPath (Join-Path $cmdlets 'Shmuelie.Windows.Cmdlets.csproj') -Value '<Project Sdk="Microsoft.NET.Sdk" />'
                        $appInstaller = Join-Path $source 'Cmdlets.AppInstaller'
                        $null = [System.IO.Directory]::CreateDirectory($appInstaller)
                        Set-Content -LiteralPath (Join-Path $appInstaller 'Shmuelie.Windows.AppInstaller.csproj') -Value '<Project Sdk="Microsoft.NET.Sdk" />'
                    }
                }
            }
            Add-Content -LiteralPath (Join-Path $source "$Module.psm1") -Value @'
Set-Content -LiteralPath (Join-Path $PSScriptRoot 'imported.txt') -Value $PSScriptRoot
$ExecutionContext.SessionState.Module.OnRemove = {
    Set-Content -LiteralPath (Join-Path $PSScriptRoot 'removed.txt') -Value $PSScriptRoot
}
'@
            Set-Content -LiteralPath (Join-Path $source 'helper-[ab].ps1') -Value '# Literal script fixture.'
            Set-Content -LiteralPath (Join-Path $source 'fixture-[ab].format.ps1xml') -Value '<Configuration><ViewDefinitions /></Configuration>'
            $null = [System.IO.Directory]::CreateDirectory((Join-Path $source 'Classes' 'nested-[ab]'))
            Set-Content -LiteralPath (Join-Path $source 'Classes' 'nested-[ab]' 'class-[ab].ps1') -Value '# Literal class fixture.'
            [pscustomobject]@{
                Repository = $repository
                Build = Join-Path $build 'Build-Module.ps1'
                Source = $source
                Manifest = Join-Path $source "$Module.psd1"
                Version = (Import-PowerShellDataFile -LiteralPath (Join-Path $source "$Module.psd1")).ModuleVersion
                Loader = Join-Path $source "$Module.psm1"
            }
        }

        function New-BuildSentinel {
            param([string]$Directory)
            $null = [System.IO.Directory]::CreateDirectory($Directory)
            $file = Join-Path $Directory 'keep.txt'
            Set-Content -LiteralPath $file -Value $Directory
            Get-FileHash -LiteralPath $file
        }
    }

    BeforeEach {
        $script:caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:caseRoots.Add($script:caseRoot)
        $script:validationTemp = Join-Path $script:caseRoot 'temp'
        $null = [System.IO.Directory]::CreateDirectory($script:validationTemp)
        $script:hadDotnetFunction = Test-Path -LiteralPath Function:\dotnet
        $script:dotnetFunction = if ($script:hadDotnetFunction) {
            (Get-Item -LiteralPath Function:\dotnet).ScriptBlock
        } else {
            $null
        }
        $script:hadGlobalDotnetFunction = Test-Path -LiteralPath Function:\global:dotnet
        $script:globalDotnetFunction = if ($script:hadGlobalDotnetFunction) {
            (Get-Item -LiteralPath Function:\global:dotnet).ScriptBlock
        } else {
            $null
        }
        $script:savedEnvironment = @{}
        foreach ($name in 'TEMP', 'TMP', 'TMPDIR', 'PSMOD_VALIDATE_MANIFEST') {
            $script:savedEnvironment[$name] = [System.Environment]::GetEnvironmentVariable($name)
            $value = if ($name -eq 'PSMOD_VALIDATE_MANIFEST') { 'caller-owned-value' } else { $script:validationTemp }
            [System.Environment]::SetEnvironmentVariable($name, $value)
        }
    }

    AfterEach {
        try {
            [System.Environment]::GetEnvironmentVariable('PSMOD_VALIDATE_MANIFEST') | Should -Be 'caller-owned-value'
            @(Get-ChildItem -LiteralPath $script:validationTemp -Force) | Should -BeNullOrEmpty
        } finally {
            if ($script:hadDotnetFunction) {
                Set-Item -LiteralPath Function:\dotnet -Value $script:dotnetFunction
            } else {
                Remove-Item -LiteralPath Function:\dotnet -ErrorAction SilentlyContinue
            }
            if ($script:hadGlobalDotnetFunction) {
                Set-Item -LiteralPath Function:\global:dotnet -Value $script:globalDotnetFunction
            } else {
                Remove-Item -LiteralPath Function:\global:dotnet -ErrorAction SilentlyContinue
            }
            foreach ($name in $script:savedEnvironment.Keys) {
                [System.Environment]::SetEnvironmentVariable($name, $script:savedEnvironment[$name])
            }
        }
    }

    AfterAll {
        foreach ($root in $script:caseRoots) {
            if (Test-Path -LiteralPath $root) {
                Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop
            }
            Test-Path -LiteralPath $root | Should -BeFalse
        }
    }

    It 'builds and rebuilds literal <RepositoryName> / <OutputName> without touching neighbors' -ForEach @(
        @{ RepositoryName = 'repo'; OutputName = 'output' }
        @{ RepositoryName = 'repo'; OutputName = 'output-[ab]' }
        @{ RepositoryName = 'repo-[ab]'; OutputName = 'output' }
        @{ RepositoryName = 'repo-[ab]'; OutputName = 'output-[ab]' }
        @{ RepositoryName = 'repo-`literal'; OutputName = 'output-`literal' }
    ) {
        $fixture = New-LiteralBuildFixture -RepositoryName $RepositoryName
        $output = Join-Path $script:caseRoot $OutputName
        $stage = Join-Path $output 'Shmuelie.Dsc' $fixture.Version
        $sentinels = @(
            New-BuildSentinel (Join-Path $script:caseRoot 'output-a' 'Shmuelie.Dsc' $fixture.Version)
            New-BuildSentinel (Join-Path $script:caseRoot 'output-b' 'Shmuelie.Dsc' $fixture.Version)
            New-BuildSentinel (Join-Path $script:caseRoot 'repo-a' 'modules' 'Shmuelie.Dsc')
            New-BuildSentinel (Join-Path $script:caseRoot 'repo-b' 'modules' 'Shmuelie.Dsc')
            New-BuildSentinel (Join-Path $output 'Shmuelie.Dsc' '9.9.9')
            New-BuildSentinel (Join-Path $output 'Other.Module' '0.1.0')
        )
        $sourceHashes = @(Get-ChildItem -LiteralPath $fixture.Source -File -Recurse | ForEach-Object { Get-FileHash -LiteralPath $_.FullName })

        foreach ($iteration in 1, 2) {
            # Exercise normalization as well as literal resolution of the output root.
            $result = @(& $fixture.Build -Module Shmuelie.Dsc -OutputPath (Join-Path $output '..' $OutputName))
            $result.Count | Should -Be 1
            $result[0] | Should -BeOfType ([System.IO.DirectoryInfo])
            $result[0].FullName | Should -BeExactly $stage
            foreach ($file in 'imported.txt', 'removed.txt') {
                (Get-Content -LiteralPath (Join-Path $stage $file) -Raw).Trim() | Should -BeExactly $stage
            }
            Test-Path -LiteralPath (Join-Path $stage 'bin' 'DscResourcePredictor.dll') | Should -BeTrue
            foreach ($relative in 'helper-[ab].ps1', 'fixture-[ab].format.ps1xml', (Join-Path 'Classes' 'nested-[ab]' 'class-[ab].ps1')) {
                (Get-FileHash -LiteralPath (Join-Path $stage $relative)).Hash |
                    Should -Be (Get-FileHash -LiteralPath (Join-Path $fixture.Source $relative)).Hash
            }
            Test-Path -LiteralPath (Join-Path $stage 'Classes' 'Classes') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $stage 'stale.txt') | Should -BeFalse
            foreach ($sentinel in $sentinels + $sourceHashes) {
                (Get-FileHash -LiteralPath $sentinel.Path).Hash | Should -Be $sentinel.Hash
            }
            Test-Path -LiteralPath (Join-Path $fixture.Source 'imported.txt') | Should -BeFalse
            if ($iteration -eq 1) { Set-Content -LiteralPath (Join-Path $stage 'stale.txt') -Value 'replace on rebuild' }
        }
    }

    It 'preserves the existing stage when source framework validation rejects <Field>' -ForEach @(
        @{ Field = 'FileList'; Value = 'missing-file.txt' }
        @{ Field = 'RequiredModules'; Value = 'Issue257MissingDependency' }
    ) {
        $fixture = New-LiteralBuildFixture
        $output = Join-Path $script:caseRoot 'output-[ab]'
        $sentinel = New-BuildSentinel (Join-Path $output 'Shmuelie.Dsc' '0.1.0')
        Set-Content -LiteralPath $fixture.Manifest -Value "@{ RootModule = 'Shmuelie.Dsc.psm1'; ModuleVersion = '0.1.0'; $Field = @('$Value') }"

        { & $fixture.Build -Module Shmuelie.Dsc -OutputPath $output } | Should -Throw "*$Value*"
        (Get-FileHash -LiteralPath $sentinel.Path).Hash | Should -Be $sentinel.Hash
    }

    It 'retains final framework checks for files that are not staged' {
        $fixture = New-LiteralBuildFixture
        Set-Content -LiteralPath (Join-Path $fixture.Source 'not-staged.txt') -Value 'source-only fixture'
        Set-Content -LiteralPath $fixture.Manifest -Value "@{ RootModule = 'Shmuelie.Dsc.psm1'; ModuleVersion = '0.1.0'; FileList = @('not-staged.txt') }"
        $output = Join-Path $script:caseRoot 'output-[ab]'

        { & $fixture.Build -Module Shmuelie.Dsc -OutputPath $output } |
            Should -Throw '*Staged module validation failed*not-staged.txt*'
        Test-Path -LiteralPath (Join-Path $output 'Shmuelie.Dsc' '0.1.0' 'imported.txt') | Should -BeFalse
    }

    It 'propagates actual staged module <Operation> errors and cleans validation views' -ForEach @(
        @{ Operation = 'import'; Code = "throw 'fixture import failure'" }
        @{ Operation = 'removal'; Code = '$ExecutionContext.SessionState.Module.OnRemove = { throw ''fixture removal failure'' }' }
    ) {
        $fixture = New-LiteralBuildFixture
        Add-Content -LiteralPath $fixture.Loader -Value $Code
        $output = Join-Path $script:caseRoot 'output-[ab]'

        { & $fixture.Build -Module Shmuelie.Dsc -OutputPath $output } |
            Should -Throw "*Staged module validation failed*fixture $Operation failure*"
    }

    It 'rejects a non-filesystem output without staging' {
        $fixture = New-LiteralBuildFixture
        { & $fixture.Build -Module Shmuelie.Dsc -OutputPath 'Env:\Issue257Output' } |
            Should -Throw '*OutputPath must refer to the filesystem*'
    }

    It 'rejects an existing stage file instead of deleting it' {
        $fixture = New-LiteralBuildFixture
        $output = Join-Path $script:caseRoot 'output-[ab]'
        $null = [System.IO.Directory]::CreateDirectory((Join-Path $output 'Shmuelie.Dsc'))
        $stage = Join-Path $output 'Shmuelie.Dsc' $fixture.Version
        Set-Content -LiteralPath $stage -Value 'not a build directory'
        $hash = (Get-FileHash -LiteralPath $stage).Hash
        { & $fixture.Build -Module Shmuelie.Dsc -OutputPath $output } | Should -Throw '*ordinary filesystem directory*'
        (Get-FileHash -LiteralPath $stage).Hash | Should -Be $hash
    }

    It 'resolves a relative bracketed output from the caller location' {
        $fixture = New-LiteralBuildFixture
        Push-Location -LiteralPath $script:caseRoot
        try {
            $artifact = & $fixture.Build -Module Shmuelie.Dsc -OutputPath (Join-Path '.' 'output-[ab]')
            $artifact.FullName | Should -BeExactly (Join-Path $script:caseRoot 'output-[ab]' 'Shmuelie.Dsc' $fixture.Version)
        } finally {
            Pop-Location
        }
    }

    It 'retains available required modules in framework validation and actual staged import' {
        $fixture = New-LiteralBuildFixture
        $dependencyRoot = Join-Path $script:caseRoot 'dependencies'
        $dependency = Join-Path $dependencyRoot 'Issue257FixtureDependency'
        $null = [System.IO.Directory]::CreateDirectory($dependency)
        Set-Content -LiteralPath (Join-Path $dependency 'Issue257FixtureDependency.psd1') -Value "@{ RootModule = 'Issue257FixtureDependency.psm1'; ModuleVersion = '1.2.3' }"
        Set-Content -LiteralPath (Join-Path $dependency 'Issue257FixtureDependency.psm1') -Value '# Inert dependency fixture.'
        Set-Content -LiteralPath $fixture.Manifest -Value "@{ RootModule = 'Shmuelie.Dsc.psm1'; ModuleVersion = '0.1.0'; RequiredModules = @(@{ ModuleName = 'Issue257FixtureDependency'; RequiredVersion = '1.2.3' }) }"
        Add-Content -LiteralPath $fixture.Loader -Value @'
if ((Get-Module -Name Issue257FixtureDependency).Version -ne [version]'1.2.3') {
    throw 'The actual artifact did not load its required dependency.'
}
'@
        $previous = $env:PSModulePath
        try {
            $env:PSModulePath = $dependencyRoot + [System.IO.Path]::PathSeparator + $previous
            $artifact = & $fixture.Build -Module Shmuelie.Dsc -OutputPath (Join-Path $script:caseRoot 'output-[ab]')
            Test-Path -LiteralPath (Join-Path $artifact.FullName 'removed.txt') | Should -BeTrue
        } finally {
            $env:PSModulePath = $previous
        }
    }

    It 'does not follow a linked <Location> directory' -ForEach @(
        @{ Location = 'source' }
        @{ Location = 'stage' }
    ) {
        $fixture = New-LiteralBuildFixture
        $output = Join-Path $script:caseRoot 'output-[ab]'
        $target = Join-Path $script:caseRoot 'owned-link-target'
        $sentinel = New-BuildSentinel $target
        $link = if ($Location -eq 'source') {
            Join-Path $fixture.Source 'linked-content'
        } else {
            $null = [System.IO.Directory]::CreateDirectory((Join-Path $output 'Shmuelie.Dsc'))
            Join-Path $output 'Shmuelie.Dsc' $fixture.Version
        }
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -Path $link -ItemType $linkType -Target $target -ErrorAction Stop | Out-Null
        try {
            $message = if ($Location -eq 'source') { '*linked item*' } else { '*ordinary filesystem directory*' }
            { & $fixture.Build -Module Shmuelie.Dsc -OutputPath $output } | Should -Throw $message
            (Get-FileHash -LiteralPath $sentinel.Path).Hash | Should -Be $sentinel.Hash
        } finally {
            Remove-Item -LiteralPath $link -Force -ErrorAction Stop
        }
    }

    It 'requires a wildcard-free temporary directory only for affected paths = <Affected>' -ForEach @(
        @{ Affected = $false }
        @{ Affected = $true }
    ) {
        $repositoryName = if ($Affected) { 'repo-[ab]' } else { 'repo' }
        $fixture = New-LiteralBuildFixture -RepositoryName $repositoryName
        $output = Join-Path $script:caseRoot 'output'
        $sentinel = New-BuildSentinel (Join-Path $output 'Shmuelie.Dsc' $fixture.Version)
        $temp = Join-Path $script:caseRoot 'temp-[ab]'
        $null = [System.IO.Directory]::CreateDirectory($temp)
        foreach ($name in 'TEMP', 'TMP', 'TMPDIR') {
            [System.Environment]::SetEnvironmentVariable($name, $temp)
        }
        if ($Affected) {
            { & $fixture.Build -Module Shmuelie.Dsc -OutputPath $output } | Should -Throw '*temporary directory without wildcard or escape characters*'
            (Get-FileHash -LiteralPath $sentinel.Path).Hash | Should -Be $sentinel.Hash
        } else {
            $artifact = & $fixture.Build -Module Shmuelie.Dsc -OutputPath $output
            Test-Path -LiteralPath (Join-Path $artifact.FullName 'removed.txt') | Should -BeTrue
        }
        @(Get-ChildItem -LiteralPath $temp -Force) | Should -BeNullOrEmpty
    }

    It 'rebuilds an isolated binary fixture without locking the literal stage or deleting predictor neighbors' {
        $fixture = New-LiteralBuildFixture -Module Shmuelie.Git
        $binaryOutput = Join-Path $script:caseRoot 'output-[ab]'
        $predictorRoot = Join-Path $fixture.Source 'Predictor'
        $null = [System.IO.Directory]::CreateDirectory($predictorRoot)
        Set-Content -LiteralPath (Join-Path $predictorRoot 'WorktreePredictor.csproj') -Value @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
  </PropertyGroup>
</Project>
'@
        $binaryProject = Join-Path $fixture.Source 'Predictor' 'WorktreePredictor.csproj'
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($binaryProject))
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'modules' 'Shmuelie.Git' 'Predictor' 'WorktreePredictor.csproj') -Destination $binaryProject
        $binarySeed = Join-Path $script:caseRoot 'Fixture.dll'
        Add-Type -OutputAssembly $binarySeed -TypeDefinition @'
using System.Management.Automation;
[Cmdlet(VerbsCommon.Get, "Issue257Fixture")]
public sealed class Issue257FixtureCommand : PSCmdlet { }
'@
        Add-Content -LiteralPath $fixture.Loader -Value @'
$binaryFixturePath = (Get-Item -LiteralPath (Join-Path $PSScriptRoot 'bin' 'WorktreePredictor.dll') -ErrorAction Stop).FullName
$script:binaryFixture = Import-Module -Name $binaryFixturePath -Force -PassThru -ErrorAction Stop
Set-Content -LiteralPath (Join-Path $PSScriptRoot 'binary-path.txt') -Value $script:binaryFixture.Path
$ExecutionContext.SessionState.Module.OnRemove = {
    Remove-Module -ModuleInfo $script:binaryFixture -Force -ErrorAction Stop
}
'@
        $binaryCalls = [System.Collections.Generic.List[string]]::new()
        $existingDotnetFunction = if (Test-Path -LiteralPath Function:\global:dotnet) {
            (Get-Item -LiteralPath Function:\global:dotnet).ScriptBlock
        } else {
            $null
        }
        $dotnetMock = {
            if ($args[0] -ne 'build' -or
                [System.IO.Path]::GetFileName($args[1]) -ne 'WorktreePredictor.csproj' -or
                $args[2] -ne '--configuration' -or $args[3] -ne 'Release' -or
                $args[4] -ne '--output' -or
                [string]::IsNullOrWhiteSpace($args[5]) -or
                $args[6] -ne '--nologo' -or $args.Count -ne 7) {
                throw "Unexpected fixture build arguments: $args"
            }
            $null = [System.IO.Directory]::CreateDirectory($args[5])
            Copy-Item -LiteralPath $binarySeed -Destination (Join-Path $args[5] 'WorktreePredictor.dll')
            $binaryCalls.Add($args[5])
            $global:LASTEXITCODE = 0
        }.GetNewClosure()
        Set-Item -LiteralPath Function:\global:dotnet -Value $dotnetMock
        $sentinels = @(
            New-BuildSentinel (Join-Path $script:caseRoot 'output-a' '.predictor-build')
            New-BuildSentinel (Join-Path $script:caseRoot 'output-b' '.predictor-build')
            New-BuildSentinel (Join-Path $script:caseRoot 'output-a' 'Shmuelie.Git' '0.1.0')
            New-BuildSentinel (Join-Path $script:caseRoot 'output-b' 'Shmuelie.Git' '0.1.0')
        )
        $null = New-BuildSentinel (Join-Path $binaryOutput '.predictor-build')
        try {
            foreach ($iteration in 1, 2) {
                $artifact = & $fixture.Build -Module Shmuelie.Git -OutputPath $binaryOutput
                (Get-Content -LiteralPath (Join-Path $artifact.FullName 'binary-path.txt') -Raw).Trim() |
                    Should -BeExactly (Join-Path $artifact.FullName 'bin' 'WorktreePredictor.dll')
                Test-Path -LiteralPath (Join-Path $binaryOutput '.predictor-build') | Should -BeFalse
                foreach ($sentinel in $sentinels) {
                    (Get-FileHash -LiteralPath $sentinel.Path).Hash | Should -Be $sentinel.Hash
                }
            }
            $binaryCalls.Count | Should -Be 2
        } finally {
            if ($null -ne $existingDotnetFunction) {
                Set-Item -LiteralPath Function:\global:dotnet -Value $existingDotnetFunction
            } else {
                Remove-Item -LiteralPath Function:\global:dotnet -ErrorAction SilentlyContinue
            }
        }
    }

    It 'builds predictor projects for non-Git modules and stages the configured assembly name' {
        $fixture = New-LiteralBuildFixture -Module Shmuelie.Node
        $predictor = Join-Path $fixture.Source 'Predictor'
        $null = [System.IO.Directory]::CreateDirectory($predictor)
        $projectPath = Join-Path $predictor 'NodePredictor.csproj'
        Set-Content -LiteralPath $projectPath -Value @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
    <AssemblyName>Custom.NodePrediction</AssemblyName>
  </PropertyGroup>
</Project>
'@
        $output = Join-Path $script:caseRoot 'output-[ab]'
        $calls = [System.Collections.Generic.List[string]]::new()
        function dotnet {
            if ($args[0] -ne 'build' -or
                [System.IO.Path]::GetFileName($args[1]) -ne 'NodePredictor.csproj' -or
                $args[2] -ne '--configuration' -or $args[3] -ne 'Release' -or
                $args[4] -ne '--output' -or [string]::IsNullOrWhiteSpace($args[5]) -or
                $args[6] -ne '--nologo' -or $args.Count -ne 7) {
                throw "Unexpected predictor build arguments: $args"
            }
            $null = [System.IO.Directory]::CreateDirectory($args[5])
            Set-Content -LiteralPath (Join-Path $args[5] 'Custom.NodePrediction.dll') -Value 'fixture predictor'
            $calls.Add($args[1])
            $global:LASTEXITCODE = 0
        }
        $function:dotnet = ${function:dotnet}.GetNewClosure()
        $artifact = & $fixture.Build -Module Shmuelie.Node -OutputPath $output

        (Get-Content -LiteralPath (Join-Path $artifact.FullName 'bin' 'Custom.NodePrediction.dll') -Raw).Trim() |
            Should -BeExactly 'fixture predictor'
        Test-Path -LiteralPath (Join-Path $output '.predictor-build') | Should -BeFalse
        $calls.Count | Should -Be 1
    }

    It 'stages only supported Windows outputs with stale experimental assets = <Stale>' -ForEach @(
        @{ Stale = $false }
        @{ Stale = $true }
    ) {
        $fixture = New-LiteralBuildFixture -Module Shmuelie.Windows
        $windowsOutput = Join-Path $script:caseRoot 'output-[ab]'
        $windowsProjects = @{
            (Join-Path $fixture.Source 'Predictor' 'WindowsTerminalPredictor.csproj') = @{
                Operation = 'build'; Directory = '.predictor-build'; Binlog = $false
                Files = @('WindowsTerminalPredictor.dll')
            }
            (Join-Path $fixture.Source 'Cmdlets' 'Shmuelie.Windows.Cmdlets.csproj') = @{
                Operation = 'build'; Directory = '.windows-cmdlets-build'; Binlog = $true
                Files = @('Shmuelie.Windows.Cmdlets.dll')
            }
            (Join-Path $fixture.Source 'Cmdlets.AppInstaller' 'Shmuelie.Windows.AppInstaller.csproj') = @{
                Operation = 'publish'; Directory = '.windows-appinstaller-build'; Binlog = $true
                Files = @(
                    'Shmuelie.Windows.AppInstaller.dll', 'Microsoft.Windows.SDK.NET.dll', 'WinRT.Runtime.dll',
                    (Join-Path 'en-US' 'Shmuelie.Windows.AppInstaller.dll-Help.xml')
                )
            }
        }
        $windowsCalls = [System.Collections.Generic.List[string]]::new()
        function dotnet {
            $project = $windowsProjects[$args[1]]
            $isTempPredictor = $false
            if (-not $project -and [System.IO.Path]::GetFileName($args[1]) -eq 'WindowsTerminalPredictor.csproj') {
                $project = $windowsProjects[(Join-Path $fixture.Source 'Predictor' 'WindowsTerminalPredictor.csproj')]
                $isTempPredictor = $true
            }
            if (-not $project -or $args[0] -ne $project.Operation -or
                $args[2] -ne '--configuration' -or $args[3] -ne 'Release' -or
                $args[4] -ne '--output' -or
                (-not $isTempPredictor -and $args[5] -ne (Join-Path $windowsOutput $project.Directory)) -or
                ($isTempPredictor -and [string]::IsNullOrWhiteSpace($args[5]))) {
                throw "Unexpected fixture build arguments: $args"
            }
            if ($project.Binlog) {
                if (-not $args[6].StartsWith("-bl:$windowsOutput") -or $args[7] -ne '--nologo' -or $args.Count -ne 8) {
                    throw "Unexpected fixture build arguments: $args"
                }
            } elseif ($args[6] -ne '--nologo' -or $args.Count -ne 7) {
                throw "Unexpected fixture build arguments: $args"
            }
            foreach ($file in $project.Files) {
                $destination = Join-Path $args[5] $file
                $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($destination))
                Set-Content -LiteralPath $destination -Value "fixture $file"
            }
            $windowsCalls.Add($args[1])
            $global:LASTEXITCODE = 0
        }
        $function:dotnet = ${function:dotnet}.GetNewClosure()
        $sentinels = @(
            foreach ($neighbor in 'output-a', 'output-b') {
                foreach ($directory in '.predictor-build', '.windows-cmdlets-build', '.windows-appinstaller-build', '.experimental-appinstall-build', (Join-Path 'Shmuelie.Windows' '0.1.0')) {
                    New-BuildSentinel (Join-Path $script:caseRoot $neighbor $directory)
                }
            }
        )
        foreach ($directory in '.predictor-build', '.windows-cmdlets-build', '.windows-appinstaller-build') {
            $null = New-BuildSentinel (Join-Path $windowsOutput $directory)
        }
        $experimentalNeighbor = New-BuildSentinel (Join-Path $windowsOutput '.experimental-appinstall-build')
        foreach ($iteration in 1, 2) {
            if ($Stale) {
                foreach ($staleRoot in (Join-Path $fixture.Source 'bin'), (Join-Path $windowsOutput 'Shmuelie.Windows' '0.1.0' 'bin')) {
                    $null = [System.IO.Directory]::CreateDirectory((Join-Path $staleRoot 'en-US'))
                    Set-Content -LiteralPath (Join-Path $staleRoot 'Shmuelie.Windows.AppInstall.dll') -Value 'stale experimental binary'
                    Set-Content -LiteralPath (Join-Path $staleRoot 'en-US' 'Shmuelie.Windows.AppInstall.dll-Help.xml') -Value 'stale experimental help'
                }
            }
            $artifact = & $fixture.Build -Module Shmuelie.Windows -OutputPath $windowsOutput
            foreach ($file in $windowsProjects.Values.Files) {
                (Get-Content -LiteralPath (Join-Path $artifact.FullName 'bin' $file) -Raw).Trim() | Should -Be "fixture $file"
            }
            Test-Path -LiteralPath (Join-Path $artifact.FullName 'bin' 'Shmuelie.Windows.AppInstall.dll') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $artifact.FullName 'bin' 'en-US' 'Shmuelie.Windows.AppInstall.dll-Help.xml') | Should -BeFalse
            @(Get-ChildItem -LiteralPath (Join-Path $artifact.FullName 'bin' 'en-US') -File).Name |
                Should -Be @('Shmuelie.Windows.AppInstaller.dll-Help.xml')
            foreach ($directory in '.predictor-build', '.windows-cmdlets-build', '.windows-appinstaller-build') {
                Test-Path -LiteralPath (Join-Path $windowsOutput $directory) | Should -BeFalse
            }
        }
        $windowsCalls.Count | Should -Be 6
        foreach ($sentinel in $sentinels + $experimentalNeighbor) {
            (Get-FileHash -LiteralPath $sentinel.Path).Hash | Should -Be $sentinel.Hash
        }
    }
    It 'leaves previously unset PSMOD_VALIDATE_MANIFEST absent after building' {
        $fixture = New-LiteralBuildFixture
        $output = Join-Path $script:caseRoot 'output'
        Remove-Item -LiteralPath Env:PSMOD_VALIDATE_MANIFEST -ErrorAction SilentlyContinue
        try {
            $null = & $fixture.Build -Module Shmuelie.Dsc -OutputPath $output
            Test-Path -LiteralPath Env:PSMOD_VALIDATE_MANIFEST | Should -BeFalse
        } finally {
            Set-Item -LiteralPath Env:PSMOD_VALIDATE_MANIFEST -Value 'caller-owned-value'
        }
    }

    It 'ignores generated .nuget, bin, and obj directories when scanning module markdown links' {
        $testModulesScript = Join-Path $script:repoRoot 'build' 'Test-Modules.ps1'
        $content = Get-Content -LiteralPath $testModulesScript -Raw
        $content | Should -Match 'generatedDirPattern'
        $pattern = '(?:^|[/\\])(?:\.nuget|bin|obj)(?:[/\\]|$)'
        (Join-Path 'Shmuelie.Windows' 'Cmdlets' '.nuget' 'packages' 'pkg' 'readme.md') | Should -Match $pattern
        (Join-Path 'Shmuelie.Git' 'Predictor' 'obj' 'Release' 'readme.md') | Should -Match $pattern
        (Join-Path 'Shmuelie.Git' 'Predictor' 'bin' 'Release' 'readme.md') | Should -Match $pattern
        (Join-Path 'Shmuelie.Git' 'README.md') | Should -Not -Match $pattern
        (Join-Path 'Shmuelie.Dsc' 'CHANGELOG.md') | Should -Not -Match $pattern
    }
}

Describe 'Build-Module repeat invocations' {
    BeforeAll {
        $script:artifacts = Join-Path $TestDrive 'artifacts'
    }

    AfterAll {
        Remove-Item $script:artifacts -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'builds Shmuelie.Git twice in the same process without DLL lock errors' {
        # Snapshot any pre-existing psmod-validate-* dirs so we can detect leaks.
        $dirsBefore = @(Get-ChildItem $script:tempRoot -Filter 'psmod-validate-*' -Directory -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)

        # First build: compiles and validates WorktreePredictor.dll in a child process.
        { & $script:buildScript -Module Shmuelie.Git -OutputPath $script:artifacts } |
            Should -Not -Throw

        # Second build must delete the previous stage dir (containing the DLL)
        # without an access-denied error.
        { & $script:buildScript -Module Shmuelie.Git -OutputPath $script:artifacts } |
            Should -Not -Throw

        # Child-process validation must not leave psmod-validate-* directories behind.
        $dirsAfter = @(Get-ChildItem $script:tempRoot -Filter 'psmod-validate-*' -Directory -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)
        @($dirsAfter | Where-Object { $_ -notin $dirsBefore }) |
            Should -BeNullOrEmpty -Because 'child-process validation leaves no psmod-validate-* temp directories'
    }

    It 'builds Shmuelie.Windows twice in the same process without DLL lock errors' -Skip:(-not $IsWindows) {
        $dirsBefore = @(Get-ChildItem $script:tempRoot -Filter 'psmod-validate-*' -Directory -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)

        # Same scenario for the Windows binary cmdlet DLLs.
        { & $script:buildScript -Module Shmuelie.Windows -OutputPath $script:artifacts } |
            Should -Not -Throw
        { & $script:buildScript -Module Shmuelie.Windows -OutputPath $script:artifacts } |
            Should -Not -Throw

        $dirsAfter = @(Get-ChildItem $script:tempRoot -Filter 'psmod-validate-*' -Directory -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)
        @($dirsAfter | Where-Object { $_ -notin $dirsBefore }) |
            Should -BeNullOrEmpty -Because 'child-process validation leaves no psmod-validate-* temp directories'
    }
}

Describe 'Module layout and DSC resource assembly' {
    It 'assembles DscResources/*.ps1 into staged Shmuelie.Dsc.psm1 and exposes classes via using module' {
        $stageRoot = Join-Path $TestDrive ('dsc-assembly-' + [guid]::NewGuid().ToString('N'))
        $staged = & $script:buildScript -Module Shmuelie.Dsc -OutputPath $stageRoot
        Join-Path $staged.FullName 'Public' | Should -Exist
        Join-Path $staged.FullName 'Private' | Should -Exist
        Join-Path $staged.FullName 'DscResources' | Should -Not -Exist

        $manifestPath = Join-Path $staged.FullName 'Shmuelie.Dsc.psd1'
        $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath
        $expectedResources = @($manifest.DscResourcesToExport)
        $expectedResources.Count | Should -BeGreaterThan 0

        $psm1Ast = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $staged.FullName 'Shmuelie.Dsc.psm1'), [ref]$null, [ref]$null
        )
        $definedClasses = @($psm1Ast.EndBlock.Statements |
            Where-Object {
                $_ -is [System.Management.Automation.Language.TypeDefinitionAst] -and
                @($_.Attributes | Where-Object { $_.TypeName.Name -eq 'DscResource' }).Count -gt 0
            } |
            ForEach-Object { $_.Name })
        ($definedClasses | Sort-Object) | Should -Be ($expectedResources | Sort-Object)

        $escapedManifest = $manifestPath.Replace("'", "''")
        $checks = ($expectedResources | ForEach-Object { "if (`$null -eq ('$_' -as [type])) { throw 'Missing $_' }" }) -join "`n"
        $probeOutput = & pwsh -NoProfile -NonInteractive -Command "using module '$escapedManifest'`n`$ErrorActionPreference = 'Stop'`n$checks`n'OK'" 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($probeOutput -join [Environment]::NewLine)
        ($probeOutput | Select-Object -Last 1) | Should -Be 'OK'
    }

    It 'enforces one file per exported command/resource and thin .psm1 loaders across all catalog modules' {
        $modulesRoot = Join-Path $script:repoRoot 'modules'
        foreach ($moduleDir in Get-ChildItem -LiteralPath $modulesRoot -Directory) {
            $name = $moduleDir.Name
            $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $moduleDir.FullName "$name.psd1")
            $exportedFunctions = @($manifest.FunctionsToExport | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $exportedDsc = @($manifest.DscResourcesToExport | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

            @(Get-ChildItem -LiteralPath $moduleDir.FullName -Filter '*.ps1' -File) |
                Should -BeNullOrEmpty -Because "$name must not keep root-level .ps1 files"

            $psm1Ast = [System.Management.Automation.Language.Parser]::ParseFile(
                (Join-Path $moduleDir.FullName "$name.psm1"), [ref]$null, [ref]$null
            )
            @($psm1Ast.EndBlock.Statements | Where-Object {
                $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -or
                $_ -is [System.Management.Automation.Language.TypeDefinitionAst]
            }) | Should -BeNullOrEmpty -Because "$name.psm1 must stay a thin loader with no inline functions or classes"

            $publicFiles = @(Get-ChildItem -LiteralPath (Join-Path $moduleDir.FullName 'Public') -Filter '*.ps1' -File -ErrorAction SilentlyContinue)
            @($publicFiles | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Name) } | Sort-Object) |
                Should -Be ($exportedFunctions | Sort-Object) -Because "$name Public/*.ps1 must match FunctionsToExport 1:1"

            foreach ($pubFile in $publicFiles) {
                $ast = [System.Management.Automation.Language.Parser]::ParseFile($pubFile.FullName, [ref]$null, [ref]$null)
                $defs = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })
                $defs.Count | Should -Be 1 -Because "$($pubFile.FullName) must define exactly one function"
                $defs[0].Name | Should -BeExactly ([System.IO.Path]::GetFileNameWithoutExtension($pubFile.Name))
            }

            if ($exportedDsc.Count -gt 0) {
                $dscFiles = @(Get-ChildItem -LiteralPath (Join-Path $moduleDir.FullName 'DscResources') -Filter '*.ps1' -File)
                @($dscFiles | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Name) } | Sort-Object) |
                    Should -Be ($exportedDsc | Sort-Object) -Because "$name DscResources/*.ps1 must match DscResourcesToExport 1:1"
            }
        }
    }
}

Describe 'Cmdlet reference docs and HelpUri wiring' {
    It 'generates DocFX reference pages and TOCs for every exported command across all 10 catalog modules' {
        $outRoot = Join-Path $TestDrive 'cmdlet-docs'
        New-Item -Path $outRoot -ItemType Directory -Force | Out-Null

        & (Join-Path $script:repoRoot 'build' 'Build-CmdletDocs.ps1') -OutputRoot $outRoot

        $modulesRoot = Join-Path $script:repoRoot 'modules'
        foreach ($moduleDir in Get-ChildItem -LiteralPath $modulesRoot -Directory) {
            $modName = $moduleDir.Name
            $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $moduleDir.FullName "$modName.psd1")
            $commands = @($manifest.FunctionsToExport | Where-Object { $_ }) + @($manifest.CmdletsToExport | Where-Object { $_ })
            $modOut = Join-Path $outRoot $modName
            $tocPath = Join-Path $modOut 'toc.yml'
            Test-Path -LiteralPath $tocPath -PathType Leaf | Should -BeTrue
            $tocContent = Get-Content -LiteralPath $tocPath -Raw

            foreach ($cmd in $commands) {
                $mdPath = Join-Path $modOut "$cmd.md"
                Test-Path -LiteralPath $mdPath -PathType Leaf | Should -BeTrue -Because "$modName\$cmd must have a generated reference page"
                $md = Get-Content -LiteralPath $mdPath -Raw
                $md | Should -Match '(?m)^title:\s+"[^"]+"\r?$'
                $md | Should -Match '(?m)^description:\s+"[^"]+"\r?$'
                $md | Should -Match "(?m)^# $([regex]::Escape($cmd))\r?$"
                $tocContent | Should -Match "(?m)^\s*href:\s*$([regex]::Escape("$cmd.md"))\s*\r?$"
            }
        }

        # Verify distinct module-scoped pages for the 4 shared .NET tool commands.
        foreach ($shared in @('Get-DotNetTool', 'Install-DotNetTool', 'Uninstall-DotNetTool', 'Update-DotNetTool')) {
            $dotNetMd = Get-Content -LiteralPath (Join-Path $outRoot 'Shmuelie.DotNet' "$shared.md") -Raw
            $utilMd = Get-Content -LiteralPath (Join-Path $outRoot 'Shmuelie.Utilities' "$shared.md") -Raw
            $dotNetMd | Should -Match '\*\*Module:\*\* \[Shmuelie\.DotNet\]'
            $utilMd | Should -Match '\*\*Module:\*\* \[Shmuelie\.Utilities\]'
        }
    }

    It 'exposes exact published DocFX HelpUri on every imported catalog command without .LINK shadowing' {
        $baseUrl = 'https://shmuelie.github.io/powershell-modules/modules'
        $modulesRoot = Join-Path $script:repoRoot 'modules'
        $moduleDirs = @(Get-ChildItem -LiteralPath $modulesRoot -Directory | Sort-Object Name)
        foreach ($moduleDir in $moduleDirs) {
            $modName = $moduleDir.Name
            if (-not $IsWindows -and $modName -in @('Shmuelie.Windows', 'Shmuelie.WinRT', 'Shmuelie.VisualStudio', 'Shmuelie.MicrosoftStore')) { continue }
            $manifestPath = Join-Path $moduleDir.FullName "$modName.psd1"
            $escaped = $manifestPath.Replace("'", "''")
            $probe = @"
`$ErrorActionPreference = 'Stop'
`$mod = Import-Module '$escaped' -Force -PassThru
`$manifest = Import-PowerShellDataFile -LiteralPath '$escaped'
`$cmds = @(`$manifest.FunctionsToExport | Where-Object { `$_ })
if (`$IsWindows) {
    # Compiled cmdlets load from staged bin/; verify functions from source and cmdlets if loaded.
    `$cmds += @(`$mod.ExportedCmdlets.Keys)
}
foreach (`$c in `$cmds) {
    `$info = Get-Command -Name `$c -Module `$mod.Name -ErrorAction Stop
    `$expected = '$baseUrl/$modName/' + `$c + '.html'
    if (`$info.HelpUri -cne `$expected) {
        throw "HelpUri mismatch on $modName\`$c : expected '`$expected', got '`$(`$info.HelpUri)'"
    }
    `$help = Get-Help -Name "$modName\`$c" -ErrorAction Stop
    if (`$help.PSObject.Properties['relatedLinks'] -and `$help.relatedLinks -and `$help.relatedLinks.navigationLink) {
        `$firstUri = @(`$help.relatedLinks.navigationLink)[0].uri
        if (`$firstUri -and `$firstUri -cne `$expected) {
            throw "First relatedLink URI on $modName\`$c shadows HelpUri: expected '`$expected', got '`$firstUri'"
        }
    }
}
'OK'
"@
            $out = & pwsh -NoProfile -NonInteractive -Command $probe 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
            ($out | Select-Object -Last 1) | Should -Be 'OK'
        }
    }

    It 'ships MAML XML help and exact HelpUri for all 7 compiled Shmuelie.Windows cmdlets' -Skip:(-not $IsWindows) {
        $stage = & (Join-Path $script:repoRoot 'build' 'Build-Module.ps1') -Module Shmuelie.Windows -OutputPath (Join-Path $TestDrive 'win-stage')
        $stagedManifest = (Join-Path $stage.FullName 'Shmuelie.Windows.psd1').Replace("'", "''")
        $baseUrl = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows'
        $probe = @"
`$ErrorActionPreference = 'Stop'
`$mod = Import-Module '$stagedManifest' -Force -PassThru
`$expectedCmdlets = @(
    'Get-InstalledApplications', 'Get-ServiceProcess',
    'Get-SubstDrive', 'New-SubstDrive', 'Remove-SubstDrive',
    'Get-AppInstallerApp', 'Update-AppInstallerApp'
)
foreach (`$c in `$expectedCmdlets) {
    `$info = Get-Command -Name `$c -Module `$mod.Name -ErrorAction Stop
    `$expected = '$baseUrl/' + `$c + '.html'
    if (`$info.HelpUri -cne `$expected) {
        throw "Compiled HelpUri mismatch on `$c : expected '`$expected', got '`$(`$info.HelpUri)'"
    }
    `$help = Get-Help -Name "Shmuelie.Windows\`$c" -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace(`$help.Synopsis) -or `$help.Synopsis -match '^\s*' + [regex]::Escape(`$c) + '\s*\[') {
        throw "Missing MAML XML help synopsis on compiled cmdlet `$c"
    }
    `$firstUri = @(`$help.relatedLinks.navigationLink)[0].uri
    if (`$firstUri -cne `$expected) {
        throw "First MAML navigationLink URI on `$c must be '`$expected', got '`$firstUri'"
    }
}
'OK'
"@
        $out = & pwsh -NoProfile -NonInteractive -Command $probe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
        ($out | Select-Object -Last 1) | Should -Be 'OK'
    }
}

Describe 'Non-cmdlet capability docs (DSC resources, predictors, completers)' {
    It 'generates DSC resource reference pages and TOCs for every exported DSC resource while excluding Private helpers' {
        $outRoot = Join-Path $TestDrive 'non-cmdlet-docs'
        New-Item -Path $outRoot -ItemType Directory -Force | Out-Null

        & (Join-Path $script:repoRoot 'build' 'Build-CmdletDocs.ps1') -OutputRoot $outRoot

        $dscManifest = Import-PowerShellDataFile -LiteralPath (Join-Path $script:repoRoot 'modules' 'Shmuelie.Dsc' 'Shmuelie.Dsc.psd1')
        $exportedDsc = @($dscManifest.DscResourcesToExport | Where-Object { $_ })
        $exportedDsc.Count | Should -BeGreaterThan 0

        $dscTocPath = Join-Path $outRoot 'Shmuelie.Dsc' 'DscResources' 'toc.yml'
        Test-Path -LiteralPath $dscTocPath -PathType Leaf | Should -BeTrue
        $dscToc = Get-Content -LiteralPath $dscTocPath -Raw

        foreach ($res in $exportedDsc) {
            $resMdPath = Join-Path $outRoot 'Shmuelie.Dsc' 'DscResources' "$res.md"
            Test-Path -LiteralPath $resMdPath -PathType Leaf | Should -BeTrue -Because "Shmuelie.Dsc/$res must have a generated DSC resource page"
            $md = Get-Content -LiteralPath $resMdPath -Raw
            $md | Should -Match "(?m)^# Shmuelie\.Dsc/$([regex]::Escape($res))\r?$"
            $md | Should -Match '(?m)^## Properties\r?$'
            $md | Should -Match '(?m)^## Operations \(`Get` / `Test` / `Set`\)\r?$'
            $md | Should -Match '(?m)^## Examples\r?$'
            $dscToc | Should -Match "(?m)^\s*href:\s*$([regex]::Escape("$res.md"))\s*\r?$"
        }

        # Verify parameter completers are cross-linked on cmdlet reference pages
        $setRepoMd = Get-Content -LiteralPath (Join-Path $outRoot 'Shmuelie.Git' 'Set-Repository.md') -Raw
        $setRepoMd | Should -Match 'Tab completion.*Shmuelie\.Git-completers\.md'
        $startVsCodeMd = Get-Content -LiteralPath (Join-Path $outRoot 'Shmuelie.Utilities' 'Start-VsCode.md') -Raw
        $startVsCodeMd | Should -Match 'Tab completion.*Shmuelie\.Utilities-completers\.md'
        $syncForkMd = Get-Content -LiteralPath (Join-Path $outRoot 'Shmuelie.GitHub' 'Sync-GitHubFork.md') -Raw
        $syncForkMd | Should -Match 'Tab completion.*Shmuelie\.GitHub-completers\.md'

        # Verify Private/ helpers are excluded from generated docs
        foreach ($moduleDir in Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'modules') -Directory) {
            $privDir = Join-Path $moduleDir.FullName 'Private'
            if (-not (Test-Path -LiteralPath $privDir -PathType Container)) { continue }
            foreach ($pf in Get-ChildItem -LiteralPath $privDir -Filter '*.ps1' -File -Recurse) {
                $ast = [System.Management.Automation.Language.Parser]::ParseFile($pf.FullName, [ref]$null, [ref]$null)
                foreach ($fn in @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })) {
                    Test-Path -LiteralPath (Join-Path $outRoot $moduleDir.Name "$($fn.Name).md") | Should -BeFalse -Because "Private helper $($fn.Name) must stay excluded from docs"
                }
            }
        }
    }

    It 'documents every bundled predictor GUID and every module registering argument completers in docs/modules/toc.yml' {
        $docsModules = Join-Path $script:repoRoot 'docs' 'modules'
        $tocRaw = Get-Content -LiteralPath (Join-Path $docsModules 'toc.yml') -Raw
        $modulesRoot = Join-Path $script:repoRoot 'modules'

        foreach ($moduleDir in Get-ChildItem -LiteralPath $modulesRoot -Directory) {
            $mod = $moduleDir.Name
            $predDir = Join-Path $moduleDir.FullName 'Predictor'
            if ((Test-Path -LiteralPath $predDir -PathType Container) -and @(Get-ChildItem -LiteralPath $predDir -Filter '*.csproj' -File).Count -gt 0) {
                $predDoc = Join-Path $docsModules "$mod-predictors.md"
                Test-Path -LiteralPath $predDoc -PathType Leaf | Should -BeTrue
                $tocRaw | Should -Match "(?m)^\s*href:\s*$([regex]::Escape("$mod-predictors.md"))\s*\r?$"
                $predContent = Get-Content -LiteralPath $predDoc -Raw
                foreach ($cs in Get-ChildItem -LiteralPath $predDir -Filter '*.cs' -File -Recurse | Where-Object { $_.FullName -notmatch '\\(bin|obj)\\' }) {
                    $csText = Get-Content -LiteralPath $cs.FullName -Raw
                    if ($csText -match 'ICommandPredictor') {
                        $g = [regex]::Match($csText, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}').Value
                        $predContent | Should -Match ([regex]::Escape($g)) -Because "$mod-predictors.md must document GUID $g from $($cs.Name)"
                    }
                }
            }
        }

        foreach ($expectedCompMod in @('Shmuelie.Copilot', 'Shmuelie.Git', 'Shmuelie.PackageManagement', 'Shmuelie.Utilities', 'Shmuelie.VisualStudio', 'Shmuelie.Windows')) {
            Test-Path -LiteralPath (Join-Path $docsModules "$expectedCompMod-completers.md") -PathType Leaf | Should -BeTrue
            $tocRaw | Should -Match "(?m)^\s*href:\s*$([regex]::Escape("$expectedCompMod-completers.md"))\s*\r?$"
        }
    }
}