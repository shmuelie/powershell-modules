#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $script:RepoRoot = $repoRoot
    $script:ModuleManifest = Join-Path $repoRoot 'modules' 'Shmuelie.WinRT' 'Shmuelie.WinRT.psd1'

    if ($IsWindows) {
        $binlogRoot = Join-Path $repoRoot 'artifacts' 'winrt-tests'
        New-Item -ItemType Directory -Path $binlogRoot -Force | Out-Null
        $cmdletsProject = Join-Path $repoRoot 'modules' 'Shmuelie.WinRT' 'Cmdlets' 'Shmuelie.WinRT.Cmdlets.csproj'
        $cmdletsBin = Join-Path $repoRoot 'modules' 'Shmuelie.WinRT' 'bin'
        dotnet publish $cmdletsProject --configuration Release --output $cmdletsBin --nologo "-bl:$(Join-Path $binlogRoot "winrt-cmdlets-$([guid]::NewGuid()).binlog")"
        if ($LASTEXITCODE -ne 0) {
            throw 'Shmuelie.WinRT.Cmdlets publish failed; cannot run Shmuelie.WinRT tests.'
        }

        Import-Module $script:ModuleManifest -Force

        if (-not ('Shmuelie.WinRT.Tests.FakeAsyncAction' -as [type])) {
            $sdkDll = Join-Path $cmdletsBin 'Microsoft.Windows.SDK.NET.dll'
            $rtDll = Join-Path $cmdletsBin 'WinRT.Runtime.dll'
            $null = [System.Reflection.Assembly]::LoadFrom($rtDll)
            $null = [System.Reflection.Assembly]::LoadFrom($sdkDll)
            $fakeCode = @'
using System;
using System.Threading;
using System.Threading.Tasks;
using Windows.Foundation;

namespace Shmuelie.WinRT.Tests
{
    public sealed class FakeAsyncAction : IAsyncAction
    {
        private readonly SemaphoreSlim _gate = new SemaphoreSlim(1, 1);
        private AsyncStatus _status = AsyncStatus.Started;
        private Exception _error;
        private AsyncActionCompletedHandler _completed;

        public bool CancelCalled { get; private set; }
        public bool CloseCalled { get; private set; }
        public uint Id => 1;
        public AsyncStatus Status { get { _gate.Wait(); try { return _status; } finally { _gate.Release(); } } }
        public Exception ErrorCode { get { _gate.Wait(); try { return _error; } finally { _gate.Release(); } } }

        public AsyncActionCompletedHandler Completed
        {
            get { _gate.Wait(); try { return _completed; } finally { _gate.Release(); } }
            set
            {
                bool fire = false;
                AsyncStatus status;
                _gate.Wait();
                try
                {
                    _completed = value;
                    status = _status;
                    fire = value != null && _status != AsyncStatus.Started;
                }
                finally { _gate.Release(); }
                if (fire) value(this, status);
            }
        }

        public void GetResults()
        {
            _gate.Wait();
            try { if (_status == AsyncStatus.Error && _error != null) throw _error; }
            finally { _gate.Release(); }
        }

        public void Cancel()
        {
            AsyncActionCompletedHandler handler = null;
            _gate.Wait();
            try
            {
                CancelCalled = true;
                if (_status != AsyncStatus.Started) return;
                _status = AsyncStatus.Canceled;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Canceled);
        }

        public void Close() { CloseCalled = true; }

        public void CompleteSuccess()
        {
            AsyncActionCompletedHandler handler = null;
            _gate.Wait();
            try
            {
                if (_status != AsyncStatus.Started) return;
                _status = AsyncStatus.Completed;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Completed);
        }

        public void CompleteError(Exception error)
        {
            AsyncActionCompletedHandler handler = null;
            _gate.Wait();
            try
            {
                if (_status != AsyncStatus.Started) return;
                _error = error;
                _status = AsyncStatus.Error;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Error);
        }
    }

    public sealed class FakeAsyncActionWithProgress : IAsyncActionWithProgress<int>
    {
        private readonly SemaphoreSlim _gate = new SemaphoreSlim(1, 1);
        private AsyncStatus _status = AsyncStatus.Started;
        private Exception _error;
        private AsyncActionWithProgressCompletedHandler<int> _completed;
        private AsyncActionProgressHandler<int> _progress;

        public bool CancelCalled { get; private set; }
        public bool CloseCalled { get; private set; }
        public uint Id => 2;
        public AsyncStatus Status { get { _gate.Wait(); try { return _status; } finally { _gate.Release(); } } }
        public Exception ErrorCode { get { _gate.Wait(); try { return _error; } finally { _gate.Release(); } } }

        public AsyncActionProgressHandler<int> Progress
        {
            get { _gate.Wait(); try { return _progress; } finally { _gate.Release(); } }
            set { _gate.Wait(); try { _progress = value; } finally { _gate.Release(); } }
        }

        public AsyncActionWithProgressCompletedHandler<int> Completed
        {
            get { _gate.Wait(); try { return _completed; } finally { _gate.Release(); } }
            set
            {
                bool fire = false;
                AsyncStatus status;
                _gate.Wait();
                try
                {
                    _completed = value;
                    status = _status;
                    fire = value != null && _status != AsyncStatus.Started;
                }
                finally { _gate.Release(); }
                if (fire) value(this, status);
            }
        }

        public void ReportProgress(int value)
        {
            AsyncActionProgressHandler<int> handler;
            _gate.Wait();
            try { handler = _progress; }
            finally { _gate.Release(); }
            if (handler != null) handler(this, value);
        }

        public void GetResults()
        {
            _gate.Wait();
            try { if (_status == AsyncStatus.Error && _error != null) throw _error; }
            finally { _gate.Release(); }
        }

        public void Cancel()
        {
            AsyncActionWithProgressCompletedHandler<int> handler = null;
            _gate.Wait();
            try
            {
                CancelCalled = true;
                if (_status != AsyncStatus.Started) return;
                _status = AsyncStatus.Canceled;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Canceled);
        }

        public void Close() { CloseCalled = true; }

        public void CompleteSuccess()
        {
            AsyncActionWithProgressCompletedHandler<int> handler = null;
            _gate.Wait();
            try
            {
                if (_status != AsyncStatus.Started) return;
                _status = AsyncStatus.Completed;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Completed);
        }

        public void RunWithBackgroundProgress(int[] steps)
        {
            Task.Run(async () =>
            {
                foreach (int s in steps)
                {
                    await Task.Delay(10);
                    ReportProgress(s);
                }
                await Task.Delay(10);
                CompleteSuccess();
            });
        }
    }

    public sealed class FakeAsyncOperation : IAsyncOperation<string>
    {
        private readonly SemaphoreSlim _gate = new SemaphoreSlim(1, 1);
        private AsyncStatus _status = AsyncStatus.Started;
        private Exception _error;
        private string _result;
        private AsyncOperationCompletedHandler<string> _completed;

        public bool CancelCalled { get; private set; }
        public bool CloseCalled { get; private set; }
        public uint Id => 3;
        public AsyncStatus Status { get { _gate.Wait(); try { return _status; } finally { _gate.Release(); } } }
        public Exception ErrorCode { get { _gate.Wait(); try { return _error; } finally { _gate.Release(); } } }

        public AsyncOperationCompletedHandler<string> Completed
        {
            get { _gate.Wait(); try { return _completed; } finally { _gate.Release(); } }
            set
            {
                bool fire = false;
                AsyncStatus status;
                _gate.Wait();
                try
                {
                    _completed = value;
                    status = _status;
                    fire = value != null && _status != AsyncStatus.Started;
                }
                finally { _gate.Release(); }
                if (fire) value(this, status);
            }
        }

        public string GetResults()
        {
            _gate.Wait();
            try
            {
                if (_status == AsyncStatus.Error && _error != null) throw _error;
                return _result;
            }
            finally { _gate.Release(); }
        }

        public void Cancel()
        {
            AsyncOperationCompletedHandler<string> handler = null;
            _gate.Wait();
            try
            {
                CancelCalled = true;
                if (_status != AsyncStatus.Started) return;
                _status = AsyncStatus.Canceled;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Canceled);
        }

        public void Close() { CloseCalled = true; }

        public void CompleteResult(string value)
        {
            AsyncOperationCompletedHandler<string> handler = null;
            _gate.Wait();
            try
            {
                if (_status != AsyncStatus.Started) return;
                _result = value;
                _status = AsyncStatus.Completed;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Completed);
        }

        public void CompleteError(Exception error)
        {
            AsyncOperationCompletedHandler<string> handler = null;
            _gate.Wait();
            try
            {
                if (_status != AsyncStatus.Started) return;
                _error = error;
                _status = AsyncStatus.Error;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Error);
        }

        public void CompleteAfterDelay(string value, int delayMs)
        {
            Task.Run(async () =>
            {
                await Task.Delay(delayMs);
                CompleteResult(value);
            });
        }
    }

    public sealed class FakeAsyncOperationWithProgress : IAsyncOperationWithProgress<string, double>
    {
        private readonly SemaphoreSlim _gate = new SemaphoreSlim(1, 1);
        private AsyncStatus _status = AsyncStatus.Started;
        private Exception _error;
        private string _result;
        private AsyncOperationWithProgressCompletedHandler<string, double> _completed;
        private AsyncOperationProgressHandler<string, double> _progress;

        public bool CancelCalled { get; private set; }
        public bool CloseCalled { get; private set; }
        public uint Id => 4;
        public AsyncStatus Status { get { _gate.Wait(); try { return _status; } finally { _gate.Release(); } } }
        public Exception ErrorCode { get { _gate.Wait(); try { return _error; } finally { _gate.Release(); } } }

        public AsyncOperationProgressHandler<string, double> Progress
        {
            get { _gate.Wait(); try { return _progress; } finally { _gate.Release(); } }
            set { _gate.Wait(); try { _progress = value; } finally { _gate.Release(); } }
        }

        public AsyncOperationWithProgressCompletedHandler<string, double> Completed
        {
            get { _gate.Wait(); try { return _completed; } finally { _gate.Release(); } }
            set
            {
                bool fire = false;
                AsyncStatus status;
                _gate.Wait();
                try
                {
                    _completed = value;
                    status = _status;
                    fire = value != null && _status != AsyncStatus.Started;
                }
                finally { _gate.Release(); }
                if (fire) value(this, status);
            }
        }

        public string GetResults()
        {
            _gate.Wait();
            try
            {
                if (_status == AsyncStatus.Error && _error != null) throw _error;
                return _result;
            }
            finally { _gate.Release(); }
        }

        public void Cancel()
        {
            AsyncOperationWithProgressCompletedHandler<string, double> handler = null;
            _gate.Wait();
            try
            {
                CancelCalled = true;
                if (_status != AsyncStatus.Started) return;
                _status = AsyncStatus.Canceled;
                handler = _completed;
            }
            finally { _gate.Release(); }
            if (handler != null) handler(this, AsyncStatus.Canceled);
        }

        public void Close() { CloseCalled = true; }

        public void RunWithBackgroundProgress(double[] steps, string finalResult)
        {
            Task.Run(async () =>
            {
                foreach (double s in steps)
                {
                    await Task.Delay(10);
                    AsyncOperationProgressHandler<string, double> p;
                    _gate.Wait();
                    try { p = _progress; }
                    finally { _gate.Release(); }
                    if (p != null) p(this, s);
                }
                await Task.Delay(10);
                AsyncOperationWithProgressCompletedHandler<string, double> handler = null;
                _gate.Wait();
                try
                {
                    if (_status != AsyncStatus.Started) return;
                    _result = finalResult;
                    _status = AsyncStatus.Completed;
                    handler = _completed;
                }
                finally { _gate.Release(); }
                if (handler != null) handler(this, AsyncStatus.Completed);
            });
        }
    }
}
'@
            Add-Type -TypeDefinition $fakeCode -ReferencedAssemblies @($sdkDll, $rtDll, 'System.Threading') -IgnoreWarnings -WarningAction SilentlyContinue
        }
    }
}

