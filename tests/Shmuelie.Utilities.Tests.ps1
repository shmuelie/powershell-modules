#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    Import-Module (Join-Path $repoRoot 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1') -Force

    $script:OriginalPath = $env:PATH

    function Add-FakeCode {
        param([Parameter(Mandatory)][string]$Path)

        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        Set-Content -Path (Join-Path $Path 'code.cmd') -Value @(
            '@echo off'
            'if defined VSCODE_TEST_LOG echo %*>>"%VSCODE_TEST_LOG%"'
            'exit /b 0'
        )
        $env:PATH = "$Path$([IO.Path]::PathSeparator)$script:OriginalPath"
    }
}

AfterAll {
    $env:PATH = $script:OriginalPath
    Remove-Module Shmuelie.Utilities -Force -ErrorAction SilentlyContinue
}

Describe 'Test-IsElevated' {
    It 'returns a boolean' {
        Test-IsElevated | Should -BeOfType [bool]
    }
}

Describe 'Test-SshSession' {
    BeforeEach {
        $script:savedSshEnv = @{}
        foreach ($name in @('SSH_CONNECTION', 'SSH_CLIENT', 'SSH_TTY', 'SSH_AUTH_SOCK')) {
            $script:savedSshEnv[$name] = [System.Environment]::GetEnvironmentVariable($name)
            [System.Environment]::SetEnvironmentVariable($name, $null)
        }
    }

    AfterEach {
        foreach ($entry in $script:savedSshEnv.GetEnumerator()) {
            [System.Environment]::SetEnvironmentVariable($entry.Key, $entry.Value)
        }
    }

    It 'returns <Expected> when <Case>' -ForEach @(
        @{ Case = 'no SSH variables are set'; Vars = @{}; Expected = $false }
        @{ Case = 'all inbound SSH variables are whitespace'; Vars = @{ SSH_CONNECTION = '   '; SSH_CLIENT = "`t"; SSH_TTY = '' }; Expected = $false }
        @{ Case = 'only SSH_AUTH_SOCK is set'; Vars = @{ SSH_AUTH_SOCK = '/tmp/ssh-agent.sock' }; Expected = $false }
        @{ Case = 'SSH_CONNECTION is set'; Vars = @{ SSH_CONNECTION = '192.0.2.10 54321 192.0.2.20 22' }; Expected = $true }
        @{ Case = 'SSH_CLIENT is set'; Vars = @{ SSH_CLIENT = '192.0.2.10 54321 22' }; Expected = $true }
        @{ Case = 'SSH_TTY is set'; Vars = @{ SSH_TTY = '/dev/pts/0' }; Expected = $true }
        @{ Case = 'SSH_AUTH_SOCK and an inbound variable are both set'; Vars = @{ SSH_AUTH_SOCK = '/tmp/ssh-agent.sock'; SSH_TTY = '/dev/pts/1' }; Expected = $true }
    ) {
        foreach ($entry in $Vars.GetEnumerator()) {
            [System.Environment]::SetEnvironmentVariable($entry.Key, $entry.Value)
        }
        $result = Test-SshSession
        $result | Should -BeOfType [bool]
        $result | Should -Be $Expected
    }
}

Describe 'Get-SessionTitle' {
    It 'includes the PowerShell moniker' {
        Get-SessionTitle | Should -Match 'PowerShell'
    }

    It 'includes the running version' {
        Get-SessionTitle | Should -Match ([regex]::Escape("$($PSVersionTable.PSVersion)"))
    }
}

