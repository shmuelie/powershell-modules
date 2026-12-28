# Changelog

All notable changes to this module are documented here. Pending changes live
under [Unreleased]; versions change only when a release is cut.

## [Unreleased]

## [0.2.0] - 2026-12-28

### Added
- `Import-WinRTProjection` cmdlet to load the bundled Windows SDK WinRT
  projection (`Microsoft.Windows.SDK.NET.dll` / `WinRT.Runtime.dll`) into
  `AssemblyLoadContext.Default` (reusing already-loaded compatible assemblies
  for clean co-existence with `Shmuelie.Windows`) or load caller-supplied
  CsWinRT projection assemblies via an isolated `AssemblyLoadContext` that
  resolves sibling dependencies while preserving shared WinRT runtime type
  identity. (#532)
- `Get-WinRTType` cmdlet to discover and resolve projected WinRT `[type]`
  objects by wildcard name, namespace, or projection assembly name. (#532)

## [0.1.0] - 2026-12-27

### Added
- Initial `Shmuelie.WinRT` Windows-only PowerShell 7.4+ compiled cmdlet module
  with `Wait-WinRTAsync` and `ConvertTo-WinRTTask` supporting all four WinRT
  async interfaces (`IAsyncAction`, `IAsyncActionWithProgress<T>`,
  `IAsyncOperation<T>`, `IAsyncOperationWithProgress<T, U>`), pipeline-thread
  progress marshaling (`-ProgressActivity` / `-OnProgress`), `StopProcessing()`
  (`Ctrl+C`) and `-Timeout` / `-CancellationToken` propagation to
  `IAsyncInfo.Cancel()`, `HResult`-preserving `COMException` error unwrapping,
  and safe `IAsyncInfo.Close()` cleanup.