AfterAll {
    Remove-Module Shmuelie.WinRT -Force -ErrorAction SilentlyContinue
}

Describe 'Shmuelie.WinRT module surface' -Skip:(-not $IsWindows) {
    It 'exports all four WinRT cmdlets with zero aliases and valid HelpUri' {
        $manifest = Test-ModuleManifest $script:ModuleManifest
        @($manifest.ExportedCmdlets.Keys | Sort-Object) | Should -Be @('ConvertTo-WinRTTask', 'Get-WinRTType', 'Import-WinRTProjection', 'Wait-WinRTAsync')
        @($manifest.ExportedFunctions.Keys) | Should -HaveCount 0
        @($manifest.ExportedAliases.Keys) | Should -HaveCount 0

        foreach ($cmdName in @('ConvertTo-WinRTTask', 'Get-WinRTType', 'Import-WinRTProjection', 'Wait-WinRTAsync')) {
            (Get-Command $cmdName -Module Shmuelie.WinRT).HelpUri |
                Should -BeExactly "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.WinRT/$cmdName.html"
        }
    }

    It 'ships MAML XML help for all exported cmdlets' {
        (Get-Help Shmuelie.WinRT\Wait-WinRTAsync).Synopsis | Should -Match 'Windows Runtime'
        (Get-Help Shmuelie.WinRT\ConvertTo-WinRTTask).Synopsis | Should -Match 'Task'
        (Get-Help Shmuelie.WinRT\Import-WinRTProjection).Synopsis | Should -Match 'projection'
        (Get-Help Shmuelie.WinRT\Get-WinRTType).Synopsis | Should -Match 'projected'
    }
}

