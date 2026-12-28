# Changelog

All notable changes to this module are documented here. Pending changes live
under [Unreleased]; versions change only when a release is cut.

## [Unreleased]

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
