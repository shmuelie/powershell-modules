---
title: Shmuelie.WinRT
description: Windows-only PowerShell 7.4+ cmdlets for safely awaiting and converting Windows Runtime (WinRT) asynchronous APIs.
---

# Shmuelie.WinRT

Windows-only PowerShell 7.4+ helpers for calling and awaiting Windows Runtime
(WinRT) asynchronous APIs safely from scripts.

**Version:** 0.1.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.WinRT/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.WinRT/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.WinRT
Import-Module Shmuelie.WinRT
```

## Highlights

- `Import-WinRTProjection` loads the bundled Windows SDK projection
  (`Microsoft.Windows.SDK.NET.dll` / `WinRT.Runtime.dll`) cleanly into
  `AssemblyLoadContext.Default` (reusing assemblies already loaded by
  `Shmuelie.Windows`) or loads caller-supplied CsWinRT projection assemblies in
  an isolated `AssemblyLoadContext` while preserving shared WinRT runtime type
  identity.
- `Get-WinRTType` discovers and resolves projected WinRT `[type]` objects by
  name, namespace, or projection assembly without manual reflection.
- `Wait-WinRTAsync` awaits `IAsyncAction`, `IAsyncActionWithProgress<T>`,
  `IAsyncOperation<T>`, and `IAsyncOperationWithProgress<T, U>` without manual
  generic reflection, returning typed results for operations and nothing for
  actions.
- Marshals `*WithProgress` notifications safely onto the PowerShell pipeline
  thread for `-ProgressActivity` (`Write-Progress`) and `-OnProgress`
  scriptblock callbacks.
- Propagates `Ctrl+C` (`StopProcessing()`), `-Timeout`, and
  `-CancellationToken` to `IAsyncInfo.Cancel()`, unwraps `COMException` /
  `AggregateException` errors while preserving `HResult` details, and calls
  `IAsyncInfo.Close()` on completion unless `-NoClose` is specified.
- `ConvertTo-WinRTTask` bridges WinRT async objects into standard .NET `Task`
  and `Task<TResult>` instances for concurrent composition (`Task.WhenAll`).
- Windows 10 build 19041+ only; fails closed on non-Windows hosts and loads
  cleanly alongside `Shmuelie.Windows`.