Describe 'Wait-WinRTAsync' -Skip:(-not $IsWindows) {
    It 'awaits an already-completed IAsyncAction, emits nothing, and calls Close()' {
        $action = [Shmuelie.WinRT.Tests.FakeAsyncAction]::new()
        $action.CompleteSuccess()

        $out = @($action | Wait-WinRTAsync)
        $out | Should -HaveCount 0
        $action.CloseCalled | Should -BeTrue
    }

    It 'awaits a delayed IAsyncOperation<T> and returns its typed result' {
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op.CompleteAfterDelay('winrt-payload', 30)

        $result = $op | Wait-WinRTAsync
        $result | Should -BeExactly 'winrt-payload'
        $op.CloseCalled | Should -BeTrue
    }

    It 'honors -NoClose by leaving IAsyncInfo open' {
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op.CompleteResult('kept-open')

        $result = Wait-WinRTAsync -InputObject $op -NoClose
        $result | Should -BeExactly 'kept-open'
        $op.CloseCalled | Should -BeFalse
    }

    It 'streams multiple piped IAsyncOperation<T> instances in order' {
        $op1 = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op2 = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op1.CompleteResult('first')
        $op2.CompleteAfterDelay('second', 20)

        $results = @($op1, $op2 | Wait-WinRTAsync)
        $results | Should -Be @('first', 'second')
    }

    It 'marshals IAsyncActionWithProgress<T> progress onto the PowerShell pipeline thread' {
        $pipelineThreadId = [System.Environment]::CurrentManagedThreadId
        $observedSteps = [System.Collections.Generic.List[int]]::new()
        $observedThreads = [System.Collections.Generic.List[int]]::new()

        $action = [Shmuelie.WinRT.Tests.FakeAsyncActionWithProgress]::new()
        $action.RunWithBackgroundProgress([int[]]@(10, 50, 100))

        $out = @($action | Wait-WinRTAsync -ProgressActivity 'Action progress' -OnProgress {
            param($step)
            $observedSteps.Add([int]$step)
            $observedThreads.Add([System.Environment]::CurrentManagedThreadId)
        })

        $out | Should -HaveCount 0
        @($observedSteps) | Should -Be @(10, 50, 100)
        @($observedThreads | Select-Object -Unique) | Should -Be @($pipelineThreadId)
        $action.CloseCalled | Should -BeTrue
    }

    It 'marshals IAsyncOperationWithProgress<T, U> progress onto the pipeline thread and returns TResult' {
        $pipelineThreadId = [System.Environment]::CurrentManagedThreadId
        $observed = [System.Collections.Generic.List[double]]::new()
        $threadIds = [System.Collections.Generic.List[int]]::new()

        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperationWithProgress]::new()
        $op.RunWithBackgroundProgress([double[]]@(25.0, 75.0, 100.0), 'done-with-progress')

        $result = $op | Wait-WinRTAsync -ProgressActivity 'Op progress' -OnProgress {
            param($p)
            $observed.Add([double]$p)
            $threadIds.Add([System.Environment]::CurrentManagedThreadId)
        }

        $result | Should -BeExactly 'done-with-progress'
        @($observed) | Should -Be @(25.0, 75.0, 100.0)
        @($threadIds | Select-Object -Unique) | Should -Be @($pipelineThreadId)
    }

    It 'cancels via IAsyncInfo.Cancel() and reports OperationTimeout when -Timeout expires' {
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $err = $null
        $null = Wait-WinRTAsync -InputObject $op -Timeout ([timespan]::FromMilliseconds(40)) -ErrorVariable err -ErrorAction SilentlyContinue

        $op.CancelCalled | Should -BeTrue
        $err | Should -HaveCount 1
        $err[0].FullyQualifiedErrorId | Should -Match '^WinRTAsyncTimeout'
        $err[0].CategoryInfo.Category | Should -Be ([System.Management.Automation.ErrorCategory]::OperationTimeout)
    }

    It 'cancels via IAsyncInfo.Cancel() when -CancellationToken is triggered' {
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $cts = [System.Threading.CancellationTokenSource]::new()
        $cts.CancelAfter(30)
        try {
            $err = $null
            $null = Wait-WinRTAsync -InputObject $op -CancellationToken $cts.Token -ErrorVariable err -ErrorAction SilentlyContinue
            $op.CancelCalled | Should -BeTrue
            $err | Should -HaveCount 1
            $err[0].FullyQualifiedErrorId | Should -Match '^WinRTAsyncCanceled'
        } finally {
            $cts.Dispose()
        }
    }

    It 'handles an already-canceled WinRT operation cleanly' {
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op.Cancel()

        $err = $null
        $null = Wait-WinRTAsync -InputObject $op -ErrorVariable err -ErrorAction SilentlyContinue
        $err | Should -HaveCount 1
        $err[0].FullyQualifiedErrorId | Should -Match '^WinRTAsyncCanceled'
    }

    It 'unwraps COMException faults and preserves HRESULT diagnostics' {
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $comEx = [System.Runtime.InteropServices.COMException]::new('Access denied by WinRT', ([int]0x80070005 -bor 0) -as [int])
        $op.CompleteError($comEx)

        $err = $null
        $null = Wait-WinRTAsync -InputObject $op -ErrorVariable err -ErrorAction SilentlyContinue
        $err | Should -HaveCount 1
        $err[0].Exception | Should -BeOfType ([System.Runtime.InteropServices.COMException])
        $err[0].FullyQualifiedErrorId | Should -Match 'WinRTAsyncCOMError_0x80070005'
        $err[0].ErrorDetails.Message | Should -Match '0x80070005'
    }

    It 'rejects non-WinRT input objects with InvalidArgument' {
        $err = $null
        $null = Wait-WinRTAsync -InputObject 'not-a-winrt-async' -ErrorVariable err -ErrorAction SilentlyContinue
        $err | Should -HaveCount 1
        $err[0].CategoryInfo.Category | Should -Be ([System.Management.Automation.ErrorCategory]::InvalidArgument)
    }

    It 'rejects non-positive -Timeout values' {
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        { Wait-WinRTAsync -InputObject $op -Timeout ([timespan]::Zero) } | Should -Throw '*positive TimeSpan*'
    }
}

