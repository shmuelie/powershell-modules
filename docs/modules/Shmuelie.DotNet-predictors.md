---
title: Shmuelie.DotNet Command Predictor
description: Reference for DotNetToolPredictor, the compiled PSReadLine command predictor bundled with Shmuelie.DotNet.
---

# Shmuelie.DotNet Command Predictor

`Shmuelie.DotNet` bundles a compiled PSReadLine command predictor (`DotNetToolPredictor.dll`) that suggests installed global and local .NET tool package IDs for update and uninstall commands.

**Module:** [Shmuelie.DotNet](Shmuelie.DotNet.md) · **Assembly:** `bin/DotNetToolPredictor.dll` · **Source:** [`modules/Shmuelie.DotNet/Predictor/DotNetToolPredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.DotNet/Predictor/DotNetToolPredictor.cs)

## Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `DotNetTool` |
| Subsystem GUID | `5cce4c17-7d54-4f4f-a490-f64f5c6333bf` |
| Assembly | `bin/DotNetToolPredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine) |

## Targeted Commands and Parameter Slots

| Commands | Parameter / Slot | Scope Awareness |
|---|---|---|
| `Update-DotNetTool`, `Uninstall-DotNetTool` | `-Name` (and positional slot) | Selects **global** tools by default; switches to **local** manifest tools when `-Local` is present on the command line |

## Matching and Quoting Rules

- **Matching:** Case-insensitive substring matching over parsed AST command lines (skips lines with parse errors or unsupported redirections/pipelines). Recognizes PowerShell common parameters and `ShouldProcess` switches without losing the `-Name` slot.
- **Quoting:** Formats package IDs as safe PowerShell literal arguments.

## Data Sources, Caching, and Refresh

- **Data sources:** Read-only local discovery of installed global tools (`dotnet tool list --global`) and local tool manifests (`dotnet tool list --local` in the active filesystem directory). Performs no package-feed network calls.
- **Cache TTL:** Independent 30-second caches for global and per-directory local tool lists, refreshed asynchronously in the background.
- **Working directory & invalidation:** `Shmuelie.DotNet` updates `DotNetToolCommandPredictor.UpdateWorkingDirectory(...)` on filesystem location changes and calls `DotNetToolCommandPredictor.InvalidateCache()` after install, update, or uninstall mutations.
- **No `PowerShell.OnIdle`:** Never subscribes to `PowerShell.OnIdle`.

## Lifecycle

- Automatically registered on `Import-Module Shmuelie.DotNet` when `bin/DotNetToolPredictor.dll` is present and not already registered.
- Cleans up module-owned registration and location-change listeners on `Remove-Module Shmuelie.DotNet`.