Describe 'New-GlobalConstant' {
    It 'creates a global constant without AllScope by default' {
        $name = 'ShmuelieTest_' + [guid]::NewGuid().ToString('N')
        New-GlobalConstant $name 42
        $var = Get-Variable -Name $name -Scope Global
        $var.Value | Should -Be 42
        ($var.Options -band [System.Management.Automation.ScopedItemOptions]::Constant) | Should -Be ([System.Management.Automation.ScopedItemOptions]::Constant)
        ($var.Options -band [System.Management.Automation.ScopedItemOptions]::AllScope) | Should -Be ([System.Management.Automation.ScopedItemOptions]::None)
    }

    It 'remains readable from child scopes' {
        $name = 'ShmuelieTest_' + [guid]::NewGuid().ToString('N')
        New-GlobalConstant $name 'shared-value'
        $reader = [scriptblock]::Create("`$$name")
        (& $reader) | Should -Be 'shared-value'
    }

    It 'prevents reassignment in the global scope' {
        $name = 'ShmuelieTest_' + [guid]::NewGuid().ToString('N')
        New-GlobalConstant $name 'locked'
        { Set-Variable -Name $name -Value 'other' -Scope Global -ErrorAction Stop } | Should -Throw
        $assignGlobal = [scriptblock]::Create("`$global:$name = 'other'")
        $assignGlobal | Should -Throw
    }

    It 'allows local shadowing inside a function without modifying the global constant' {
        $name = 'ShmuelieTest_' + [guid]::NewGuid().ToString('N')
        $lowerName = $name.ToLowerInvariant()
        $manifestPath = (Join-Path $PSScriptRoot '..' 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1').Replace("'", "''")
        $ps = [powershell]::Create()
        try {
            $null = $ps.AddScript(@"
Import-Module '$manifestPath' -Force
New-GlobalConstant '$name' 'global-value'
function Test-Shadow {
    `$$lowerName = 'local-value'
    return `$$lowerName
}
[pscustomobject]@{
    Local  = Test-Shadow
    Global = (Get-Variable -Name '$name' -Scope Global -ValueOnly)
}
"@)
            $result = $ps.Invoke()
            $ps.HadErrors | Should -BeFalse
            $result[0].Local | Should -Be 'local-value'
            $result[0].Global | Should -Be 'global-value'
        } finally {
            $ps.Dispose()
        }
    }

    It 'applies AllScope when -AllScope is specified' {
        $name = 'ShmuelieTest_' + [guid]::NewGuid().ToString('N')
        New-GlobalConstant $name 'propagated' -AllScope
        $var = Get-Variable -Name $name -Scope Global
        ($var.Options -band [System.Management.Automation.ScopedItemOptions]::Constant) | Should -Be ([System.Management.Automation.ScopedItemOptions]::Constant)
        ($var.Options -band [System.Management.Automation.ScopedItemOptions]::AllScope) | Should -Be ([System.Management.Automation.ScopedItemOptions]::AllScope)

        $manifestPath = (Join-Path $PSScriptRoot '..' 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1').Replace("'", "''")
        $ps = [powershell]::Create()
        try {
            $null = $ps.AddScript(@"
`$ErrorActionPreference = 'Stop'
Import-Module '$manifestPath' -Force
New-GlobalConstant '$name' 'propagated' -AllScope
function Test-Shadow {
    `$$name = 'local-value'
}
Test-Shadow
"@)
            { $ps.Invoke() } | Should -Throw -ExpectedMessage '*read-only or constant*'
        } finally {
            $ps.Dispose()
        }
    }
}

Describe 'New-PathVariable' {
    It 'creates a global constant without AllScope when the path exists' {
        $name = 'ShmuelieTest_' + [guid]::NewGuid().ToString('N')
        $lowerName = $name.ToLowerInvariant()
        New-PathVariable $name $TestDrive
        $var = Get-Variable -Name $name -Scope Global
        $var.Value | Should -Be "$TestDrive"
        ($var.Options -band [System.Management.Automation.ScopedItemOptions]::AllScope) | Should -Be ([System.Management.Automation.ScopedItemOptions]::None)
        $shadowFn = [scriptblock]::Create("`$$lowerName = 'local-path'; `$$lowerName")
        (& $shadowFn) | Should -Be 'local-path'
        (Get-Variable -Name $name -Scope Global -ValueOnly) | Should -Be "$TestDrive"
    }

    It 'forwards -AllScope when specified' {
        $name = 'ShmuelieTest_' + [guid]::NewGuid().ToString('N')
        New-PathVariable $name $TestDrive -AllScope
        $var = Get-Variable -Name $name -Scope Global
        ($var.Options -band [System.Management.Automation.ScopedItemOptions]::AllScope) | Should -Be ([System.Management.Automation.ScopedItemOptions]::AllScope)
    }

    It 'does not create the variable when the path is missing' {
        $name = 'ShmuelieTest_' + [guid]::NewGuid().ToString('N')
        New-PathVariable $name (Join-Path $TestDrive 'does-not-exist')
        { Get-Variable -Name $name -Scope Global -ErrorAction Stop } | Should -Throw
    }
}

Describe 'Import-ModuleSafe' {
    It 'does nothing when the path is missing' {
        { Import-ModuleSafe -Path (Join-Path $TestDrive 'missing.psd1') } | Should -Not -Throw
    }
}

Describe 'Format-Duration' {
    $durationCases = @(
        # sub-minute: fractional TotalSeconds with no trailing label punctuation
        @{ Seconds = 45;     Expected = '45 seconds' }
        @{ Seconds = 0.5;    Expected = '0.5 seconds' }
        @{ Seconds = 5.3;    Expected = '5.3 seconds' }
        # fractional rounding to three decimals
        @{ Seconds = 1.2344; Expected = '1.234 seconds' }
        @{ Seconds = 2.5678; Expected = '2.568 seconds' }
        # just under the one-minute boundary
        @{ Seconds = 59.999; Expected = '59.999 seconds' }
        # exact one-minute boundary switches to M:SS.mmm
        @{ Seconds = 60;     Expected = '1:00.000' }
        @{ Seconds = 90.25;  Expected = '1:30.250' }
        @{ Seconds = 3599;   Expected = '59:59.000' }
        # exact one-hour boundary switches to H:MM:SS.mmm
        @{ Seconds = 3600;   Expected = '1:00:00.000' }
        @{ Seconds = 3661.5; Expected = '1:01:01.500' }
    )

    It 'formats <Seconds>s as <Expected>' -ForEach $durationCases {
        Format-Duration ([TimeSpan]::FromSeconds($Seconds)) | Should -BeExactly $Expected
    }

    It 'folds days into the hours field' {
        Format-Duration ([TimeSpan]::FromHours(25)) | Should -BeExactly '25:00:00.000'
    }

    It 'accepts pipeline input' {
        [TimeSpan]::FromSeconds(5.3) | Format-Duration | Should -BeExactly '5.3 seconds'
    }
}

Describe 'Invoke-InLocation' {
    It 'runs the script block in the requested location' {
        $target = Join-Path $TestDrive 'work'
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        $seen = Invoke-InLocation -Location $target -ScriptBlock { (Get-Location).Path }
        $seen | Should -Be (Resolve-Path $target).Path
    }

    It 'restores the original location afterward' {
        $target = Join-Path $TestDrive 'work'
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        $before = (Get-Location).Path
        Invoke-InLocation -Location $target -ScriptBlock { $null } | Out-Null
        (Get-Location).Path | Should -Be $before
    }
}

Describe 'VS Code CLI shim argument validation' {
    BeforeEach {
        $script:VsCodeTestLog = Join-Path $TestDrive 'code.log'
        Remove-Item $script:VsCodeTestLog -Force -ErrorAction SilentlyContinue
        $env:VSCODE_TEST_LOG = $script:VsCodeTestLog
        Add-FakeCode -Path (Join-Path $TestDrive 'bin')
    }

    AfterEach {
        Remove-Item Env:\VSCODE_TEST_LOG -ErrorAction SilentlyContinue
    }

    It 'rejects an unsafe extension id before invoking code' {
        { Install-VsCodeExtension -Id 'publisher.extension&echo-bad' -Confirm:$false } |
            Should -Throw '*Unsafe InstallExtension value*'
        Test-Path $script:VsCodeTestLog | Should -BeFalse
    }

    It 'allows a normal extension id through to code' {
        Install-VsCodeExtension -Id 'ms-python.python' -Confirm:$false

        Get-Content $script:VsCodeTestLog -Raw | Should -Match '--install-extension ms-python.python'
    }

    It 'rejects an invalid goto target before invoking code' {
        { Start-VsCode -Goto 'src\file.ps1:not-a-line' -Confirm:$false } |
            Should -Throw '*Unsafe Goto value*'
        Test-Path $script:VsCodeTestLog | Should -BeFalse
    }

    It 'passes path arguments after an option separator' {
        $workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $workspace -Force | Out-Null

        Start-VsCode -Path $workspace -Confirm:$false

        Get-Content $script:VsCodeTestLog -Raw | Should -Match ([regex]::Escape("-- $workspace"))
    }
}

Describe 'VsCode predictor literal arguments' -Tag 'PredictorLiteralArguments' {
    BeforeAll {
        $script:predictionRoot = (New-Item -ItemType Directory -Path (
            Join-Path $TestDrive "vscode-predictor-literals-$([guid]::NewGuid().ToString('N'))"
        ) -ErrorAction Stop).FullName
        $script:predictionSource = Join-Path $repoRoot 'modules' 'Shmuelie.Utilities' 'Predictor'
        Copy-Item -LiteralPath @(
            Join-Path $script:predictionSource 'VsCodePredictor.cs'
            Join-Path $script:predictionSource 'VsCodePredictor.csproj'
        ) -Destination $script:predictionRoot -ErrorAction Stop
        $script:predictionBin = Join-Path $script:predictionRoot 'bin'
        $dotnet = (Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $previousBuildLogPath = $env:MSBUILDDEBUGPATH
        try {
            $env:MSBUILDDEBUGPATH = Join-Path $script:predictionRoot 'build-logs'
            $buildOutput = & $dotnet build (Join-Path $script:predictionRoot 'VsCodePredictor.csproj') `
                -c Release -o $script:predictionBin --nologo -v q --disable-build-servers -p:UseSharedCompilation=false 2>&1
            $buildExitCode = $LASTEXITCODE
        } finally {
            $env:MSBUILDDEBUGPATH = $previousBuildLogPath
        }
        if ($buildExitCode -ne 0) {
            throw "VsCodePredictor source build failed (exit $buildExitCode): $($buildOutput -join [Environment]::NewLine)"
        }
        $script:predictionPwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }

    AfterAll {
        if ($script:predictionRoot -and (Test-Path -LiteralPath $script:predictionRoot)) {
            if ((Split-Path $script:predictionRoot -Parent) -cne $TestDrive) {
                throw 'Refusing cleanup outside the owned prediction TestDrive.'
            }
            Remove-Item -LiteralPath $script:predictionRoot -Recurse -Force -ErrorAction Stop
        }
    }

    It 'parses profile and extension predictions as safe literal arguments without executing them' {
        $output = & $script:predictionPwsh -NoProfile -NonInteractive -File (
            Join-Path $PSScriptRoot 'fixtures' 'Test-VsCodePrediction.ps1'
        ) -AssemblyPath (Join-Path $script:predictionBin 'VsCodePredictor.dll') 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated VS Code prediction test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 13
    }
}

Describe 'VsCode predictor lifecycle ownership' -Tag 'PredictorEventOwnership' {
    BeforeAll {
        $script:lifecycleRoot = (New-Item -ItemType Directory -Path (
            Join-Path $TestDrive "vscode-predictor-lifecycle-$([guid]::NewGuid().ToString('N'))"
        ) -ErrorAction Stop).FullName
        $script:lifecycleChild = Join-Path $script:lifecycleRoot 'lifecycle.ps1'
        $script:lifecycleSource = Join-Path $repoRoot 'modules' 'Shmuelie.Utilities'
        $script:lifecyclePwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        Set-Content -LiteralPath $script:lifecycleChild -Encoding utf8 -Value @'
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$Mode
)
$ErrorActionPreference = 'Stop'
$originalLocation = Get-Location
$timer = [Timers.Timer]::new()
$module = $null
$externalBinary = $null

function Assert-LifecycleState([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

try {
    Assert-LifecycleState (-not (Test-Path -LiteralPath $Root)) 'Scenario directory must be new.'
    $staged = Join-Path $Root 'Shmuelie.Utilities'
    Copy-Item -LiteralPath $Source -Destination $staged -Recurse -Force -ErrorAction Stop
    $manifest = Join-Path $staged 'Shmuelie.Utilities.psd1'
    $predictorSource = @"
using System;
using System.Collections.Generic;
using System.Management.Automation;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Threading;
namespace VsCodePredictor {
    public sealed class VsCodeCommandPredictor : ICommandPredictor {
        public static readonly Guid PredictorId = new Guid("c6f47c82-5d7e-4d03-9d8f-92854f9f09f1");
        public static int Imports;
        public static int Removals;
        public static int Invalidations;
        public static void InvalidateCache() { Invalidations++; }
        public Guid Id => PredictorId;
        public string Name => "VsCode";
        public string Description => "Lifecycle test predictor";
        public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken token) => default;
        public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
        public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
        public void OnSuggestionAccepted(PredictionClient client, uint session, string text) { }
        public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
        public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }
    }
    public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup {
        public void OnImport() {
            SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, new VsCodeCommandPredictor());
            VsCodeCommandPredictor.Imports++;
        }
        public void OnRemove(PSModuleInfo module) {
            SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, VsCodeCommandPredictor.PredictorId);
            VsCodeCommandPredictor.Removals++;
        }
    }
}
"@
    if ($Mode -in @('Bundled', 'Preloaded')) {
        $bin = (New-Item -ItemType Directory -Path (Join-Path $staged 'bin') -Force -ErrorAction Stop).FullName
        $binaryPath = Join-Path $bin 'VsCodePredictor.dll'
        Add-Type -TypeDefinition $predictorSource -OutputAssembly $binaryPath -ErrorAction Stop
        if ($Mode -eq 'Preloaded') {
            $externalBinary = Import-Module $binaryPath -PassThru -ErrorAction Stop
        }
    }

    $idleSubscriber = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -Action { }
    $idleJob = $idleSubscriber.Action
    $idleCountBefore = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -Force).Count
    $idleJobCountBefore = @(Get-Job | Where-Object { $_.Id -eq $idleJob.Id }).Count

    $module = Import-Module $manifest -Force -PassThru -ErrorAction Stop
    $idleCountAfterImport = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -Force).Count
    $idleJobCountAfterImport = @(Get-Job | Where-Object { $_.Id -eq $idleJob.Id }).Count
    Assert-LifecycleState ($idleCountAfterImport -eq $idleCountBefore) 'Module added a PowerShell.OnIdle subscriber.'
    Assert-LifecycleState ($idleJobCountAfterImport -eq $idleJobCountBefore) 'Module added a PowerShell.OnIdle action job.'

    if ($Mode -in @('Bundled', 'Preloaded')) {
        Assert-LifecycleState ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'VsCode') 'Predictor must be registered while module is loaded.'
    } else {
        Assert-LifecycleState ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -notcontains 'VsCode') 'Predictor unexpectedly registered without a bundled binary.'
    }

    Remove-Module $module -Force -ErrorAction Stop
    $module = $null
    $idleCountAfterRemove = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -Force).Count
    $idleJobCountAfterRemove = @(Get-Job | Where-Object { $_.Id -eq $idleJob.Id }).Count
    Assert-LifecycleState ($idleCountAfterRemove -eq $idleCountBefore) 'Module removed or altered a caller-owned PowerShell.OnIdle subscriber.'
    Assert-LifecycleState ($idleJobCountAfterRemove -eq $idleJobCountBefore) 'Module removed or altered a caller-owned PowerShell.OnIdle action job.'

    if ($Mode -eq 'Bundled') {
        Assert-LifecycleState (-not (Get-Module VsCodePredictor)) 'Loader-owned predictor module leaked after removal.'
        Assert-LifecycleState ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -notcontains 'VsCode') 'Loader-owned predictor registration leaked.'
    } elseif ($Mode -eq 'Preloaded') {
        Assert-LifecycleState ([bool](Get-Module VsCodePredictor)) 'Caller-owned predictor module was removed.'
        Assert-LifecycleState ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'VsCode') 'Caller-owned predictor registration was removed.'
        Assert-LifecycleState ([VsCodePredictor.VsCodeCommandPredictor]::Removals -eq 0) 'Caller-owned predictor cleanup ran unexpectedly.'
    }

    [pscustomobject]@{
        Mode = $Mode
        IdleSubscribers = $idleCountBefore
        IdleJobs = $idleJobCountBefore
    } | ConvertTo-Json -Compress
} finally {
    if ($module) { Remove-Module $module -Force -ErrorAction SilentlyContinue }
    if ($externalBinary) { Remove-Module $externalBinary -Force -ErrorAction SilentlyContinue }
    Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -Force | ForEach-Object {
        Unregister-Event -SubscriptionId $_.SubscriptionId -ErrorAction SilentlyContinue
    }
    Get-Job | Remove-Job -Force -ErrorAction SilentlyContinue
    $timer.Dispose()
    Set-Location -LiteralPath $originalLocation.ProviderPath -ErrorAction Stop
}
'@
    }

    AfterAll {
        if ($script:lifecycleRoot -and (Test-Path -LiteralPath $script:lifecycleRoot)) {
            if ((Split-Path $script:lifecycleRoot -Parent) -cne $TestDrive) {
                throw 'Refusing cleanup outside the owned lifecycle TestDrive.'
            }
            Remove-Item -LiteralPath $script:lifecycleRoot -Recurse -Force -ErrorAction Stop
        }
    }

    It 'preserves caller-owned predictor and never subscribes to PowerShell.OnIdle for <Mode>' -ForEach @(
        @{ Mode = 'NoPredictor' }
        @{ Mode = 'Bundled' }
        @{ Mode = 'Preloaded' }
    ) {
        $scenarioRoot = Join-Path $script:lifecycleRoot ([guid]::NewGuid().ToString('N'))
        $output = & $script:lifecyclePwsh -NoProfile -NonInteractive -File $script:lifecycleChild `
            -Source $script:lifecycleSource -Root $scenarioRoot -Mode $Mode 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated lifecycle test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Mode | Should -BeExactly $Mode
        $result.IdleSubscribers | Should -BeGreaterOrEqual 0
        $result.IdleJobs | Should -BeGreaterOrEqual 0
    }
}

Describe 'VS Code predictor cache invalidation' {
    BeforeAll {
        if (-not ('VsCodePredictor.VsCodeCommandPredictor' -as [type])) {
            Add-Type -TypeDefinition @'
namespace VsCodePredictor {
    public static class VsCodeCommandPredictor {
        public static int Invalidations;
        public static void InvalidateCache() { Invalidations++; }
    }
}
'@
        }
    }

    BeforeEach {
        [VsCodePredictor.VsCodeCommandPredictor]::Invalidations = 0
        $script:VsCodeTestLog = Join-Path $TestDrive "code-$([guid]::NewGuid().ToString('N')).log"
        $script:VsCodeBin = Join-Path $TestDrive "code-bin-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $script:VsCodeBin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:VsCodeBin 'code.cmd') -Encoding ascii -Value @'
@echo off
if defined VSCODE_TEST_LOG echo %*>>"%VSCODE_TEST_LOG%"
if defined VSCODE_TEST_EXIT (
    exit /b %VSCODE_TEST_EXIT%
)
exit /b 0
'@
        $env:PATH = "$script:VsCodeBin$([IO.Path]::PathSeparator)$script:OriginalPath"
        $env:VSCODE_TEST_LOG = $script:VsCodeTestLog
    }

    AfterEach {
        Remove-Item Env:\VSCODE_TEST_LOG -ErrorAction SilentlyContinue
        Remove-Item Env:\VSCODE_TEST_EXIT -ErrorAction SilentlyContinue
    }

    It 'invalidates predictor cache after successful install and uninstall mutations' {
        Install-VsCodeExtension -Id 'ms-python.python' -Confirm:$false
        [VsCodePredictor.VsCodeCommandPredictor]::Invalidations | Should -Be 1

        Uninstall-VsCodeExtension -Id 'ms-python.python' -Confirm:$false
        [VsCodePredictor.VsCodeCommandPredictor]::Invalidations | Should -Be 2
    }

    It 'invalidates predictor cache after successful bulk and targeted update mutations' {
        Update-VsCodeExtension -Confirm:$false
        [VsCodePredictor.VsCodeCommandPredictor]::Invalidations | Should -Be 1

        Update-VsCodeExtension -Id 'ms-dotnettools.csharp' -Profile 'Backend' -Confirm:$false
        [VsCodePredictor.VsCodeCommandPredictor]::Invalidations | Should -Be 2
    }

    It 'does not invalidate cache when update is previewed or fails' {
        Update-VsCodeExtension -WhatIf
        [VsCodePredictor.VsCodeCommandPredictor]::Invalidations | Should -Be 0

        $env:VSCODE_TEST_EXIT = '1'
        Update-VsCodeExtension -Confirm:$false
        [VsCodePredictor.VsCodeCommandPredictor]::Invalidations | Should -Be 0
    }
}

Describe 'Get-PipPackages' {
    BeforeEach {
        function global:pip { }
    }

    AfterEach {
        Remove-Item Function:\pip -ErrorAction SilentlyContinue
    }

    It 'parses package names and versions from JSON output' {
        Mock -ModuleName Shmuelie.Utilities pip {
            '[{"name":"requests","version":"2.31.0"},{"name":"pytest","version":"8.0.0"}]'
        }

        $packages = @(Get-PipPackages)

        $packages | Should -HaveCount 2
        $packages[0].name | Should -BeExactly 'requests'
        $packages[0].version | Should -BeExactly '2.31.0'
        $packages[1].name | Should -BeExactly 'pytest'
        $packages[1].version | Should -BeExactly '8.0.0'
        Should -Invoke -ModuleName Shmuelie.Utilities pip -Times 1
    }

    It 'parses JSON when stdout includes warning lines' {
        Mock -ModuleName Shmuelie.Utilities pip {
            @(
                'WARNING: Ignoring invalid distribution -ip'
                '[{"name":"setuptools","version":"70.0.0"}]'
                '[notice] A new release of pip is available'
            )
        }

        $packages = @(Get-PipPackages -PackageState Outdated)

        $packages | Should -HaveCount 1
        $packages[0].name | Should -BeExactly 'setuptools'
        $packages[0].version | Should -BeExactly '70.0.0'
    }
}

Describe 'Get-UvPackages' {
    BeforeEach {
        function global:uv { }
    }

    AfterEach {
        Remove-Item Function:\uv -ErrorAction SilentlyContinue
    }

    It 'parses package names and versions from JSON output' {
        Mock -ModuleName Shmuelie.Utilities uv {
            '[{"name":"ruff","version":"0.6.1"},{"name":"mypy","version":"1.11.0"}]'
        }

        $packages = @(Get-UvPackages)

        $packages | Should -HaveCount 2
        $packages[0].name | Should -BeExactly 'ruff'
        $packages[0].version | Should -BeExactly '0.6.1'
        $packages[1].name | Should -BeExactly 'mypy'
        $packages[1].version | Should -BeExactly '1.11.0'
        Should -Invoke -ModuleName Shmuelie.Utilities uv -Times 1
    }

    It 'parses JSON when stdout includes warning lines' {
        Mock -ModuleName Shmuelie.Utilities uv {
            @(
                'Using Python 3.12.0 environment at .venv'
                '[{"name":"black","version":"24.8.0","latest_version":"24.10.0"}]'
                'warning: cache entry ignored'
            )
        }

        $packages = @(Get-UvPackages -Outdated)

        $packages | Should -HaveCount 1
        $packages[0].name | Should -BeExactly 'black'
        $packages[0].version | Should -BeExactly '24.8.0'
    }
}

Describe 'Utilities .NET tool forwarding parity' {
    BeforeAll {
        $script:canonicalModule = Import-Module (Join-Path $repoRoot 'modules' 'Shmuelie.DotNet' 'Shmuelie.DotNet.psd1') -PassThru
        $script:originalDotNetExitCode = $global:LASTEXITCODE
        & $script:canonicalModule { function script:dotnet { } }
    }

    AfterAll {
        Remove-Module Shmuelie.DotNet -Force -ErrorAction SilentlyContinue
        $global:LASTEXITCODE = $script:originalDotNetExitCode
    }

    BeforeEach {
        $script:dotNetCalls = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName Shmuelie.DotNet dotnet {
            $script:dotNetCalls.Add($args -join '|')
            $global:LASTEXITCODE = 0
            if ($args[1] -eq 'list') {
                'Package Id        Version      Commands'
                '---------------------------------------'
                'first-tool        1.0.0        first'
                'second-tool       1.0.0        second'
            } elseif ($args[1] -eq 'update') {
                "Tool '$($args[2])' was successfully updated from version '1.0.0' to version '2.0.0'."
            }
        }
    }

    It 'matches canonical <Command> <Case> output, types, and invocation arguments' -ForEach @(
        @{ Command = 'Get-DotNetTool'; Case = 'defaults'; Parameters = @{} }
        @{ Command = 'Get-DotNetTool'; Case = 'filtered global'; Parameters = @{ Name = 'first-*' } }
        @{ Command = 'Get-DotNetTool'; Case = 'filtered local'; Parameters = @{ Name = '*-tool'; Local = $true } }
        @{ Command = 'Install-DotNetTool'; Case = 'global'; Parameters = @{ Name = 'new-tool'; Confirm = $false } }
        @{ Command = 'Install-DotNetTool'; Case = 'already installed'; Parameters = @{ Name = 'first-tool'; Confirm = $false } }
        @{ Command = 'Update-DotNetTool'; Case = 'ByName global'; Parameters = @{ Name = 'first-tool'; Confirm = $false } }
        @{ Command = 'Update-DotNetTool'; Case = 'ByName local'; Parameters = @{ Name = 'first-tool'; Local = $true; Confirm = $false } }
        @{ Command = 'Update-DotNetTool'; Case = 'ByObject'; Parameters = @{ InputObject = [pscustomobject]@{ PackageId = 'first-tool'; Global = $false; Version = '1.0.0' }; Confirm = $false } }
        @{ Command = 'Uninstall-DotNetTool'; Case = 'ByName'; Parameters = @{ Name = 'first-tool'; Confirm = $false } }
        @{ Command = 'Uninstall-DotNetTool'; Case = 'ByObject global-only'; Parameters = @{ InputObject = [pscustomobject]@{ PackageId = 'first-tool'; Global = $false }; Confirm = $false } }
    ) {
        $expected = @(& "Shmuelie.DotNet\$Command" @Parameters)
        $expectedCalls = $script:dotNetCalls.ToArray()
        $script:dotNetCalls.Clear()
        $actual = @(& "Shmuelie.Utilities\$Command" @Parameters -WarningAction Stop)

        ($actual | ConvertTo-Json -Depth 5) | Should -BeExactly ($expected | ConvertTo-Json -Depth 5)
        @($actual | ForEach-Object { $_.PSTypeNames[0] }) | Should -Be @($expected | ForEach-Object { $_.PSTypeNames[0] })
        $script:dotNetCalls.ToArray() | Should -Be $expectedCalls
        $expectedCalls.Count | Should -BeGreaterThan 0
    }

    It 'preserves multiple pipeline objects for <Command>' -ForEach @(
        @{ Command = 'Update-DotNetTool' }
        @{ Command = 'Uninstall-DotNetTool' }
    ) {
        $tools = @(
            [pscustomobject]@{ PackageId = 'first-tool'; Global = $true; Version = '1.0.0' }
            [pscustomobject]@{ PackageId = 'second-tool'; Global = $false; Version = '1.0.0' }
        )
        $expected = @($tools | & "Shmuelie.DotNet\$Command" -Confirm:$false)
        $expectedCalls = $script:dotNetCalls.ToArray()
        $script:dotNetCalls.Clear()
        $actual = @($tools | & "Shmuelie.Utilities\$Command" -Confirm:$false)
        ($actual | ConvertTo-Json) | Should -BeExactly ($expected | ConvertTo-Json)
        $script:dotNetCalls.ToArray() | Should -Be $expectedCalls
        $script:dotNetCalls.Count | Should -Be 2
    }

    It 'forwards WhatIf for <Command> <Case> without invoking native tools' -ForEach @(
        @{ Command = 'Install-DotNetTool'; Case = 'global'; Parameters = @{ Name = 'new-tool' } }
        @{ Command = 'Update-DotNetTool'; Case = 'ByName global'; Parameters = @{ Name = 'first-tool' } }
        @{ Command = 'Update-DotNetTool'; Case = 'ByName local'; Parameters = @{ Name = 'first-tool'; Local = $true } }
        @{ Command = 'Update-DotNetTool'; Case = 'ByObject'; Parameters = @{ InputObject = [pscustomobject]@{ PackageId = 'first-tool'; Global = $true } } }
        @{ Command = 'Uninstall-DotNetTool'; Case = 'ByName'; Parameters = @{ Name = 'first-tool' } }
        @{ Command = 'Uninstall-DotNetTool'; Case = 'ByObject'; Parameters = @{ InputObject = [pscustomobject]@{ PackageId = 'first-tool'; Global = $true } } }
    ) {
        @(& "Shmuelie.DotNet\$Command" @Parameters -WhatIf) | Should -HaveCount 0
        @(& "Shmuelie.Utilities\$Command" @Parameters -WhatIf) | Should -HaveCount 0
        $script:dotNetCalls.Count | Should -Be 0
    }

    It 'preserves nonterminating errors and ErrorAction Stop for <Command>' -ForEach @(
        @{ Command = 'Install-DotNetTool' }
        @{ Command = 'Uninstall-DotNetTool' }
    ) {
        Mock -ModuleName Shmuelie.DotNet dotnet { $global:LASTEXITCODE = if ($args[1] -eq 'list') { 0 } else { 1 } }
        $expectedErrors = @()
        $actualErrors = @()
        @(& "Shmuelie.DotNet\$Command" -Name 'new-tool' -Confirm:$false -ErrorAction SilentlyContinue -ErrorVariable expectedErrors) | Should -HaveCount 0
        @(& "Shmuelie.Utilities\$Command" -Name 'new-tool' -Confirm:$false -ea SilentlyContinue -ev actualErrors) | Should -HaveCount 0
        $actualErrors.Count | Should -Be 1
        $actualErrors[0].Exception.Message | Should -BeExactly $expectedErrors[0].Exception.Message
        $actualErrors[0].FullyQualifiedErrorId | Should -BeExactly $expectedErrors[0].FullyQualifiedErrorId
        $actualErrors[0].CategoryInfo.Category | Should -Be $expectedErrors[0].CategoryInfo.Category
        { & "Shmuelie.Utilities\$Command" -Name 'new-tool' -Confirm:$false -ErrorAction Stop } |
            Should -Throw $expectedErrors[0].Exception.Message
    }

    It 'propagates terminating failures for <Command> without success-shaped results' -ForEach @(
        @{ Command = 'Get-DotNetTool' }
        @{ Command = 'Install-DotNetTool' }
        @{ Command = 'Update-DotNetTool' }
        @{ Command = 'Uninstall-DotNetTool' }
    ) {
        Mock -ModuleName Shmuelie.DotNet dotnet { throw 'canonical invocation failed' }
        { & "Shmuelie.DotNet\$Command" -Name 'new-tool' -ErrorAction Stop } | Should -Throw '*canonical invocation failed*'
        { & "Shmuelie.Utilities\$Command" -Name 'new-tool' -ErrorAction Stop } | Should -Throw '*canonical invocation failed*'
    }

    It 'streams updates before requesting the next input and stops after the first result' {
        foreach ($moduleName in 'Shmuelie.DotNet', 'Shmuelie.Utilities') {
            $script:dotNetCalls.Clear()
            $seen = [System.Collections.Generic.List[int]]::new()
            $results = @(& {
                foreach ($index in 1..3) {
                    $seen.Add($index)
                    if ($index -gt 1) { throw 'Read beyond the first input.' }
                    [pscustomobject]@{ PackageId = "tool-$index"; Global = $true; Version = '1.0.0' }
                }
            } | & "$moduleName\Update-DotNetTool" -Confirm:$false | Select-Object -First 1)
            $results | Should -HaveCount 1
            $seen.ToArray() | Should -Be @(1)
            $script:dotNetCalls.Count | Should -Be 1
        }
    }

    It 'preserves early stopping and downstream PipelineVariable with OutBuffer <Buffer>' -ForEach @(
        @{ Buffer = 0 }
        @{ Buffer = 1 }
        @{ Buffer = 2 }
    ) {
        $expected = $null
        $expectedCalls = $null
        foreach ($moduleName in 'Shmuelie.DotNet', 'Shmuelie.Utilities') {
            $script:dotNetCalls.Clear()
            $results = @(1..3 | ForEach-Object {
                [pscustomobject]@{ PackageId = "tool-$_"; Global = $true; Version = '1.0.0' }
            } | & "$moduleName\Update-DotNetTool" -Confirm:$false -OutBuffer $Buffer -PipelineVariable currentTool |
                Select-Object -First 1 |
                ForEach-Object { "$($_.PackageId)|$($currentTool.PackageId)" })
            if ($moduleName -eq 'Shmuelie.DotNet') {
                $expected = $results
                $expectedCalls = $script:dotNetCalls.ToArray()
            } else {
                $results | Should -Be $expected
                $script:dotNetCalls.ToArray() | Should -Be $expectedCalls
            }
            if ($Buffer -eq 0) {
                $results | Should -Be @('tool-1|tool-1')
                $script:dotNetCalls.Count | Should -Be 1
            }
        }
    }

    It 'processes uninstall inputs incrementally instead of buffering until end' {
        foreach ($moduleName in 'Shmuelie.DotNet', 'Shmuelie.Utilities') {
            $script:dotNetCalls.Clear()
            & {
                foreach ($index in 1..3) {
                    $script:dotNetCalls.Count | Should -Be ($index - 1)
                    [pscustomobject]@{ PackageId = "tool-$index"; Global = $true }
                }
            } | & "$moduleName\Uninstall-DotNetTool" -Confirm:$false
            $script:dotNetCalls.Count | Should -Be 3
        }
    }

    It 'stops pipeline <Command> immediately on ErrorAction Stop' -ForEach @(
        @{ Command = 'Update-DotNetTool' }
        @{ Command = 'Uninstall-DotNetTool' }
    ) {
        Mock -ModuleName Shmuelie.DotNet dotnet {
            $script:dotNetCalls.Add($args -join '|')
            throw 'first record failed'
        }
        foreach ($moduleName in 'Shmuelie.DotNet', 'Shmuelie.Utilities') {
            $script:dotNetCalls.Clear()
            $seen = [System.Collections.Generic.List[int]]::new()
            {
                & {
                    foreach ($index in 1..3) {
                        $seen.Add($index)
                        [pscustomobject]@{ PackageId = "tool-$index"; Global = $true }
                    }
                } | & "$moduleName\$Command" -Confirm:$false -ErrorAction Stop
            } | Should -Throw '*first record failed*'
            $seen.ToArray() | Should -Be @(1)
            $script:dotNetCalls.Count | Should -Be 1
        }
    }

    It 'cleans up discovery location when downstream stops early' {
        Push-Location $TestDrive
        try {
            $result = Shmuelie.Utilities\Get-DotNetTool | Select-Object -First 1
            $result.PackageId | Should -BeExactly 'first-tool'
            (Get-Location).Path | Should -Be $TestDrive
        } finally {
            Pop-Location
        }
    }

    It 'preserves a caller-defined alias and verbose/common output parameters' {
        Set-Alias -Name Update-LegacyTool -Value 'Shmuelie.Utilities\Update-DotNetTool'
        $expected = @(Shmuelie.DotNet\Update-DotNetTool -Name 'first-tool' -Confirm:$false -Verbose 4>&1)
        $actual = @(Update-LegacyTool -Name 'first-tool' -Confirm:$false -vb 4>&1)
        ($actual | ForEach-Object { "$_" }) | Should -Be ($expected | ForEach-Object { "$_" })
        $captured = @()
        $result = Shmuelie.Utilities\Update-DotNetTool -Name 'first-tool' -Confirm:$false -ov captured
        $captured | Should -HaveCount 1
        $captured[0] | Should -Be $result
        (Get-Alias Update-LegacyTool).Definition | Should -BeExactly 'Shmuelie.Utilities\Update-DotNetTool'
    }

    It 'preserves Get output variables without duplicate objects' {
        $expectedOutput = @()
        $actualOutput = @()
        $expected = @(Shmuelie.DotNet\Get-DotNetTool -OutVariable expectedOutput)
        $actual = @(Shmuelie.Utilities\Get-DotNetTool -ov actualOutput)
        ($actual | ConvertTo-Json) | Should -BeExactly ($expected | ConvertTo-Json)
        ($actualOutput | ConvertTo-Json) | Should -BeExactly ($expectedOutput | ConvertTo-Json)
        $actualOutput.Count | Should -Be 2
    }

    It 'keeps <CaptureParameter> pipeline caller-owned for <Command> (append: <Append>)' -ForEach @(
        foreach ($command in 'Get-DotNetTool', 'Install-DotNetTool', 'Update-DotNetTool', 'Uninstall-DotNetTool') {
            foreach ($captureParameter in 'OutVariable', 'ErrorVariable', 'WarningVariable', 'InformationVariable') {
                foreach ($append in $false, $true) {
                    @{ Command = $command; CaptureParameter = $captureParameter; Append = $append }
                }
            }
        }
    ) {
        # Emit at the forwarded command boundary, not through native-output redirection.
        $captureModule = New-Module -ScriptBlock {
            function Invoke-CaptureFixture {
                [CmdletBinding(SupportsShouldProcess)]
                param([string]$Name)
                $PSCmdlet.WriteWarning('canonical warning')
                $PSCmdlet.WriteInformation('canonical information', [string[]]@())
                $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new('canonical error'),
                    'CaptureFixtureError', [System.Management.Automation.ErrorCategory]::InvalidOperation, $Name))
                [pscustomobject]@{ PackageId = $Name; Version = '1.0.0' }
            }
            Export-ModuleMember -Function Invoke-CaptureFixture
        }
        $script:captureCommand = $captureModule.ExportedCommands['Invoke-CaptureFixture']
        Mock -ModuleName Shmuelie.Utilities Resolve-DotNetToolCommand { $script:captureCommand }
        $parameters = @{
            Name = 'new-tool'
            ErrorAction = 'SilentlyContinue'
            WarningAction = 'SilentlyContinue'
            InformationAction = 'SilentlyContinue'
        }
        if ($Command -eq 'Get-DotNetTool') { $parameters.Name = '*' }
        else { $parameters.Confirm = $false }
        $parameters[$CaptureParameter] = if ($Append) { '+pipeline' } else { 'pipeline' }

        $pipeline = @('existing capture')
        $expectedOutput = @(& $script:captureCommand @parameters)
        $expectedCapture = @($pipeline | ForEach-Object { "$_" })
        $pipeline = @('existing capture')
        $actualOutput = @(& "Shmuelie.Utilities\$Command" @parameters)
        $actualCapture = @($pipeline | ForEach-Object { "$_" })

        ($actualOutput | ConvertTo-Json) | Should -BeExactly ($expectedOutput | ConvertTo-Json)
        $actualCapture | Should -Be $expectedCapture
        if ($Append) { $actualCapture[0] | Should -BeExactly 'existing capture' }
        else { $actualCapture | Should -Not -Contain 'existing capture' }
        $actualCapture.Count | Should -BeGreaterThan ([int]$Append)
    }

    It 'exposes PipelineVariable values to downstream callers for <Command>' -ForEach @(
        @{ Command = 'Get-DotNetTool' }
        @{ Command = 'Update-DotNetTool' }
    ) {
        $parameters = @{ Name = 'first-tool' }
        if ($Command -eq 'Update-DotNetTool') { $parameters.Confirm = $false }
        $expected = @(& "Shmuelie.DotNet\$Command" @parameters -PipelineVariable currentTool |
            ForEach-Object { $currentTool.PackageId })
        $actual = @(& "Shmuelie.Utilities\$Command" @parameters -pv currentTool |
            ForEach-Object { $currentTool.PackageId })
        $expected | Should -Be @('first-tool')
        $actual | Should -Be $expected
    }

    It 'keeps installation and removal guidance discoverable in <Command> help' -ForEach @(
        @{ Command = 'Get-DotNetTool' }
        @{ Command = 'Install-DotNetTool' }
        @{ Command = 'Update-DotNetTool' }
        @{ Command = 'Uninstall-DotNetTool' }
    ) {
        $help = Get-Help "Shmuelie.Utilities\$Command" -Full
        $help.description.Text -join ' ' | Should -Match 'Install-PSResource Shmuelie.DotNet'
        $help.description.Text -join ' ' | Should -Match 'Utilities 1.0'
        $help.examples.example | Should -Not -BeNullOrEmpty
    }
}

Describe 'Utilities .NET wrapper dependency isolation' {
    BeforeAll {
        $script:wrapperArtifacts = Join-Path $TestDrive 'installed-modules'
        $script:utilitiesArtifact = & (Join-Path $repoRoot 'build' 'Build-Module.ps1') -Module Shmuelie.Utilities -OutputPath $script:wrapperArtifacts
        $script:dotNetArtifact = & (Join-Path $repoRoot 'build' 'Build-Module.ps1') -Module Shmuelie.DotNet -OutputPath $script:wrapperArtifacts

        function Invoke-WrapperChild {
            param([scriptblock]$Script, [string]$Mode = '')
            $result = & pwsh -NoProfile -NonInteractive -Command $Script -args $repoRoot, $script:wrapperArtifacts, $Mode 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "Wrapper isolation failed (exit $LASTEXITCODE):`n$($result -join [Environment]::NewLine)"
            }
            $result
        }
    }

    It 'loads built installed artifacts lazily for <Mode> without clobbering caller commands' -ForEach @(
        @{ Mode = 'UtilitiesFirst' }
        @{ Mode = 'DotNetFirst' }
        @{ Mode = 'Autoload' }
        @{ Mode = 'Shadowed' }
    ) {
        $result = Invoke-WrapperChild -Mode $Mode -Script {
            param($root, $artifacts, $mode)
            $ErrorActionPreference = 'Stop'
            $WarningPreference = 'Stop'
            $env:PSModulePath = "$artifacts$([IO.Path]::PathSeparator)$(Join-Path $PSHOME 'Modules')"
            function global:dotnet { throw 'A real external tool must not run.' }
            if ($mode -eq 'DotNetFirst') { Import-Module Shmuelie.DotNet }
            if ($mode -ne 'Autoload') { Import-Module Shmuelie.Utilities }
            if ($mode -ne 'DotNetFirst' -and (Get-Module Shmuelie.DotNet)) { throw 'Dependency eagerly loaded.' }
            if ($mode -eq 'Shadowed') {
                function global:Get-DotNetTool { throw 'Unqualified command used.' }
                function global:Update-DotNetTool { throw 'Unqualified command used.' }
            }
            if ($mode -eq 'Autoload') {
                Shmuelie.Utilities\Install-DotNetTool example -WhatIf
                if ((Get-Command Install-DotNetTool).ModuleName -ne 'Shmuelie.Utilities') { throw 'Autoload clobbered caller commands.' }
            }
            $before = (Get-Command Get-DotNetTool).ScriptBlock
            $utilities = Get-Module Shmuelie.Utilities
            $canonical = & $utilities { Resolve-DotNetToolCommand Get-DotNetTool }
            if (-not $canonical.Module.Path.StartsWith($artifacts)) { throw 'Did not load installed artifact.' }
            & $canonical.Module {
                function script:dotnet {
                    $global:LASTEXITCODE = 0
                    if ($args[1] -eq 'list') {
                        'header'; '------'; 'first-tool  1.0.0  first'; 'second-tool  1.0.0  second'
                    } else { "Updated version '2.0.0'." }
                }
            }
            $tools = @(Shmuelie.Utilities\Get-DotNetTool)
            $updates = @($tools | Shmuelie.Utilities\Update-DotNetTool -Confirm:$false)
            Shmuelie.Utilities\Install-DotNetTool new-tool -Confirm:$false
            $tools | Shmuelie.Utilities\Uninstall-DotNetTool -Confirm:$false
            if ($tools.Count -ne 2 -or $updates.Count -ne 2) { throw 'Installed forwarding failed.' }
            if ((Get-Command Get-DotNetTool).ScriptBlock -ne $before) { throw 'Wrapper changed caller command precedence.' }
            if ($mode -eq 'UtilitiesFirst') {
                Import-Module Shmuelie.DotNet
                if ((Get-Command Get-DotNetTool).ModuleName -ne 'Shmuelie.DotNet') { throw 'Explicit DotNet import failed.' }
                Shmuelie.Utilities\Get-DotNetTool | Out-Null
                if ((Get-Command Get-DotNetTool).ModuleName -ne 'Shmuelie.DotNet') { throw 'Wrapper clobbered explicit DotNet import.' }
            }
            $PSModuleAutoLoadingPreference = 'None'
            if (Get-Command Resolve-DotNetToolCommand -ErrorAction SilentlyContinue) { throw 'Private resolver was exported.' }
            'Isolated'
        }
        $result | Should -Contain 'Isolated'
    }

    It 'resolves sibling source without requiring PSModulePath setup' {
        Invoke-WrapperChild -Script {
            param($root)
            $ErrorActionPreference = 'Stop'
            $env:PSModulePath = Join-Path $PSHOME 'Modules'
            Import-Module (Join-Path $root 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1') -WarningAction Stop
            if (Get-Module Shmuelie.DotNet) { throw 'Dependency eagerly loaded.' }
            Shmuelie.Utilities\Install-DotNetTool example -WhatIf
            $command = & (Get-Module Shmuelie.Utilities) { Resolve-DotNetToolCommand Get-DotNetTool }
            if ($command.Module.Path -ne (Join-Path $root 'modules' 'Shmuelie.DotNet' 'Shmuelie.DotNet.psm1')) { throw 'Wrong source module.' }
            if ((Get-Command Get-DotNetTool).ModuleName -ne 'Shmuelie.Utilities') { throw 'Clobbered caller commands.' }
            'Source resolved'
        } | Should -Contain 'Source resolved'
    }

    It 'forwards all commands after prefixed canonical import: <Mode>' -ForEach @(
        @{ Mode = 'Source-DotNetFirst' }
        @{ Mode = 'Source-UtilitiesFirst' }
        @{ Mode = 'Installed-DotNetFirst' }
        @{ Mode = 'Installed-UtilitiesFirst' }
    ) {
        Invoke-WrapperChild -Mode $Mode -Script {
            param($root, $artifacts, $mode)
            $ErrorActionPreference = 'Stop'
            $WarningPreference = 'Stop'
            $env:PSModulePath = "$artifacts$([IO.Path]::PathSeparator)$(Join-Path $PSHOME 'Modules')"
            function global:dotnet { throw 'Must not execute a real external tool.' }
            $utilitiesPath = 'Shmuelie.Utilities'
            $dotNetPath = 'Shmuelie.DotNet'
            if ($mode.StartsWith('Source-')) {
                $utilitiesPath = Join-Path $root 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1'
                $dotNetPath = Join-Path $root 'modules' 'Shmuelie.DotNet' 'Shmuelie.DotNet.psd1'
            }
            if ($mode.EndsWith('UtilitiesFirst')) { Import-Module $utilitiesPath }
            $canonical = Import-Module $dotNetPath -Prefix Canon -PassThru
            if ($mode.EndsWith('DotNetFirst')) { Import-Module $utilitiesPath }
            & $canonical {
                $script:calls = [System.Collections.Generic.List[string]]::new()
                function script:dotnet {
                    $script:calls.Add($args -join '|')
                    $global:LASTEXITCODE = 0
                    if ($args[1] -eq 'list') { 'header'; '------'; 'first-tool  1.0.0  first' }
                    else { "Updated version '2.0.0'." }
                }
            }
            $commandNames = @('Get-DotNetTool', 'Install-DotNetTool', 'Update-DotNetTool', 'Uninstall-DotNetTool')
            $before = @{}
            foreach ($name in $commandNames) {
                $before[$name] = (Get-Command $name).ScriptBlock
                $prefixed = $name.Replace('-DotNetTool', '-CanonDotNetTool')
                $before[$prefixed] = (Get-Command $prefixed).ScriptBlock
            }
            foreach ($name in $commandNames) {
                $parameters = @{ Name = 'new-tool' }
                if ($name -eq 'Get-DotNetTool') { $parameters.Name = '*' }
                else { $parameters.Confirm = $false }
                $prefixed = $name.Replace('-DotNetTool', '-CanonDotNetTool')
                & $canonical { $script:calls.Clear() }
                $expected = @(& $prefixed @parameters)
                $expectedCalls = @(& $canonical { $script:calls.ToArray() })
                & $canonical { $script:calls.Clear() }
                $actual = @(& "Shmuelie.Utilities\$name" @parameters)
                $actualCalls = @(& $canonical { $script:calls.ToArray() })
                if (($actual | ConvertTo-Json) -cne ($expected | ConvertTo-Json) -or
                    ($actualCalls -join '|') -cne ($expectedCalls -join '|')) {
                    throw "Prefixed forwarding parity failed for $name."
                }
            }
            foreach ($name in $before.Keys) {
                if ((Get-Command $name).ScriptBlock -ne $before[$name]) { throw "Clobbered caller command $name." }
            }
            'Prefixed import preserved'
        } | Should -Contain 'Prefixed import preserved'
    }

    It 'uses an explicitly loaded canonical module outside PSModulePath' {
        Invoke-WrapperChild -Script {
            param($root, $artifacts)
            $ErrorActionPreference = 'Stop'
            $env:PSModulePath = Join-Path $PSHOME 'Modules'
            $dotNetManifest = Get-ChildItem (Join-Path $artifacts 'Shmuelie.DotNet') -Recurse -Filter 'Shmuelie.DotNet.psd1'
            $utilitiesManifest = Get-ChildItem (Join-Path $artifacts 'Shmuelie.Utilities') -Recurse -Filter 'Shmuelie.Utilities.psd1'
            Import-Module $dotNetManifest.FullName
            Import-Module $utilitiesManifest.FullName
            Shmuelie.Utilities\Install-DotNetTool example -WhatIf
            if ((Get-Command Get-DotNetTool).ModuleName -ne 'Shmuelie.Utilities') { throw 'Clobbered caller commands.' }
            'Loaded module resolved'
        } | Should -Contain 'Loaded module resolved'
    }

    It 'reports a missing dependency actionably without importing or installing anything' {
        Invoke-WrapperChild -Script {
            param($root, $artifacts)
            $ErrorActionPreference = 'Stop'
            $env:PSModulePath = Join-Path $PSHOME 'Modules'
            function global:dotnet { throw 'Must not execute dotnet.' }
            function global:Install-PSResource { throw 'Must not install dependencies.' }
            function global:Install-Module { throw 'Must not install dependencies.' }
            $manifest = Get-ChildItem (Join-Path $artifacts 'Shmuelie.Utilities') -Recurse -Filter 'Shmuelie.Utilities.psd1'
            Import-Module $manifest.FullName -WarningAction Stop
            if ((Format-Duration ([timespan]::FromSeconds(2))) -ne '2 seconds') { throw 'Unrelated Utilities command failed.' }
            foreach ($name in 'Get-DotNetTool', 'Install-DotNetTool', 'Update-DotNetTool', 'Uninstall-DotNetTool') {
                $errorRecord = $null
                try { & "Shmuelie.Utilities\$name" -Name example } catch { $errorRecord = $_ }
                if (-not $errorRecord -or $errorRecord.Exception.Message -notmatch 'Install-PSResource Shmuelie.DotNet') { throw 'Missing actionable dependency error.' }
            }
            if (Get-Module Shmuelie.DotNet) { throw 'Unexpected dependency loaded.' }
            'Missing dependency reported'
        } | Should -Contain 'Missing dependency reported'
    }
}

Describe 'Utilities .NET wrapper confirmation parity' {
    BeforeAll {
        if (-not ('DotNetWrapperConfirmationHost' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Globalization;
using System.Management.Automation;
using System.Management.Automation.Host;
using System.Security;

public sealed class DotNetWrapperConfirmationHost : PSHost
{
    public readonly DotNetWrapperConfirmationUI PromptUI = new DotNetWrapperConfirmationUI();
    public override Guid InstanceId { get; } = Guid.NewGuid();
    public override string Name => "DotNetWrapperConfirmationHost";
    public override Version Version => new Version(1, 0);
    public override PSHostUserInterface UI => PromptUI;
    public override CultureInfo CurrentCulture => CultureInfo.InvariantCulture;
    public override CultureInfo CurrentUICulture => CultureInfo.InvariantCulture;
    public override void SetShouldExit(int exitCode) { }
    public override void EnterNestedPrompt() => throw new NotSupportedException();
    public override void ExitNestedPrompt() => throw new NotSupportedException();
    public override void NotifyBeginApplication() { }
    public override void NotifyEndApplication() { }
}

public sealed class DotNetWrapperConfirmationUI : PSHostUserInterface
{
    public int PromptCount;
    public int Choice;
    public readonly List<string> Messages = new List<string>();
    public override PSHostRawUserInterface RawUI => null;
    public override int PromptForChoice(string caption, string message, Collection<ChoiceDescription> choices, int defaultChoice)
    {
        PromptCount++;
        return Choice;
    }
    public override string ReadLine() => throw new NotSupportedException();
    public override SecureString ReadLineAsSecureString() => throw new NotSupportedException();
    public override Dictionary<string, PSObject> Prompt(string caption, string message, Collection<FieldDescription> descriptions) => throw new NotSupportedException();
    public override PSCredential PromptForCredential(string caption, string message, string userName, string targetName) => throw new NotSupportedException();
    public override PSCredential PromptForCredential(string caption, string message, string userName, string targetName, PSCredentialTypes types, PSCredentialUIOptions options) => throw new NotSupportedException();
    public override void Write(string value) => Messages.Add(value);
    public override void Write(ConsoleColor foreground, ConsoleColor background, string value) => Messages.Add(value);
    public override void WriteLine(string value) => Messages.Add(value);
    public override void WriteErrorLine(string value) => Messages.Add(value);
    public override void WriteDebugLine(string value) => Messages.Add(value);
    public override void WriteVerboseLine(string value) => Messages.Add(value);
    public override void WriteWarningLine(string value) => Messages.Add(value);
    public override void WriteProgress(long sourceId, ProgressRecord record) { }
}
'@
        }
    }

    It 'matches canonical prompts for <Command> with <Mode>' -ForEach @(
        @{ Command = 'Install-DotNetTool'; Mode = 'Confirm'; Choice = 0; Prompts = 1; Mutations = 1 }
        @{ Command = 'Update-DotNetTool'; Mode = 'Confirm'; Choice = 0; Prompts = 3; Mutations = 3 }
        @{ Command = 'Uninstall-DotNetTool'; Mode = 'Confirm'; Choice = 0; Prompts = 3; Mutations = 3 }
        @{ Command = 'Update-DotNetTool'; Mode = 'Confirm'; Choice = 1; Prompts = 1; Mutations = 3 }
        @{ Command = 'Uninstall-DotNetTool'; Mode = 'Confirm'; Choice = 1; Prompts = 1; Mutations = 3 }
        @{ Command = 'Update-DotNetTool'; Mode = 'Confirm'; Choice = 3; Prompts = 1; Mutations = 0 }
        @{ Command = 'Install-DotNetTool'; Mode = 'ConfirmFalse'; Choice = 0; Prompts = 0; Mutations = 1 }
        @{ Command = 'Update-DotNetTool'; Mode = 'ConfirmFalse'; Choice = 0; Prompts = 0; Mutations = 3 }
        @{ Command = 'Uninstall-DotNetTool'; Mode = 'ConfirmFalse'; Choice = 0; Prompts = 0; Mutations = 3 }
        @{ Command = 'Install-DotNetTool'; Mode = 'WhatIf'; Choice = 0; Prompts = 0; Mutations = 0 }
        @{ Command = 'Update-DotNetTool'; Mode = 'WhatIf'; Choice = 0; Prompts = 0; Mutations = 0 }
        @{ Command = 'Uninstall-DotNetTool'; Mode = 'WhatIf'; Choice = 0; Prompts = 0; Mutations = 0 }
        @{ Command = 'Install-DotNetTool'; Mode = 'AmbientWhatIf'; Choice = 0; Prompts = 0; Mutations = 0 }
        @{ Command = 'Update-DotNetTool'; Mode = 'AmbientWhatIf'; Choice = 0; Prompts = 0; Mutations = 0 }
        @{ Command = 'Uninstall-DotNetTool'; Mode = 'AmbientWhatIf'; Choice = 0; Prompts = 0; Mutations = 0 }
    ) {
        $expectedMessages = $null
        foreach ($moduleName in 'Shmuelie.DotNet', 'Shmuelie.Utilities') {
            $hostStub = [DotNetWrapperConfirmationHost]::new()
            $hostStub.PromptUI.Choice = $Choice
            $runspace = [runspacefactory]::CreateRunspace($hostStub)
            $powershell = [powershell]::Create()
            try {
                $runspace.Open()
                $powershell.Runspace = $runspace
                $null = $powershell.AddScript({
                    param($root, $moduleName, $commandName, $mode)
                    $ErrorActionPreference = 'Stop'
                    Import-Module (Join-Path $root 'modules' 'Shmuelie.DotNet' 'Shmuelie.DotNet.psd1')
                    Import-Module (Join-Path $root 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1')
                    & (Get-Module Shmuelie.DotNet) {
                        $script:mutations = 0
                        function script:dotnet {
                            $global:LASTEXITCODE = 0
                            if ($args[1] -ne 'list') { $script:mutations++ }
                        }
                    }
                    $parameters = @{}
                    switch ($mode) {
                        'Confirm' { $parameters.Confirm = $true }
                        'ConfirmFalse' { $global:ConfirmPreference = 'Low'; $parameters.Confirm = $false }
                        'WhatIf' { $parameters.WhatIf = $true }
                        'AmbientWhatIf' { $global:WhatIfPreference = $true }
                    }
                    if ($commandName -eq 'Install-DotNetTool') {
                        & "$moduleName\$commandName" -Name 'new-tool' @parameters | Out-Null
                    } else {
                        1..3 | ForEach-Object { [pscustomobject]@{ PackageId = "tool-$_"; Global = $true } } |
                            & "$moduleName\$commandName" @parameters | Out-Null
                    }
                    & (Get-Module Shmuelie.DotNet) { $script:mutations }
                }.ToString()).AddArgument($repoRoot).AddArgument($moduleName).AddArgument($Command).AddArgument($Mode)
                $result = $powershell.Invoke()
                $powershell.HadErrors | Should -BeFalse -Because ($powershell.Streams.Error -join "`n")
                $result.Count | Should -Be 1
                $result[0] | Should -Be $Mutations
                $hostStub.PromptUI.PromptCount | Should -Be $Prompts
                if ($moduleName -eq 'Shmuelie.DotNet') {
                    $expectedMessages = $hostStub.PromptUI.Messages.ToArray()
                } else {
                    $hostStub.PromptUI.Messages.ToArray() | Should -Be $expectedMessages
                }
            } finally {
                $powershell.Dispose()
                $runspace.Dispose()
            }
        }
    }
}

Describe 'Repair-GlobalJson' {
    It 'sets sdk.rollForward to disable' {
        $globalJson = Join-Path $TestDrive 'global.json'
        Set-Content -Path $globalJson -Value '{"sdk":{"version":"9.0.100","rollForward":"latestFeature"}}'

        Push-Location $TestDrive
        try {
            Repair-GlobalJson -Confirm:$false
        } finally {
            Pop-Location
        }

        $content = Get-Content $globalJson -Raw | ConvertFrom-Json
        $content.sdk.version | Should -BeExactly '9.0.100'
        $content.sdk.rollForward | Should -BeExactly 'disable'
    }

    It 'does not change global.json under WhatIf' {
        $globalJson = Join-Path $TestDrive 'global.json'
        $original = '{"sdk":{"version":"9.0.100","rollForward":"latestFeature"}}'
        Set-Content -Path $globalJson -Value $original

        Push-Location $TestDrive
        try {
            Repair-GlobalJson -WhatIf
        } finally {
            Pop-Location
        }

        (Get-Content $globalJson -Raw).Trim() | Should -BeExactly $original
    }
}

Describe 'Update-InstalledPSResource' {
    BeforeAll {
        $script:OriginalPSResourceModules = @(Get-Module Microsoft.PowerShell.PSResourceGet)
        $script:PSResourceStub = New-Module -Name Microsoft.PowerShell.PSResourceGet -ScriptBlock {
            function Find-PSResource {
                [CmdletBinding()]
                param($Name, $Repository, [switch]$Prerelease, [System.Management.Automation.PSCredential]$Credential)
                throw 'Unmocked Find-PSResource.'
            }
            function Save-PSResource {
                [CmdletBinding(SupportsShouldProcess)]
                param($Name, $Version, $Path, $Repository, [switch]$TrustRepository,
                    [switch]$IncludeXml, [switch]$AcceptLicense, [switch]$SkipDependencyCheck,
                    [System.Management.Automation.PSCredential]$Credential)
                throw 'Unmocked Save-PSResource.'
            }
            function Get-PSResourceRepository {
                [CmdletBinding()]
                param()
                throw 'Unmocked Get-PSResourceRepository.'
            }
            Export-ModuleMember -Function Find-PSResource, Save-PSResource, Get-PSResourceRepository
        }
        Import-Module $script:PSResourceStub -Global -Force
    }

    AfterAll {
        Remove-Module -ModuleInfo $script:PSResourceStub -Force -ErrorAction Stop
        foreach ($module in $script:OriginalPSResourceModules) {
            Import-Module $module -Global -ErrorAction Stop
        }
    }

    BeforeEach {
        function New-TestSaveLayout {
            param(
                [Parameter(Mandatory)]
                [string]$Root,

                [Parameter(Mandatory)]
                [string]$Name,

                [string]$Version = '1.0.0',

                [string]$Prerelease,

                [string]$Repository,

                [string]$RepositorySourceLocation,

                [object]$Metadata,

                [switch]$Direct,

                [string]$DirectoryName = $Version
            )

            # Create a versioned Save-PSResource layout: <Root>/<Name>/<Version>/<Name>.psd1
            $versionRoot = Join-Path $Root $Name
            if (-not $Direct) { $versionRoot = Join-Path $versionRoot $DirectoryName }
            New-Item -ItemType Directory -Path $versionRoot -Force | Out-Null
            $manifestParameters = @{
                Path = Join-Path $versionRoot "$Name.psd1"
                ModuleVersion = $Version
                RootModule = "$Name.psm1"
            }
            if ($Prerelease) { $manifestParameters.Prerelease = $Prerelease }
            New-ModuleManifest @manifestParameters

            if ($PSBoundParameters.ContainsKey('Metadata')) {
                $Metadata | Export-Clixml -LiteralPath (Join-Path $versionRoot 'PSGetModuleInfo.xml') -Depth 5
            }
            elseif ($Repository -or $RepositorySourceLocation) {
                [PSCustomObject]@{
                    Name                     = $Name
                    Version                  = [version]$Version
                    Repository               = $Repository
                    RepositorySourceLocation = $RepositorySourceLocation
                } | Export-Clixml -LiteralPath (Join-Path $versionRoot 'PSGetModuleInfo.xml')
            }
        }

        # Default: remote has 2.0.0 available; individual tests set their own installed version.
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }
        Mock -ModuleName Shmuelie.Utilities Save-PSResource {}
        Mock -ModuleName Shmuelie.Utilities Get-PSResourceRepository { throw 'Unexpected repository enumeration.' }
    }

    Context 'manifest version fallback' {
        BeforeEach {
            $script:FallbackRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
            Mock Find-PSResource -ModuleName Shmuelie.Utilities { throw 'Unexpected resource lookup.' }
            Mock Save-PSResource -ModuleName Shmuelie.Utilities { throw 'Unexpected resource save.' }
            Mock Get-PSResourceRepository -ModuleName Shmuelie.Utilities { throw 'Unexpected repository enumeration.' }

            function Get-TestFallbackResource {
                & (Get-Module Shmuelie.Utilities) {
                    param($Path)
                    Get-InstalledPSResourceInPath -Path $Path
                } $script:FallbackRoot
            }
        }

        It 'recovers a <Layout> manifest with <MetadataState> XML and updates to <Remote>' -ForEach @(
            foreach ($layout in 'versioned', 'direct') {
                foreach ($metadataState in 'missing', 'corrupt', 'provenance-only') {
                    foreach ($remote in '1.0.0', '1.0.0-beta.10') {
                        @{ Layout = $layout; MetadataState = $metadataState; Remote = $remote }
                    }
                }
            }
        ) {
            $parameters = @{ Root = $script:FallbackRoot; Name = 'ModuleA'; Prerelease = 'beta.2'; Direct = ($Layout -eq 'direct') }
            if ($MetadataState -eq 'provenance-only') { $parameters.Metadata = @{ Repository = 'FeedA' } }
            New-TestSaveLayout @parameters
            if ($MetadataState -eq 'corrupt') {
                $directory = Join-Path $script:FallbackRoot 'ModuleA'
                if ($Layout -eq 'versioned') { $directory = Join-Path $directory '1.0.0' }
                Set-Content -LiteralPath (Join-Path $directory 'PSGetModuleInfo.xml') -Value '<broken'
            }
            $expectedRepository = if ($MetadataState -eq 'provenance-only') { 'FeedA' } else { 'PSGallery' }
            Mock Find-PSResource -ModuleName Shmuelie.Utilities { [pscustomobject]@{ Version = $Remote } } -ParameterFilter {
                $Name -eq 'ModuleA' -and $Repository -eq $expectedRepository -and $Prerelease
            }
            Mock Save-PSResource -ModuleName Shmuelie.Utilities {} -ParameterFilter {
                $Name -eq 'ModuleA' -and $Repository -eq $expectedRepository -and $Version -ceq $Remote -and $Path -eq $script:FallbackRoot
            }

            $resource = Get-TestFallbackResource
            $resource.Version | Should -BeExactly '1.0.0-beta.2'
            $resource.IsPrerelease | Should -BeTrue
            Update-InstalledPSResource -Path $script:FallbackRoot -Confirm:$false -WarningAction Stop
            Should -Invoke Find-PSResource -ModuleName Shmuelie.Utilities -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'ModuleA' -and $Repository -eq $expectedRepository -and $Prerelease
            }
            Should -Invoke Save-PSResource -ModuleName Shmuelie.Utilities -Times 1 -Exactly -ParameterFilter {
                $Version -ceq $Remote -and $Path -eq $script:FallbackRoot
            }
        }

        It 'keeps a stable <Layout> manifest on stable candidates with <MetadataState> XML' -ForEach @(
            foreach ($layout in 'versioned', 'direct') {
                foreach ($metadataState in 'missing', 'corrupt') {
                    @{ Layout = $layout; MetadataState = $metadataState }
                }
            }
        ) {
            New-TestSaveLayout -Root $script:FallbackRoot -Name ModuleA -Direct:($Layout -eq 'direct')
            if ($MetadataState -eq 'corrupt') {
                $directory = Join-Path $script:FallbackRoot 'ModuleA'
                if ($Layout -eq 'versioned') { $directory = Join-Path $directory '1.0.0' }
                Set-Content -LiteralPath (Join-Path $directory 'PSGetModuleInfo.xml') -Value '<broken'
            }
            Mock Find-PSResource -ModuleName Shmuelie.Utilities {
                [pscustomobject]@{ Version = '2.0.0-beta.1' }
                [pscustomobject]@{ Version = '1.0.0' }
            } -ParameterFilter { $Name -eq 'ModuleA' -and $Repository -eq 'PSGallery' -and -not $Prerelease }

            (Get-TestFallbackResource).IsPrerelease | Should -BeFalse
            Update-InstalledPSResource -Path $script:FallbackRoot -Confirm:$false -WarningAction Stop
            Should -Invoke Find-PSResource -ModuleName Shmuelie.Utilities -Times 1 -Exactly
            Should -Invoke Save-PSResource -ModuleName Shmuelie.Utilities -Times 0 -Exactly
        }

        It 'retains valid <Expected> XML over a disagreeing <Layout> manifest' -ForEach @(
            foreach ($layout in 'versioned', 'direct') {
                foreach ($version in '1.0.0', '1.0.0-rc.1') {
                    @{ Layout = $layout; Expected = $version }
                }
            }
        ) {
            New-TestSaveLayout -Root $script:FallbackRoot -Name ModuleA -Prerelease beta.2 -Direct:($Layout -eq 'direct') `
                -Metadata @{ Version = $Expected; Repository = 'FeedA' }
            Mock Import-PowerShellDataFile -ModuleName Shmuelie.Utilities { throw 'Valid XML must not require manifest evaluation.' }
            $resource = Get-TestFallbackResource
            $resource.Version | Should -BeExactly $Expected
            $resource.Repository | Should -BeExactly 'FeedA'
            Should -Invoke Import-PowerShellDataFile -ModuleName Shmuelie.Utilities -Times 0 -Exactly
            Should -Invoke Find-PSResource -ModuleName Shmuelie.Utilities -Times 0 -Exactly
            Should -Invoke Save-PSResource -ModuleName Shmuelie.Utilities -Times 0 -Exactly
        }

        It 'preserves a label-only XML prerelease completed by its numeric directory' {
            New-TestSaveLayout -Root $script:FallbackRoot -Name ModuleA -Prerelease beta.2 `
                -Metadata @{ Prerelease = 'rc.1'; Repository = 'FeedA' }
            Mock Import-PowerShellDataFile -ModuleName Shmuelie.Utilities { throw 'Recoverable XML must not require manifest evaluation.' }
            $resource = Get-TestFallbackResource
            $resource.Version | Should -BeExactly '1.0.0-rc.1'
            $resource.Repository | Should -BeExactly 'FeedA'
            Should -Invoke Import-PowerShellDataFile -ModuleName Shmuelie.Utilities -Times 0 -Exactly
        }

        It 'retains the numeric fallback for a dynamic manifest with <MetadataState> XML' -ForEach @(
            @{ MetadataState = 'missing' }
            @{ MetadataState = 'corrupt' }
        ) {
            New-TestSaveLayout -Root $script:FallbackRoot -Name ModuleA -Version 1.2.3
            $directory = Join-Path $script:FallbackRoot 'ModuleA' '1.2.3'
            Set-Content -LiteralPath (Join-Path $directory 'ModuleA.psd1') -Value @'
@{
    ModuleVersion = '1.2.3'
    FormatsToProcess = "$PSScriptRoot/ModuleA.format.ps1xml"
}
'@
            if ($MetadataState -eq 'corrupt') {
                Set-Content -LiteralPath (Join-Path $directory 'PSGetModuleInfo.xml') -Value '<broken'
            }
            $manifestPath = Join-Path $directory 'ModuleA.psd1'
            Mock Import-PowerShellDataFile -ModuleName Shmuelie.Utilities { throw 'Synthetic dynamic manifest is not a data file.' } -ParameterFilter {
                $LiteralPath -eq $manifestPath
            }
            $resource = Get-TestFallbackResource
            $resource.Version | Should -BeExactly '1.2.3'
            $resource.IsPrerelease | Should -BeFalse
            Should -Invoke Import-PowerShellDataFile -ModuleName Shmuelie.Utilities -Times 1 -Exactly -ParameterFilter {
                $LiteralPath -eq $manifestPath
            }
        }

        It 'inherits only old repository provenance for a newer manifest label <Prerelease>' -ForEach @(
            @{ Prerelease = ''; Expected = '1.5.0' }
            @{ Prerelease = 'beta.2'; Expected = '1.5.0-beta.2' }
        ) {
            New-TestSaveLayout -Root $script:FallbackRoot -Name ModuleA `
                -Metadata @{ Version = '1.0.0-rc.7'; Repository = 'FeedA' }
            New-TestSaveLayout -Root $script:FallbackRoot -Name ModuleA -Version 1.5.0 -Prerelease $Prerelease
            $resource = Get-TestFallbackResource
            $resource.Version | Should -BeExactly $Expected
            $resource.Repository | Should -BeExactly 'FeedA'
            $resource.Prerelease | Should -BeExactly $Prerelease
        }
    }

    It 'calls Save-PSResource with correct parameters for an outdated module (1.0.0 installed, 2.0.0 available)' {
        $modulesPath = Join-Path $TestDrive 'Outdated'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0'

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and
            $Version -eq '2.0.0' -and
            $Path -eq (Resolve-Path -LiteralPath $modulesPath).ProviderPath -and
            $Repository -eq 'PSGallery' -and
            $TrustRepository -and $IncludeXml -and $AcceptLicense -and $SkipDependencyCheck
        }
    }

    It 'does not call Save-PSResource for a module already at the latest version' {
        $modulesPath = Join-Path $TestDrive 'Current'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '2.0.0'

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }

    It 'updates only modules under the supplied path, not those in other paths' {
        $modulesPath = Join-Path $TestDrive 'InScope'
        $otherPath = Join-Path $TestDrive 'OutOfScope'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0'
        New-TestSaveLayout -Root $otherPath -Name 'ModuleB' -Version '1.0.0'

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter { $Name -eq 'ModuleA' }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0 -ParameterFilter { $Name -eq 'ModuleB' }
    }

    It 'does not call Save-PSResource under -WhatIf, but still queries the repository' {
        $modulesPath = Join-Path $TestDrive 'WhatIf'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RepoA'

        Update-InstalledPSResource -Path $modulesPath -WhatIf

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }

    It 'updates resources from their recorded repositories in a mixed module root' {
        $modulesPath = Join-Path $TestDrive 'MixedRepositories'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RepoA'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '1.0.0' -Repository 'RepoB'
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            if ($Repository -eq 'RepoA') { [PSCustomObject]@{ Version = [version]'2.0.0' } }
            if ($Repository -eq 'RepoB') { [PSCustomObject]@{ Version = [version]'3.0.0' } }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'RepoA'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleB' -and $Repository -eq 'RepoB'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and $Version -eq '2.0.0' -and $Repository -eq 'RepoA'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleB' -and $Version -eq '3.0.0' -and $Repository -eq 'RepoB'
        }
    }

    It 'uses an explicitly supplied repository instead of recorded provenance' {
        $modulesPath = Join-Path $TestDrive 'RepositoryOverride'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RecordedRepo'

        Update-InstalledPSResource -Path $modulesPath -Repository 'OverrideRepo' -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'OverrideRepo'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'OverrideRepo'
        }
    }

    It 'resolves source-only provenance to a configured repository name' {
        $modulesPath = Join-Path $TestDrive 'SourceOnly'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' `
            -RepositorySourceLocation 'https://packages.example.test/v3/index.json'
        Mock -ModuleName Shmuelie.Utilities Get-PSResourceRepository {
            [PSCustomObject]@{
                Name = 'SourceRepo'
                Uri  = [uri]'https://packages.example.test/v3/index.json'
            }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'SourceRepo'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'SourceRepo'
        }
    }

    It 'keeps a versioned module discoverable when its manifest contains dynamic expressions' {
        $modulesPath = Join-Path $TestDrive 'DynamicManifest'
        $versionRoot = Join-Path $modulesPath 'Dynamic.Module' '1.2.3'
        New-Item -ItemType Directory -Path $versionRoot -Force | Out-Null
        @'
@{
    RootModule = 'Dynamic.Module.psm1'
    ModuleVersion = '1.2.3'
    FormatsToProcess = "$PSScriptRoot/Dynamic.format.ps1xml"
}
'@ | Set-Content -LiteralPath (Join-Path $versionRoot 'Dynamic.Module.psd1')

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'Dynamic.Module'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'Dynamic.Module' -and $Repository -eq 'PSGallery'
        }
    }

    It 'inherits recorded provenance from an older version when the newest lacks metadata' {
        $modulesPath = Join-Path $TestDrive 'OlderProvenance'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RepoA'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.5.0'

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'RepoA'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'RepoA'
        }
    }

    It 'skips a module whose recorded source URI cannot be resolved instead of falling back' {
        $modulesPath = Join-Path $TestDrive 'UnresolvedSource'
        New-TestSaveLayout -Root $modulesPath -Name 'Private.Module' -Version '1.0.0' `
            -RepositorySourceLocation 'https://unknown.example.test/v3/index.json'
        Mock -ModuleName Shmuelie.Utilities Get-PSResourceRepository {
            [PSCustomObject]@{
                Name = 'PSGallery'
                Uri  = [uri]'https://www.powershellgallery.com/api/v2'
            }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false `
            -WarningVariable warnings -WarningAction SilentlyContinue

        $warnings | Should -HaveCount 1
        $warnings[0].Message | Should -Match 'unknown.example.test'
        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 0
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }

    It 'rejects an explicitly empty repository override' {
        $modulesPath = Join-Path $TestDrive 'EmptyRepository'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0'

        { Update-InstalledPSResource -Path $modulesPath -Repository '' -Confirm:$false } |
            Should -Throw

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 0
    }

    It 'filters module names before repository lookup without warning' {
        $modulesPath = Join-Path $TestDrive 'Filtered'
        New-TestSaveLayout -Root $modulesPath -Name 'Managed.One' -Version '1.0.0'
        New-TestSaveLayout -Root $modulesPath -Name 'Managed.Two' -Version '1.0.0'
        New-TestSaveLayout -Root $modulesPath -Name 'Local.Build' -Version '1.0.0'

        Update-InstalledPSResource -Path $modulesPath -Name 'Managed.*' -Exclude '*.Two' `
            -Confirm:$false -WarningVariable warnings

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'Managed.One'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 0 -ParameterFilter {
            $Name -in @('Managed.Two', 'Local.Build')
        }
        $warnings | Should -BeNullOrEmpty
    }

    It 'warns for an unavailable recorded repository and continues other resources' {
        $modulesPath = Join-Path $TestDrive 'UnavailableRepository'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'MissingRepo'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '1.0.0' -Repository 'RepoB'
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            if ($Repository -eq 'MissingRepo') { throw 'repository is not registered' }
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false `
            -WarningVariable warnings -WarningAction SilentlyContinue

        $warnings | Should -HaveCount 1
        $warnings[0].Message | Should -Match 'MissingRepo'
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0 -ParameterFilter {
            $Name -eq 'ModuleA'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleB' -and $Repository -eq 'RepoB'
        }
    }

    It 'keeps warning-only lookup failures, leaves versions in place, and emits no progress by default' {
        $modulesPath = Join-Path $TestDrive 'DefaultBehavior'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'MissingRepo'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '2.0.0' -Repository 'MissingRepo'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '1.0.0' -Repository 'RepoB'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '2.0.0' -Repository 'RepoB'

        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            if ($Repository -eq 'MissingRepo') { throw 'repository is not registered' }
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }
        Mock -ModuleName Shmuelie.Utilities Write-Progress {}

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false `
            -WarningVariable warnings -WarningAction SilentlyContinue

        $warnings | Should -HaveCount 1
        $warnings[0].Message | Should -Match 'MissingRepo'
        Test-Path -LiteralPath (Join-Path $modulesPath 'ModuleB' '1.0.0') | Should -BeTrue
        Should -Invoke -ModuleName Shmuelie.Utilities Write-Progress -Times 0 -Exactly
    }

    It 'emits per-module expanded progress and closes the progress bar' {
        $modulesPath = Join-Path $TestDrive 'ExpandedProgress'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RepoA'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '2.0.0' -Repository 'RepoB'
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            if ($Name -eq 'ModuleA') { return [PSCustomObject]@{ Version = [version]'2.0.0' } }
            return [PSCustomObject]@{ Version = [version]'2.0.0' }
        }
        Mock -ModuleName Shmuelie.Utilities Write-Progress {}

        Update-InstalledPSResource -Path $modulesPath -ExpandedProgress -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Write-Progress -Times 1 -ParameterFilter {
            $Status -match '^\[1/2\] ModuleA'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Write-Progress -Times 1 -ParameterFilter {
            $Status -match '^\[2/2\] ModuleB'
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Write-Progress -Times 1 -Exactly -ParameterFilter {
            $Completed
        }
    }

    It 'emits non-terminating lookup errors and continues under default error action when requested' {
        $modulesPath = Join-Path $TestDrive 'LookupErrorsContinue'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'MissingRepo'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '1.0.0' -Repository 'RepoB'
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            if ($Repository -eq 'MissingRepo') { throw 'repository is not registered' }
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        $lookupErrors = @()
        $threw = $false
        try {
            Update-InstalledPSResource -Path $modulesPath -FailOnLookupError -Confirm:$false `
                -ErrorVariable lookupErrors -ErrorAction Continue
        }
        catch {
            $threw = $true
        }

        $threw | Should -BeFalse
        ($lookupErrors | Where-Object FullyQualifiedErrorId -Match '^PSResourceLookupFailed') | Should -HaveCount 1
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -ParameterFilter {
            $Name -eq 'ModuleB' -and $Repository -eq 'RepoB'
        }
    }

    It 'supports terminating lookup errors with -ErrorAction Stop when requested' {
        $modulesPath = Join-Path $TestDrive 'LookupErrorsStop'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'MissingRepo'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '1.0.0' -Repository 'RepoB'
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            if ($Repository -eq 'MissingRepo') { throw 'repository is not registered' }
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        { Update-InstalledPSResource -Path $modulesPath -FailOnLookupError -Confirm:$false -ErrorAction Stop } |
            Should -Throw

        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0 -Exactly
    }

    It 'emits source-resolution lookup errors when -FailOnLookupError is requested' {
        $modulesPath = Join-Path $TestDrive 'ResolveLookupError'
        New-TestSaveLayout -Root $modulesPath -Name 'Private.Module' -Version '1.0.0' `
            -RepositorySourceLocation 'https://unknown.example.test/v3/index.json'
        Mock -ModuleName Shmuelie.Utilities Get-PSResourceRepository {
            [PSCustomObject]@{
                Name = 'PSGallery'
                Uri  = [uri]'https://www.powershellgallery.com/api/v2'
            }
        }

        $lookupErrors = @()
        Update-InstalledPSResource -Path $modulesPath -FailOnLookupError -Confirm:$false `
            -ErrorVariable lookupErrors -ErrorAction Continue `
            -WarningVariable warnings -WarningAction SilentlyContinue

        ($lookupErrors | Where-Object FullyQualifiedErrorId -Match '^PSResourceRepositoryResolveFailed') | Should -HaveCount 1
        $warnings | Should -BeNullOrEmpty
        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 0
    }

    It 'prunes older unlocked version directories while keeping the newest installed version' {
        $modulesPath = Join-Path $TestDrive 'PruneOlderVersions'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RepoA'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '2.0.0' -Repository 'RepoA'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '1.0.0' -Repository 'RepoB'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Version '2.0.0' -Repository 'RepoB'
        New-Item -ItemType Directory -Path (Join-Path $modulesPath 'ModuleB' 'backup') -Force | Out-Null

        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            if ($Name -eq 'ModuleA') { return [PSCustomObject]@{ Version = [version]'3.0.0' } }
            return [PSCustomObject]@{ Version = [version]'2.0.0' }
        }
        Mock -ModuleName Shmuelie.Utilities Save-PSResource {
            New-TestSaveLayout -Root $Path -Name $Name -Version $Version -Repository $Repository
        }

        Update-InstalledPSResource -Path $modulesPath -Prune -Confirm:$false

        @(
            Get-ChildItem -LiteralPath (Join-Path $modulesPath 'ModuleA') -Directory |
                Select-Object -ExpandProperty Name |
                Sort-Object
        ) | Should -Be @('3.0.0')
        @(
            Get-ChildItem -LiteralPath (Join-Path $modulesPath 'ModuleB') -Directory |
                Select-Object -ExpandProperty Name |
                Sort-Object
        ) | Should -Be @('2.0.0', 'backup')
    }

    It 'honors -WhatIf for pruning and keeps all existing versions untouched' {
        $modulesPath = Join-Path $TestDrive 'PruneWhatIf'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RepoA'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '2.0.0' -Repository 'RepoA'
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = [version]'3.0.0' }
        }

        Update-InstalledPSResource -Path $modulesPath -Prune -WhatIf

        @(
            Get-ChildItem -LiteralPath (Join-Path $modulesPath 'ModuleA') -Directory |
                Select-Object -ExpandProperty Name |
                Sort-Object
        ) | Should -Be @('1.0.0', '2.0.0')
    }

    It 'does not prune direct-layout modules even when side-by-side folders exist' {
        $modulesPath = Join-Path $TestDrive 'DirectLayoutNoPrune'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '2.0.0' -Repository 'RepoA' -Direct
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RepoA'
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        Update-InstalledPSResource -Path $modulesPath -Prune -Confirm:$false

        Test-Path -LiteralPath (Join-Path $modulesPath 'ModuleA' '1.0.0') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $modulesPath 'ModuleA' 'ModuleA.psd1') | Should -BeTrue
    }

    It 'keeps locked version directories intact when pruning fails to acquire rename access' {
        $modulesPath = Join-Path $TestDrive 'PruneLockedVersion'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' -Repository 'RepoA'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '2.0.0' -Repository 'RepoA'
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        $lockPath = Join-Path $modulesPath 'ModuleA' '1.0.0' 'lock.bin'
        Set-Content -LiteralPath $lockPath -Value 'locked'
        $lockStream = [System.IO.File]::Open(
            $lockPath,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
        try {
            Update-InstalledPSResource -Path $modulesPath -Prune -Confirm:$false `
                -WarningVariable warnings -WarningAction SilentlyContinue
        }
        finally {
            $lockStream.Dispose()
        }

        Test-Path -LiteralPath (Join-Path $modulesPath 'ModuleA' '1.0.0') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $modulesPath 'ModuleA' '2.0.0') | Should -BeTrue
        ($warnings | Where-Object Message -Match 'prune') | Should -Not -BeNullOrEmpty
    }

    It 'is a no-op for a missing path' {
        $modulesPath = Join-Path $TestDrive 'MissingPath'

        { Update-InstalledPSResource -Path $modulesPath -Confirm:$false } | Should -Not -Throw

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 0
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }

    It 'is a no-op for an empty path' {
        $modulesPath = Join-Path $TestDrive 'EmptyPath'
        New-Item -ItemType Directory -Path $modulesPath -Force | Out-Null

        { Update-InstalledPSResource -Path $modulesPath -Confirm:$false } | Should -Not -Throw

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 0
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }

    It 'recovers <Shape> prerelease metadata in a <Layout> layout' -ForEach @(
        $additionalDictionary = [System.Collections.Generic.Dictionary[string, string]]::new()
        $additionalDictionary.Add('IsPrerelease', 'true')
        $additionalDictionary.Add('NormalizedVersion', '1.0.0-beta.2')
        foreach ($shape in @(
            @{ Shape = 'Version string'; Metadata = @{ Version = '1.0.0-beta.2' } }
            @{ Shape = 'semantic Version object'; Metadata = @{ Version = [System.Management.Automation.SemanticVersion]'1.0.0-beta.2' } }
            @{ Shape = 'additional normalized version'; Metadata = @{
                Version = [version]'1.0.0'
                AdditionalMetadata = @{ IsPrerelease = 'true'; NormalizedVersion = '1.0.0-beta.2' }
            } }
            @{ Shape = 'object additional metadata'; Metadata = [PSCustomObject]@{
                Version = [version]'1.0.0'
                AdditionalMetadata = [PSCustomObject]@{ IsPrerelease = $true; NormalizedVersion = '1.0.0-beta.2' }
            } }
            @{ Shape = 'dictionary additional metadata'; Metadata = @{
                Version = [version]'1.0.0'
                AdditionalMetadata = $additionalDictionary
            } }
            @{ Shape = 'top-level normalized version'; Metadata = @{ NormalizedVersion = '1.0.0-beta.2' } }
            @{ Shape = 'normalized version without Version'; Metadata = @{
                AdditionalMetadata = @{ NormalizedVersion = '1.0.0-beta.2' }
            } }
            @{ Shape = 'split version and label'; Metadata = @{
                Version = [version]'1.0.0'; IsPrerelease = $true; Prerelease = 'beta.2'
            } }
            @{ Shape = 'split additional label'; Metadata = @{
                Version = [version]'1.0.0'; AdditionalMetadata = @{ IsPrerelease = 'true'; Prerelease = 'beta.2' }
            } }
            @{ Shape = 'invalid normalized version fallback'; Metadata = @{
                Version = '1.0.0-beta.2'; AdditionalMetadata = @{ NormalizedVersion = 'not-a-version' }
            } }
        )) {
            foreach ($layout in 'versioned', 'direct') {
                @{ Shape = $shape.Shape; Metadata = $shape.Metadata; Layout = $layout }
            }
        }
    ) {
        $modulesPath = Join-Path $TestDrive "MetadataShapes-$Shape-$Layout"
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata $Metadata -Direct:($Layout -eq 'direct')
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = '1.0.0-beta.10' }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'PSGallery' -and $Prerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'ModuleA' -and $Version -ceq '1.0.0-beta.10' -and
            $Repository -eq 'PSGallery' -and $Path -eq (Resolve-Path $modulesPath).ProviderPath
        }
    }

    It 'preserves the exact selected remote version from <Shape>' -ForEach @(
        @{ Shape = 'Version string'; Remote = @{ Version = '1.0.0-Preview.10+build.7' } }
        @{ Shape = 'semantic Version'; Remote = @{ Version = [System.Management.Automation.SemanticVersion]'1.0.0-Preview.10+build.7' } }
        @{ Shape = 'normalized additional metadata'; Remote = @{
            Version = [version]'1.0.0'; IsPrerelease = $true
            AdditionalMetadata = @{ NormalizedVersion = '1.0.0-Preview.10+build.7' }
        } }
        @{ Shape = 'split version and prerelease'; Remote = @{
            Version = [version]'1.0.0'; IsPrerelease = $true; Prerelease = 'Preview.10+build.7'
        } }
        @{ Shape = 'top-level normalized version'; Remote = @{ NormalizedVersion = '1.0.0-Preview.10+build.7' } }
        @{ Shape = 'split additional prerelease'; Remote = @{
            Version = [version]'1.0.0'; AdditionalMetadata = @{ IsPrerelease = 'true'; Prerelease = 'Preview.10+build.7' }
        } }
    ) {
        $modulesPath = Join-Path $TestDrive "RemoteShapes-$Shape"
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0-Preview.2' }
        Mock -ModuleName Shmuelie.Utilities Find-PSResource { [PSCustomObject]$Remote }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Version -ceq '1.0.0-Preview.10+build.7'
        }
    }

    It 'compares installed <Installed> to remote <Remote> semantically (update: <Update>)' -ForEach @(
        @{ Installed = '1.0.0-beta.2'; Remote = '1.0.0-beta.10'; Update = $true }
        @{ Installed = '1.0.0-beta.10'; Remote = '1.0.0-beta.2'; Update = $false }
        @{ Installed = '1.0.0-beta.10'; Remote = '1.0.0-beta.10'; Update = $false }
        @{ Installed = '1.0.0-beta.9999999999'; Remote = '1.0.0-beta.10000000000'; Update = $true }
        @{ Installed = '1.0.0-alpha'; Remote = '1.0.0-beta'; Update = $true }
        @{ Installed = '1.0.0-alpha'; Remote = '1.0.0-alpha.1'; Update = $true }
        @{ Installed = '1.0.0-alpha.1'; Remote = '1.0.0-alpha'; Update = $false }
        @{ Installed = '1.0.0-alpha.1'; Remote = '1.0.0-alpha.beta'; Update = $true }
        @{ Installed = '1.0.0-alpha.beta'; Remote = '1.0.0-alpha.1'; Update = $false }
        @{ Installed = '1.0.0-preview-feature.2'; Remote = '1.0.0-preview-feature.10'; Update = $true }
        @{ Installed = '1.0.0-RC.1'; Remote = '1.0.0-rc.1'; Update = $false }
        @{ Installed = '1.0.0-beta.2+build.1'; Remote = '1.0.0-beta.2+build.2'; Update = $false }
        @{ Installed = '1.0.0-rc.1'; Remote = '1.0.0'; Update = $true }
        @{ Installed = '2.0.0-beta.1'; Remote = '1.9.9'; Update = $false }
        @{ Installed = '1.0.0-rc.1'; Remote = '2.0.0-alpha.1'; Update = $true }
        @{ Installed = '1.0.0'; Remote = '1.0.0-rc.1'; Update = $false }
        @{ Installed = '1.0.0'; Remote = '2.0.0-beta.1'; Update = $false }
        @{ Installed = '1.0'; Remote = '1.0.0'; Update = $false }
        @{ Installed = '1.0.0.0'; Remote = '1.0.0'; Update = $false }
        @{ Installed = '1.0.0.1'; Remote = '1.0.0.2'; Update = $true }
        @{ Installed = '1.0.0.1-beta.2'; Remote = '1.0.0.1-beta.10'; Update = $true }
    ) {
        $modulesPath = Join-Path $TestDrive "VersionOrder-$Installed-$Remote"
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version ($Installed -split '[-+]')[0] `
            -Metadata @{ Version = $Installed }
        Mock -ModuleName Shmuelie.Utilities Find-PSResource { [PSCustomObject]@{ Version = $Remote } }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        $expectedPrerelease = ($Installed -split '\+', 2)[0] -match '-'
        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            [bool]$Prerelease -eq $expectedPrerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times ([int]$Update) -Exactly
        if ($Update) {
            Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
                $Version -ceq $Remote
            }
        }
    }

    It 'selects the highest remote semantic version from unordered results: <Expected>' -ForEach @(
        @{ Versions = @('1.0.0-beta.2', '1.0.0-beta.10', '1.0.0-alpha'); Expected = '1.0.0-beta.10' }
        @{ Versions = @('1.0.0-beta.10', '1.0.0', '1.0.0-rc.1'); Expected = '1.0.0' }
        @{ Versions = @('1.0.0', '2.0.0-alpha.1', '1.0.0-rc.1'); Expected = '2.0.0-alpha.1' }
    ) {
        $modulesPath = Join-Path $TestDrive "RemoteOrder-$Expected"
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0-alpha' }
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            foreach ($item in $Versions) { [PSCustomObject]@{ Version = $item } }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Version -ceq $Expected
        }
    }

    It 'keeps stable metadata stable for <Shape>, even if prereleases are returned' -ForEach @(
        @{ Shape = 'false string'; Metadata = @{
            Version = [version]'1.0.0'; AdditionalMetadata = @{ IsPrerelease = 'false'; NormalizedVersion = '1.0.0' }
        } }
        @{ Shape = 'false boolean'; Metadata = @{ Version = [version]'1.0.0'; IsPrerelease = $false } }
    ) {
        $modulesPath = Join-Path $TestDrive "StableChannel-$Shape"
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata $Metadata
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = '3.0.0-beta.1' }
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            -not $PesterBoundParameters.ContainsKey('Prerelease')
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Version -eq '2.0.0'
        }
    }

    It 'chooses installed semantic versions and their provenance across direct and versioned layouts: <DirectVersion>' -ForEach @(
        @{ DirectVersion = '1.0.0-beta.2'; VersionedVersion = '1.0.0-beta.10'; ExpectedRepository = 'VersionedRepo'; ExpectedPrerelease = $true }
        @{ DirectVersion = '1.0.0-beta.10'; VersionedVersion = '1.0.0-beta.2'; ExpectedRepository = 'DirectRepo'; ExpectedPrerelease = $true }
        @{ DirectVersion = '1.0.0'; VersionedVersion = '1.0.0-rc.1'; ExpectedRepository = 'DirectRepo'; ExpectedPrerelease = $false }
        @{ DirectVersion = '1.0.0-rc.1'; VersionedVersion = '1.0.0'; ExpectedRepository = 'VersionedRepo'; ExpectedPrerelease = $false }
    ) {
        $modulesPath = Join-Path $TestDrive "InstalledOrder-$DirectVersion-$VersionedVersion"
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Direct `
            -Metadata @{ Version = $DirectVersion; Repository = 'DirectRepo' }
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' `
            -Metadata @{ Version = $VersionedVersion; Repository = 'VersionedRepo' }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq $ExpectedRepository -and [bool]$Prerelease -eq $ExpectedPrerelease
        }
    }

    It 'inherits only repository provenance from an older prerelease, not its channel' {
        $modulesPath = Join-Path $TestDrive 'OlderPrereleaseProvenance'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.0.0' `
            -Metadata @{ Version = '1.0.0-beta.2'; Repository = 'RepoA' }
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.5.0'

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'RepoA' -and -not $Prerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'RepoA' -and $Version -eq '2.0.0'
        }
    }

    It 'uses the highest older semantic version for missing provenance' {
        $modulesPath = Join-Path $TestDrive 'OlderSemanticProvenance'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Direct `
            -Metadata @{ Version = '1.0.0-beta.10'; Repository = 'LatestRepo' }
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' `
            -Metadata @{ Version = '1.0.0-beta.2'; Repository = 'OlderRepo' }
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Version '1.5.0'

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'LatestRepo' -and -not $Prerelease
        }
    }

    It 'preserves prerelease tracking with repository override and confines saving to the selected path' {
        $modulesPath = Join-Path $TestDrive 'PrereleaseOverride'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' `
            -Metadata @{ Version = '1.0.0-beta.2'; Repository = 'RecordedRepo' }
        New-TestSaveLayout -Root (Join-Path $TestDrive 'OtherRoot') -Name 'OtherModule' `
            -Metadata @{ Version = '1.0.0-beta.2'; Repository = 'RecordedRepo' }
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = [version]'1.0.0'; Prerelease = 'beta.10'; IsPrerelease = $true }
        }

        Update-InstalledPSResource -Path $modulesPath -Repository 'OverrideRepo' -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'OverrideRepo' -and $Prerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'ModuleA' -and $Repository -eq 'OverrideRepo' -and $Version -eq '1.0.0-beta.10' -and
            $Path -eq (Resolve-Path $modulesPath).ProviderPath -and
            $TrustRepository -and $IncludeXml -and $AcceptLicense -and $SkipDependencyCheck
        }
    }

    It 'resolves prerelease source-only provenance and queries that feed with prereleases' {
        $modulesPath = Join-Path $TestDrive 'PrereleaseSource'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{
            Version = '1.0.0-beta.2'; RepositorySourceLocation = 'https://packages.example.test/v3/index.json/'
        }
        Mock -ModuleName Shmuelie.Utilities Get-PSResourceRepository {
            [PSCustomObject]@{ Name = 'SourceRepo'; Uri = [uri]'https://packages.example.test/v3/index.json' }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'SourceRepo' -and $Prerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'SourceRepo' -and $Version -eq '2.0.0'
        }
    }

    It 'retains prerelease metadata for a dynamic manifest in a <Layout> layout' -ForEach @(
        @{ Layout = 'versioned' }
        @{ Layout = 'direct' }
    ) {
        $modulesPath = Join-Path $TestDrive "DynamicPrerelease-$Layout"
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Direct:($Layout -eq 'direct') `
            -Metadata @{ Version = '1.0.0-beta.2'; Repository = 'RepoA' }
        $manifestRoot = Join-Path $modulesPath 'ModuleA'
        if ($Layout -eq 'versioned') { $manifestRoot = Join-Path $manifestRoot '1.0.0' }
        Set-Content -LiteralPath (Join-Path $manifestRoot 'ModuleA.psd1') -Value @'
@{
    ModuleVersion = '1.0.0'
    FormatsToProcess = "$PSScriptRoot/ModuleA.format.ps1xml"
}
'@
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = '1.0.0-beta.10' }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'RepoA' -and $Prerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Version -eq '1.0.0-beta.10'
        }
    }

    It 'uses a manifest version when metadata and a usable version directory are absent' {
        $modulesPath = Join-Path $TestDrive 'ManifestFallback'
        New-TestSaveLayout -Root $modulesPath -Name 'DirectModule' -Direct
        New-TestSaveLayout -Root $modulesPath -Name 'VersionedModule' -DirectoryName 'current'

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 2 -Exactly -ParameterFilter {
            $Version -eq '2.0.0' -and $Repository -eq 'PSGallery'
        }
    }

    It 'falls back to the versioned layout when metadata cannot be read' {
        $modulesPath = Join-Path $TestDrive 'CorruptMetadata'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA'
        Set-Content -LiteralPath (Join-Path $modulesPath 'ModuleA' '1.0.0' 'PSGetModuleInfo.xml') -Value '<broken'

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'PSGallery' -and -not $Prerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly
    }

    It 'filters prerelease names before querying and leaves stable modules stable in a mixed root' {
        $modulesPath = Join-Path $TestDrive 'MixedChannels'
        foreach ($moduleName in 'Managed.Preview', 'Managed.Excluded', 'Other.Preview') {
            New-TestSaveLayout -Root $modulesPath -Name $moduleName -Metadata @{ Version = '1.0.0-beta.2' }
        }
        New-TestSaveLayout -Root $modulesPath -Name 'Managed.Stable'

        Update-InstalledPSResource -Path $modulesPath -Name 'Managed.*,NoMatch' -Exclude '*.Excluded,*.Local' -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 2 -Exactly
        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Managed.Preview' -and $Prerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Managed.Stable' -and -not $Prerelease
        }
    }

    It 'queries prereleases under WhatIf without saving or changing the layout' {
        $modulesPath = Join-Path $TestDrive 'PrereleaseWhatIf'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0-beta.2'; Repository = 'RepoA' }
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = '1.0.0-beta.10' }
        }

        Update-InstalledPSResource -Path $modulesPath -WhatIf

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'RepoA' -and $Prerelease
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
        Get-ChildItem -LiteralPath (Join-Path $modulesPath 'ModuleA') -Directory | Should -HaveCount 1
    }

    It 'does not save when the prerelease lookup returns no results' {
        $modulesPath = Join-Path $TestDrive 'MissingRemote'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0-beta.2' }
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {}

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter { $Prerelease }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }

    It 'warns and skips a <Layout> prerelease whose label cannot be recovered' -ForEach @(
        @{ Layout = 'versioned' }
        @{ Layout = 'direct' }
    ) {
        $modulesPath = Join-Path $TestDrive "MissingLabel-$Layout"
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Direct:($Layout -eq 'direct') -Metadata @{
            Version = [version]'1.0.0'; AdditionalMetadata = @{ IsPrerelease = 'true' }
        }

        $warnings = @(Update-InstalledPSResource -Path $modulesPath -Confirm:$false -WarningAction Continue 3>&1)

        $warnings | Should -HaveCount 1
        $warnings[0].Message | Should -Match 'Could not determine module version'
        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 0
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }

    It 'warns and skips an invalid remote version without blocking a valid result' {
        $modulesPath = Join-Path $TestDrive 'InvalidRemote'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0-beta.2' }
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = 'not-a-version' }
            [PSCustomObject]@{ Version = '1.0.0-beta.10' }
        }

        Update-InstalledPSResource -Path $modulesPath -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue

        $warnings | Should -HaveCount 1
        $warnings[0].Message | Should -Match 'Could not determine version'
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Version -eq '1.0.0-beta.10'
        }
    }

    It 'forwards -Credential to Find-PSResource and Save-PSResource when -Repository is explicitly specified' {
        $modulesPath = Join-Path $TestDrive 'CredentialForward'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0'; Repository = 'PSGallery' }
        $credential = [pscredential]::new('test-user', (ConvertTo-SecureString 'synthetic-secret-token' -AsPlainText -Force))
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        Update-InstalledPSResource -Path $modulesPath -Repository 'GitHubFeed' -Credential $credential -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'GitHubFeed' -and [object]::ReferenceEquals($Credential, $credential)
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'GitHubFeed' -and $Version -eq '2.0.0' -and [object]::ReferenceEquals($Credential, $credential)
        }
    }

    It 'does not pass Credential to Find-PSResource or Save-PSResource when -Credential is omitted' {
        $modulesPath = Join-Path $TestDrive 'CredentialOmitted'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0'; Repository = 'PSGallery' }
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        Update-InstalledPSResource -Path $modulesPath -Repository 'PSGallery' -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $null -eq $Credential
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 1 -Exactly -ParameterFilter {
            $null -eq $Credential
        }
    }

    It 'rejects -Credential without an explicit -Repository to prevent mixed-provenance leakage' {
        $modulesPath = Join-Path $TestDrive 'CredentialMissingRepo'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0'; Repository = 'RepoA' }
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleB' -Metadata @{ Version = '1.0.0'; Repository = 'RepoB' }
        $credential = [pscredential]::new('test-user', (ConvertTo-SecureString 'synthetic-secret-token' -AsPlainText -Force))

        { Update-InstalledPSResource -Path $modulesPath -Credential $credential -Confirm:$false } |
            Should -Throw '*Specify -Repository explicitly when providing -Credential*'

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 0
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }

    It 'forwards -Credential only to Find-PSResource under -WhatIf without saving' {
        $modulesPath = Join-Path $TestDrive 'CredentialWhatIf'
        New-TestSaveLayout -Root $modulesPath -Name 'ModuleA' -Metadata @{ Version = '1.0.0'; Repository = 'GitHubFeed' }
        $credential = [pscredential]::new('test-user', (ConvertTo-SecureString 'synthetic-secret-token' -AsPlainText -Force))
        Mock -ModuleName Shmuelie.Utilities Find-PSResource {
            [PSCustomObject]@{ Version = [version]'2.0.0' }
        }

        Update-InstalledPSResource -Path $modulesPath -Repository 'GitHubFeed' -Credential $credential -WhatIf

        Should -Invoke -ModuleName Shmuelie.Utilities Find-PSResource -Times 1 -Exactly -ParameterFilter {
            $Repository -eq 'GitHubFeed' -and [object]::ReferenceEquals($Credential, $credential)
        }
        Should -Invoke -ModuleName Shmuelie.Utilities Save-PSResource -Times 0
    }
}