Describe 'ConvertTo-WinRTTask' -Skip:(-not $IsWindows) {
    It 'converts IAsyncOperation<T> and composes concurrently via Task.WhenAll' {
        $op1 = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op2 = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op1.CompleteAfterDelay('alpha', 25)
        $op2.CompleteAfterDelay('beta', 25)

        $tasks = @($op1, $op2 | ConvertTo-WinRTTask)
        $tasks | Should -HaveCount 2
        $results = [System.Threading.Tasks.Task]::WhenAll([System.Threading.Tasks.Task[string][]]$tasks).GetAwaiter().GetResult()
        $results | Should -Be @('alpha', 'beta')
    }

    It 'converts IAsyncAction and forwards CancellationToken to IAsyncInfo.Cancel()' {
        $action = [Shmuelie.WinRT.Tests.FakeAsyncAction]::new()
        $cts = [System.Threading.CancellationTokenSource]::new()
        try {
            $task = ConvertTo-WinRTTask -InputObject $action -CancellationToken $cts.Token
            $cts.Cancel()
            $action.CancelCalled | Should -BeTrue
            $task.IsCanceled | Should -BeTrue
        } finally {
            $cts.Dispose()
        }
    }

    It 'rejects non-IProgress objects passed to -Progress' {
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperationWithProgress]::new()
        $err = $null
        $null = ConvertTo-WinRTTask -InputObject $op -Progress 'invalid-progress' -ErrorVariable err -ErrorAction SilentlyContinue
        $err | Should -HaveCount 1
        $err[0].CategoryInfo.Category | Should -Be ([System.Management.Automation.ErrorCategory]::InvalidArgument)
    }
}

