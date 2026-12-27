# Shmuelie.WinRT

Windows-only PowerShell 7.4+ helpers for safely awaiting and converting Windows
Runtime (WinRT) asynchronous APIs.

**Version:** 0.1.0

## Platform requirements

- **Windows 10 build 19041 or later** and **PowerShell 7.4+**.
- Importing or invoking cmdlets on non-Windows hosts or older Windows builds
  fails closed with `PlatformNotSupportedException`.
- Ships the same `net8.0-windows10.0.19041.0` CsWinRT projection binaries as
  `Shmuelie.Windows` so both modules load cleanly side by side in either order.

## Commands

| Command | Description |
|---|---|
| `Wait-WinRTAsync` | Safely awaits `IAsyncAction`, `IAsyncActionWithProgress<T>`, `IAsyncOperation<T>`, and `IAsyncOperationWithProgress<T, U>` with pipeline-thread progress marshaling, `Ctrl+C`/timeout cancellation, error unwrapping, and cleanup |
| `ConvertTo-WinRTTask` | Converts any of the four WinRT async interfaces into a standard .NET `Task` or `Task<TResult>` for composition (`Task.WhenAll`) and .NET interop |

## Examples

```powershell
# Await a WinRT IAsyncOperation<T> with a timeout
$result = $winrtOperation | Wait-WinRTAsync -Timeout ([timespan]::FromSeconds(30))

# Await a *WithProgress operation with safe pipeline-thread progress reporting
$result = $winrtOperation | Wait-WinRTAsync -ProgressActivity 'Running operation' -OnProgress {
    param($progress)
    Write-Verbose "Progress: $progress"
}

# Convert multiple WinRT async objects to .NET Tasks for concurrent composition
$tasks = $operations | ConvertTo-WinRTTask
[System.Threading.Tasks.Task]::WhenAll([System.Threading.Tasks.Task[]]$tasks).GetAwaiter().GetResult()
```
