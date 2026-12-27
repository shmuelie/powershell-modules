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
    It 'exports only Wait-WinRTAsync and ConvertTo-WinRTTask with zero aliases and valid HelpUri' {
        $manifest = Test-ModuleManifest $script:ModuleManifest
        @($manifest.ExportedCmdlets.Keys | Sort-Object) | Should -Be @('ConvertTo-WinRTTask', 'Wait-WinRTAsync')
        @($manifest.ExportedFunctions.Keys) | Should -HaveCount 0
        @($manifest.ExportedAliases.Keys) | Should -HaveCount 0

        (Get-Command Wait-WinRTAsync -Module Shmuelie.WinRT).HelpUri |
            Should -BeExactly 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.WinRT/Wait-WinRTAsync.html'
        (Get-Command ConvertTo-WinRTTask -Module Shmuelie.WinRT).HelpUri |
            Should -BeExactly 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.WinRT/ConvertTo-WinRTTask.html'
    }

    It 'ships MAML XML help for both cmdlets' {
        $waitHelp = Get-Help Shmuelie.WinRT\Wait-WinRTAsync
        $waitHelp.Synopsis | Should -Match 'Windows Runtime'
        $convHelp = Get-Help Shmuelie.WinRT\ConvertTo-WinRTTask
        $convHelp.Synopsis | Should -Match 'Task'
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

Describe 'Platform gating and Shmuelie.Windows co-existence' -Skip:(-not $IsWindows) {
    It 'fails closed with PlatformNotSupportedException on unsupported Windows builds' {
        $baseType = [Shmuelie.WinRT.Cmdlets.WinRTCommandBase]
        $field = $baseType.GetField('PlatformCheckOverride', [System.Reflection.BindingFlags]::Static -bor [System.Reflection.BindingFlags]::NonPublic)
        $op = [Shmuelie.WinRT.Tests.FakeAsyncOperation]::new()
        $op.CompleteResult('unreachable')
        try {
            $field.SetValue($null, [Func[bool]]{ $false })
            { Wait-WinRTAsync -InputObject $op } | Should -Throw '*Windows 10 (build 19041 or later)*'
        } finally {
            $field.SetValue($null, $null)
        }
    }

    It 'co-loads cleanly with Shmuelie.Windows in either import order' {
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
'OK'
"@
            $out = & pwsh -NoProfile -NonInteractive -Command $probe 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
            ($out | Select-Object -Last 1) | Should -Be 'OK'
        }
    }
}