Describe 'Import-WinRTProjection' -Skip:(-not $IsWindows) {
    It 'loads the bundled Windows SDK projection into Default ALC and is idempotent' {
        $first = Import-WinRTProjection
        $first.AssemblyName | Should -BeExactly 'Microsoft.Windows.SDK.NET'
        $first.Source | Should -BeExactly 'WindowsSdk'
        $first.LoadContextName | Should -BeExactly 'Default'
        $first.ExportedTypeCount | Should -BeGreaterThan 0
        $first.Assembly | Should -Not -BeNullOrEmpty

        $second = Import-WinRTProjection
        $second.AlreadyLoaded | Should -BeTrue
        [object]::ReferenceEquals($first.Assembly, $second.Assembly) | Should -BeTrue

        $json = [Windows.Data.Json.JsonObject]::Parse('{"status":"ok"}')
        $json.GetNamedString('status') | Should -BeExactly 'ok'
    }

    It 'loads a custom projection assembly in an isolated ALC while sharing Windows SDK identity and resolving sibling deps' {
        $projRoot = Join-Path $TestDrive ('custom-proj-' + [guid]::NewGuid().ToString('N'))
        $depSrc = Join-Path $projRoot 'dep'
        $projSrc = Join-Path $projRoot 'proj'
        $outDir = Join-Path $projRoot 'out'
        New-Item -ItemType Directory -Path $depSrc, $projSrc, $outDir -Force | Out-Null

        $sdkDll = (Import-WinRTProjection).Location
        $rtDll = Join-Path (Split-Path $sdkDll -Parent) 'WinRT.Runtime.dll'

        Set-Content -LiteralPath (Join-Path $depSrc 'SampleDep.csproj') -Value @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
    <Nullable>enable</Nullable>
  </PropertyGroup>
</Project>
'@
        Set-Content -LiteralPath (Join-Path $depSrc 'Helper.cs') -Value @'
namespace SampleDep;
public static class Helper
{
    public static string Tag() => "from-sibling-dependency";
}
'@
        Set-Content -LiteralPath (Join-Path $projSrc 'SampleProjection.csproj') -Value @"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0-windows10.0.19041.0</TargetFramework>
    <Nullable>enable</Nullable>
  </PropertyGroup>
  <ItemGroup>
    <ProjectReference Include="..\dep\SampleDep.csproj" />
  </ItemGroup>
</Project>
"@
        Set-Content -LiteralPath (Join-Path $projSrc 'SampleProjectedType.cs') -Value @'
using Windows.Data.Json;
namespace SampleProjection;
public sealed class SampleProjectedType
{
    public static string GetTag() => SampleDep.Helper.Tag();
    public static JsonObject ParseJson(string raw) => JsonObject.Parse(raw);
}
'@
        $buildOut = & dotnet build (Join-Path $projSrc 'SampleProjection.csproj') --configuration Release --output $outDir --nologo 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($buildOut -join [Environment]::NewLine)

        $projDll = (Join-Path $outDir 'SampleProjection.dll').Replace("'", "''")
        $escapedManifest = $script:ModuleManifest.Replace("'", "''")
        $probe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedManifest' -Force
`$loaded = Import-WinRTProjection -LiteralPath '$projDll'
if (`$loaded.AssemblyName -ne 'SampleProjection') { throw "Unexpected name: `$(`$loaded.AssemblyName)" }
if (`$loaded.Source -ne 'Custom') { throw "Unexpected source: `$(`$loaded.Source)" }
if (`$loaded.AlreadyLoaded) { throw 'Expected AlreadyLoaded = false on first load' }
if (`$loaded.LoadContextName -notlike 'Shmuelie.WinRT.Projection:*') { throw "Unexpected ALC: `$(`$loaded.LoadContextName)" }
if (`$loaded.ExportedTypeCount -lt 1) { throw 'Expected ExportedTypeCount >= 1' }
`$sampleType = @(Get-WinRTType -Projection 'SampleProjection' -Name 'SampleProjectedType')
if (`$sampleType.Count -ne 1) { throw "Expected 1 type, got `$(`$sampleType.Count)" }
if (`$sampleType[0]::GetTag() -ne 'from-sibling-dependency') { throw 'Sibling dependency call failed' }
`$parsed = `$sampleType[0]::ParseJson('{"host":"contoso"}')
if (`$parsed -isnot [Windows.Data.Json.JsonObject]) { throw 'Windows SDK type identity mismatch across ALC' }
if (`$parsed.GetNamedString('host') -ne 'contoso') { throw 'Unexpected JSON value' }
`$reloaded = Import-WinRTProjection -LiteralPath '$projDll'
if (-not `$reloaded.AlreadyLoaded) { throw 'Expected AlreadyLoaded = true on repeat load' }
if (-not [object]::ReferenceEquals(`$loaded.Assembly, `$reloaded.Assembly)) { throw 'Expected same Assembly instance on repeat load' }
'OK'
"@
        $out = & pwsh -NoProfile -NonInteractive -Command $probe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
        ($out | Select-Object -Last 1) | Should -BeExactly 'OK'
    }

    It 'supports literal paths containing wildcard characters' {
        $literalDir = Join-Path $TestDrive 'proj-[1]'
        $srcDir = Join-Path $TestDrive 'literal-src'
        New-Item -ItemType Directory -Path $literalDir, $srcDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $srcDir 'LiteralProj.csproj') -Value @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
  </PropertyGroup>
</Project>
'@
        Set-Content -LiteralPath (Join-Path $srcDir 'Marker.cs') -Value 'namespace LiteralProj; public sealed class Marker {}'
        $stageOut = Join-Path $TestDrive 'literal-out'
        $buildOut = & dotnet build (Join-Path $srcDir 'LiteralProj.csproj') --configuration Release --output $stageOut --nologo 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($buildOut -join [Environment]::NewLine)

        $dllPath = (Join-Path $literalDir 'LiteralProj.dll').Replace("'", "''")
        Copy-Item -LiteralPath (Join-Path $stageOut 'LiteralProj.dll') -Destination (Join-Path $literalDir 'LiteralProj.dll') -Force

        $escapedManifest = $script:ModuleManifest.Replace("'", "''")
        $probe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedManifest' -Force
`$info = Import-WinRTProjection -LiteralPath '$dllPath'
if (`$info.AssemblyName -ne 'LiteralProj' -or `$info.Source -ne 'Custom') { throw 'Unexpected literal load result' }
'OK'
"@
        $out = & pwsh -NoProfile -NonInteractive -Command $probe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
        ($out | Select-Object -Last 1) | Should -BeExactly 'OK'
    }

    It 'reports ObjectNotFound for missing paths and InvalidArgument for invalid binaries' {
        $missing = Join-Path $TestDrive 'does-not-exist.dll'
        $err1 = $null
        $null = Import-WinRTProjection -LiteralPath $missing -ErrorVariable err1 -ErrorAction SilentlyContinue
        $err1 | Should -HaveCount 1
        $err1[0].CategoryInfo.Category | Should -Be ([System.Management.Automation.ErrorCategory]::ObjectNotFound)

        $badDll = Join-Path $TestDrive 'not-an-assembly.dll'
        Set-Content -LiteralPath $badDll -Value 'not a PE image'
        $err2 = $null
        $null = Import-WinRTProjection -LiteralPath $badDll -ErrorVariable err2 -ErrorAction SilentlyContinue
        $err2 | Should -HaveCount 1
        $err2[0].CategoryInfo.Category | Should -Be ([System.Management.Automation.ErrorCategory]::InvalidArgument)
    }
}

Describe 'Get-WinRTType' -Skip:(-not $IsWindows) {
    It 'resolves exact full WinRT type names and allows instantiation' {
        $jsonType = Get-WinRTType 'Windows.Data.Json.JsonObject'
        $jsonType | Should -HaveCount 1
        $jsonType[0].FullName | Should -BeExactly 'Windows.Data.Json.JsonObject'
        ($jsonType[0]::Parse('{"k":"v"}')).GetNamedString('k') | Should -BeExactly 'v'
    }

    It 'filters projected types by Namespace and Name wildcards' {
        $types = @(Get-WinRTType -Namespace 'Windows.Management.Deployment' -Name '*Package*')
        $types.Count | Should -BeGreaterThan 0
        @($types | Where-Object FullName -eq 'Windows.Management.Deployment.PackageManager') | Should -HaveCount 1
    }

    It 'auto-loads the bundled Windows SDK projection in a fresh session' {
        $escapedManifest = $script:ModuleManifest.Replace("'", "''")
        $probe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedManifest' -Force
`$t = Get-WinRTType 'Windows.Data.Json.JsonObject'
`$t.FullName
"@
        $out = & pwsh -NoProfile -NonInteractive -Command $probe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
        ($out | Select-Object -Last 1) | Should -BeExactly 'Windows.Data.Json.JsonObject'
    }
}

Describe 'Platform gating and Shmuelie.Windows co-existence' -Skip:(-not $IsWindows) {
    It 'fails closed with PlatformNotSupportedException on unsupported Windows builds for all cmdlets' {
        $baseType = [Shmuelie.WinRT.Cmdlets.WinRTCommandBase]
        $field = $baseType.GetField('PlatformCheckOverride', [System.Reflection.BindingFlags]::Static -bor [System.Reflection.BindingFlags]::NonPublic)
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op.CompleteResult('unreachable')
        try {
            $field.SetValue($null, [Func[bool]]{ $false })
            { Wait-WinRTAsync -InputObject $op } | Should -Throw '*Windows 10 (build 19041 or later)*'
            { Import-WinRTProjection } | Should -Throw '*Windows 10 (build 19041 or later)*'
            { Get-WinRTType 'Windows.Data.Json.JsonObject' } | Should -Throw '*Windows 10 (build 19041 or later)*'
        } finally {
            $field.SetValue($null, $null)
        }
    }

    It 'co-loads cleanly with Shmuelie.Windows in either import order without duplicate WinRT assemblies' {
        $stageRoot = Join-Path $TestDrive 'coload-stage'
        $winStage = & (Join-Path $script:RepoRoot 'build' 'Build-Module.ps1') -Module Shmuelie.Windows -OutputPath $stageRoot
        $winrtStage = & (Join-Path $script:RepoRoot 'build' 'Build-Module.ps1') -Module Shmuelie.WinRT -OutputPath $stageRoot
        $winManifest = (Join-Path $winStage.FullName 'Shmuelie.Windows.psd1').Replace("'", "''")
        $winrtManifest = (Join-Path $winrtStage.FullName 'Shmuelie.WinRT.psd1').Replace("'", "''")

        foreach ($order in @(@($winManifest, $winrtManifest), @($winrtManifest, $winManifest))) {
            $probe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$($order[0])' -Force
Import-Module '$($order[1])' -Force
`$null = Get-Command Get-AppInstallerApp -Module Shmuelie.Windows -ErrorAction Stop
`$null = Get-Command Wait-WinRTAsync -Module Shmuelie.WinRT -ErrorAction Stop
`$proj = Import-WinRTProjection
`$jsonType = Get-WinRTType 'Windows.Data.Json.JsonObject'
if (`$jsonType.FullName -ne 'Windows.Data.Json.JsonObject') { throw 'Unexpected type resolution' }
`$sdkCopies = @([System.Runtime.Loader.AssemblyLoadContext]::All | ForEach-Object { `$_.Assemblies } | Where-Object { `$_.GetName().Name -eq 'Microsoft.Windows.SDK.NET' })
`$rtCopies = @([System.Runtime.Loader.AssemblyLoadContext]::All | ForEach-Object { `$_.Assemblies } | Where-Object { `$_.GetName().Name -eq 'WinRT.Runtime' })
if (`$sdkCopies.Count -ne 1) { throw "Expected 1 Microsoft.Windows.SDK.NET assembly, found `$(`$sdkCopies.Count)" }
if (`$rtCopies.Count -ne 1) { throw "Expected 1 WinRT.Runtime assembly, found `$(`$rtCopies.Count)" }
'OK'
"@
            $out = & pwsh -NoProfile -NonInteractive -Command $probe 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
            ($out | Select-Object -Last 1) | Should -Be 'OK'
        }
    }
}