Describe 'UtilitiesCli OpenSSH predictor and native tab completion' -Tag 'UtilitiesCliOpenSsh' {
    BeforeAll {
        $script:openSshRoot = (New-Item -ItemType Directory -Path (
            Join-Path $TestDrive "utilities-cli-openssh-$([guid]::NewGuid().ToString('N'))"
        ) -ErrorAction Stop).FullName
        $script:openSshSource = Join-Path $repoRoot 'modules' 'Shmuelie.Utilities' 'Predictor'
        Copy-Item -LiteralPath (Join-Path $script:openSshSource 'UtilitiesCliPredictor.csproj') -Destination $script:openSshRoot -ErrorAction Stop
        Copy-Item -LiteralPath (Join-Path $script:openSshSource 'UtilitiesCli') -Destination (Join-Path $script:openSshRoot 'UtilitiesCli') -Recurse -ErrorAction Stop
        $script:openSshBin = Join-Path $script:openSshRoot 'bin'
        $dotnet = (Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $previousBuildLogPath = $env:MSBUILDDEBUGPATH
        try {
            $env:MSBUILDDEBUGPATH = Join-Path $script:openSshRoot 'build-logs'
            $buildOutput = & $dotnet build (Join-Path $script:openSshRoot 'UtilitiesCliPredictor.csproj') `
                -c Release -o $script:openSshBin --nologo -v q --disable-build-servers -p:UseSharedCompilation=false 2>&1
            $buildExitCode = $LASTEXITCODE
        } finally {
            $env:MSBUILDDEBUGPATH = $previousBuildLogPath
        }
        if ($buildExitCode -ne 0) {
            throw "UtilitiesCliPredictor source build failed (exit $buildExitCode): $($buildOutput -join [Environment]::NewLine)"
        }
        $script:openSshPwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }

    AfterAll {
        if ($script:openSshRoot -and (Test-Path -LiteralPath $script:openSshRoot)) {
            if ((Split-Path $script:openSshRoot -Parent) -cne $TestDrive) {
                throw 'Refusing cleanup outside the owned OpenSSH TestDrive.'
            }
            Remove-Item -LiteralPath $script:openSshRoot -Recurse -Force -ErrorAction Stop
        }
    }

    It 'predicts and tab-completes ssh, scp, sftp, ssh-add, and ssh-keygen safely from local config' {
        $output = & $script:openSshPwsh -NoProfile -NonInteractive -File (
            Join-Path $PSScriptRoot 'fixtures' 'Test-UtilitiesCliOpenSsh.ps1'
        ) -AssemblyPath (Join-Path $script:openSshBin 'UtilitiesCliPredictor.dll') `
            -ModuleManifestPath (Join-Path $repoRoot 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1') 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated OpenSSH prediction/completion test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 8
    }

    It 'predicts and tab-completes tar and curl safely' {
        $output = & $script:openSshPwsh -NoProfile -NonInteractive -File (
            Join-Path $PSScriptRoot 'fixtures' 'Test-UtilitiesCliTarCurl.ps1'
        ) -AssemblyPath (Join-Path $script:openSshBin 'UtilitiesCliPredictor.dll') `
            -ModuleManifestPath (Join-Path $repoRoot 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1') 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated tar/curl prediction/completion test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 2
    }

    It 'fails closed during native tab completion when UtilitiesCliPredictor.dll is not loaded' {
        $manifest = Join-Path $repoRoot 'modules' 'Shmuelie.Utilities' 'Shmuelie.Utilities.psd1'
        $emptyDir = Join-Path $TestDrive ("empty-tab-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $emptyDir -Force | Out-Null
        $probe = @"
`$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath '$($emptyDir.Replace("'", "''"))'
Import-Module '$($manifest.Replace("'", "''"))' -Force
if ('UtilitiesCliPredictor.UtilitiesCliCommandPredictor' -as [type]) {
    throw 'Expected source import without compiled UtilitiesCliPredictor.dll.'
}
`$matches = @((TabExpansion2 -InputScript 'ssh -o ' -CursorColumn 7).CompletionMatches)
`$matches.Count
"@
        $output = & $script:openSshPwsh -NoProfile -NonInteractive -Command $probe 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Source-only fail-closed probe failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        [int](($output | Select-Object -Last 1).ToString().Trim()) | Should -Be 0
    }
}

Describe 'UtilitiesCli predictor lifecycle ownership' -Tag 'UtilitiesCliLifecycle' {
    BeforeAll {
        $script:cliLifecycleRoot = (New-Item -ItemType Directory -Path (
            Join-Path $TestDrive "utilities-cli-lifecycle-$([guid]::NewGuid().ToString('N'))"
        ) -ErrorAction Stop).FullName
        $script:cliLifecycleChild = Join-Path $script:cliLifecycleRoot 'lifecycle.ps1'
        $script:cliLifecycleSource = Join-Path $repoRoot 'modules' 'Shmuelie.Utilities'
        $script:cliLifecyclePwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        Set-Content -LiteralPath $script:cliLifecycleChild -Encoding utf8 -Value @'
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$Mode
)
$ErrorActionPreference = 'Stop'
$module = $null
$externalBinary = $null

function Assert-LifecycleState([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

try {
    $staged = Join-Path $Root 'Shmuelie.Utilities'
    Copy-Item -LiteralPath $Source -Destination $staged -Recurse -Force -ErrorAction Stop
    $manifest = Join-Path $staged 'Shmuelie.Utilities.psd1'
    $predictorSource = @"
using System;
using System.Collections.Generic;
using System.Management.Automation;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Threading;
namespace UtilitiesCliPredictor {
    public sealed class UtilitiesCliCommandPredictor : ICommandPredictor {
        public static readonly Guid PredictorId = new Guid("3f7a2c91-8b4e-4d61-a21f-6e9c4b0d1f58");
        public static int Imports;
        public static int Removals;
        public Guid Id => PredictorId;
        public string Name => "UtilitiesCli";
        public string Description => "Lifecycle test predictor";
        public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken token) => default;
        public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
        public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
        public void OnSuggestionAccepted(PredictionClient client, uint session, string text) { }
        public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
        public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }
    }
    public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup {
        public void OnImport() {
            SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, new UtilitiesCliCommandPredictor());
            UtilitiesCliCommandPredictor.Imports++;
        }
        public void OnRemove(PSModuleInfo module) {
            SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, UtilitiesCliCommandPredictor.PredictorId);
            UtilitiesCliCommandPredictor.Removals++;
        }
    }
}
"@
    if ($Mode -in @('Bundled', 'Preloaded')) {
        $bin = (New-Item -ItemType Directory -Path (Join-Path $staged 'bin') -Force -ErrorAction Stop).FullName
        $binaryPath = Join-Path $bin 'UtilitiesCliPredictor.dll'
        Add-Type -TypeDefinition $predictorSource -OutputAssembly $binaryPath -ErrorAction Stop
        if ($Mode -eq 'Preloaded') {
            $externalBinary = Import-Module $binaryPath -PassThru -ErrorAction Stop
        }
    }

    $idleCountBefore = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -Force -ErrorAction Ignore).Count
    $module = Import-Module $manifest -Force -PassThru -ErrorAction Stop
    Assert-LifecycleState (@(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -Force -ErrorAction Ignore).Count -eq $idleCountBefore) 'Module added a PowerShell.OnIdle subscriber.'

    if ($Mode -in @('Bundled', 'Preloaded')) {
        Assert-LifecycleState ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'UtilitiesCli') 'UtilitiesCli predictor must be registered while module is loaded.'
    } else {
        Assert-LifecycleState ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -notcontains 'UtilitiesCli') 'UtilitiesCli predictor unexpectedly registered without a bundled binary.'
    }

    Remove-Module $module -Force -ErrorAction Stop
    $module = $null

    if ($Mode -eq 'Bundled') {
        Assert-LifecycleState (-not (Get-Module UtilitiesCliPredictor)) 'Loader-owned UtilitiesCliPredictor module leaked after removal.'
        Assert-LifecycleState ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -notcontains 'UtilitiesCli') 'Loader-owned UtilitiesCli predictor registration leaked.'
    } elseif ($Mode -eq 'Preloaded') {
        Assert-LifecycleState ([bool](Get-Module UtilitiesCliPredictor)) 'Caller-owned UtilitiesCliPredictor module was removed.'
        Assert-LifecycleState ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'UtilitiesCli') 'Caller-owned UtilitiesCli predictor registration was removed.'
        Assert-LifecycleState ([UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::Removals -eq 0) 'Caller-owned UtilitiesCli predictor cleanup ran unexpectedly.'
    }

    [pscustomobject]@{ Mode = $Mode } | ConvertTo-Json -Compress
} finally {
    if ($module) { Remove-Module $module -Force -ErrorAction SilentlyContinue }
    if ($externalBinary) { Remove-Module $externalBinary -Force -ErrorAction SilentlyContinue }
}
'@
    }

    AfterAll {
        if ($script:cliLifecycleRoot -and (Test-Path -LiteralPath $script:cliLifecycleRoot)) {
            if ((Split-Path $script:cliLifecycleRoot -Parent) -cne $TestDrive) {
                throw 'Refusing cleanup outside the owned CLI lifecycle TestDrive.'
            }
            Remove-Item -LiteralPath $script:cliLifecycleRoot -Recurse -Force -ErrorAction Stop
        }
    }

    It 'preserves caller-owned UtilitiesCli predictor and never subscribes to PowerShell.OnIdle for <Mode>' -ForEach @(
        @{ Mode = 'NoPredictor' }
        @{ Mode = 'Bundled' }
        @{ Mode = 'Preloaded' }
    ) {
        $scenarioRoot = Join-Path $script:cliLifecycleRoot ([guid]::NewGuid().ToString('N'))
        $output = & $script:cliLifecyclePwsh -NoProfile -NonInteractive -File $script:cliLifecycleChild `
            -Source $script:cliLifecycleSource -Root $scenarioRoot -Mode $Mode 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated UtilitiesCli lifecycle test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Mode | Should -BeExactly $Mode
    }
}

Describe 'Compare-PackageVersion' {
    It 'compares <ReferenceVersion> and <DifferenceVersion> as <Expected> (<Case>)' -ForEach @(
        @{ Case = 'single-segment equality with zero padding'; ReferenceVersion = '2'; DifferenceVersion = '2.0.0'; Expected = 0 }
        @{ Case = '2-segment equality'; ReferenceVersion = '1.2'; DifferenceVersion = '1.2'; Expected = 0 }
        @{ Case = '3-segment equality'; ReferenceVersion = '2.56.1'; DifferenceVersion = '2.56.1'; Expected = 0 }
        @{ Case = '4-segment equality'; ReferenceVersion = '10.0.26100.1'; DifferenceVersion = '10.0.26100.1'; Expected = 0 }
        @{ Case = '5-segment equality'; ReferenceVersion = '2.56.1.0.1'; DifferenceVersion = '2.56.1.0.1'; Expected = 0 }
        @{ Case = '5-segment less than'; ReferenceVersion = '2.56.1.0.1'; DifferenceVersion = '2.56.1.0.2'; Expected = -1 }
        @{ Case = '5-segment greater than'; ReferenceVersion = '2.56.1.0.2'; DifferenceVersion = '2.56.1.0.1'; Expected = 1 }
        @{ Case = 'multi-digit segment ordering (10 > 2)'; ReferenceVersion = '2.56.1.0.10'; DifferenceVersion = '2.56.1.0.2'; Expected = 1 }
        @{ Case = 'multi-digit segment ordering (2 < 10)'; ReferenceVersion = '2.56.1.0.2'; DifferenceVersion = '2.56.1.0.10'; Expected = -1 }
        @{ Case = 'zero right-padding shorter left'; ReferenceVersion = '2.56.1'; DifferenceVersion = '2.56.1.0.0'; Expected = 0 }
        @{ Case = 'zero right-padding shorter right'; ReferenceVersion = '2.56.1.0.0'; DifferenceVersion = '2.56.1'; Expected = 0 }
        @{ Case = 'shorter version less than non-zero trailing segment'; ReferenceVersion = '2.56.1'; DifferenceVersion = '2.56.1.0.1'; Expected = -1 }
        @{ Case = '6-segment version ordering'; ReferenceVersion = '1.2.3.4.5.6'; DifferenceVersion = '1.2.3.4.5.5'; Expected = 1 }
        @{ Case = 'leading zeros in numeric segment'; ReferenceVersion = '2.56.01.0.02'; DifferenceVersion = '2.56.1.0.2'; Expected = 0 }
        @{ Case = 'segments exceeding Int32.MaxValue'; ReferenceVersion = '1.2026122812345678901'; DifferenceVersion = '1.2026122812345678902'; Expected = -1 }
    ) {
        $result = Compare-PackageVersion -ReferenceVersion $ReferenceVersion -DifferenceVersion $DifferenceVersion
        $result | Should -BeOfType [int]
        $result | Should -Be $Expected
    }

    It 'accepts positional arguments' {
        Compare-PackageVersion '2.56.1.0.1' '2.56.1.0.2' | Should -Be -1
    }

    It 'accepts -Left and -Right parameter aliases' {
        Compare-PackageVersion -Left '1.2.0' -Right '1.10.0' | Should -Be -1
        Compare-PackageVersion -Left '2.56.1' -Right '2.56.1.0.0' | Should -Be 0
        Compare-PackageVersion -Left '2.56.1.0.10' -Right '2.56.1.0.2' | Should -Be 1

        $cmd = Get-Command -Name Compare-PackageVersion
        $cmd.Parameters['ReferenceVersion'].Aliases | Should -Contain 'Left'
        $cmd.Parameters['DifferenceVersion'].Aliases | Should -Contain 'Right'
    }

    It 'throws a descriptive error for invalid <ParameterName> (<Case>)' -ForEach @(
        @{ Case = 'empty string'; ParameterName = 'ReferenceVersion'; Left = ''; Right = '1.0' }
        @{ Case = 'whitespace only'; ParameterName = 'ReferenceVersion'; Left = '   '; Right = '1.0' }
        @{ Case = 'leading whitespace'; ParameterName = 'ReferenceVersion'; Left = ' 1.0'; Right = '1.0' }
        @{ Case = 'trailing newline'; ParameterName = 'ReferenceVersion'; Left = "1.0`n"; Right = '1.0' }
        @{ Case = 'leading dot'; ParameterName = 'ReferenceVersion'; Left = '.1.0'; Right = '1.0' }
        @{ Case = 'trailing dot'; ParameterName = 'ReferenceVersion'; Left = '1.0.'; Right = '1.0' }
        @{ Case = 'empty middle segment'; ParameterName = 'ReferenceVersion'; Left = '1..0'; Right = '1.0' }
        @{ Case = 'alphabetic segment'; ParameterName = 'ReferenceVersion'; Left = '1.2.a'; Right = '1.2.0' }
        @{ Case = 'prerelease suffix'; ParameterName = 'ReferenceVersion'; Left = '1.2.3-beta.1'; Right = '1.2.3' }
        @{ Case = 'v-prefixed string'; ParameterName = 'ReferenceVersion'; Left = 'v1.2.3'; Right = '1.2.3' }
        @{ Case = 'negative segment'; ParameterName = 'ReferenceVersion'; Left = '1.-2.0'; Right = '1.2.0' }
        @{ Case = 'non-ASCII Unicode digits'; ParameterName = 'ReferenceVersion'; Left = ([string][char]0x0661) + '.0'; Right = '1.0' }
        @{ Case = 'invalid DifferenceVersion'; ParameterName = 'DifferenceVersion'; Left = '1.0'; Right = '1.0.bad' }
    ) {
        { Compare-PackageVersion -ReferenceVersion $Left -DifferenceVersion $Right } |
            Should -Throw -ExpectedMessage "*$ParameterName*"
    }
}
