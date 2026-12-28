---
title: Shmuelie.Dsc Command Predictor
description: Reference for DscResourcePredictor, the compiled PSReadLine command predictor bundled with Shmuelie.Dsc.
---

# Shmuelie.Dsc Command Predictor

`Shmuelie.Dsc` bundles a compiled PSReadLine command predictor (`DscResourcePredictor.dll`) that suggests installed DSC v3 resource type names (`Owner/Resource`) for the `dsc` CLI wrapper cmdlets.

**Module:** [Shmuelie.Dsc](Shmuelie.Dsc.md) · **Assembly:** `bin/DscResourcePredictor.dll` · **Source:** [`modules/Shmuelie.Dsc/Predictor/DscResourcePredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Dsc/Predictor/DscResourcePredictor.cs)

## Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `DscResource` |
| Subsystem GUID | `578c9ac5-c4ff-4317-b66a-366c09abf073` |
| Assembly | `bin/DscResourcePredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine and `dsc` CLI) |

## Targeted Commands and Parameter Slots

| Command | Named Parameters | Positional Slot |
|---|---|---|
| `Find-DscResource` | `-Name`, `-Type` | Position 0 |
| `Get-DscResourceState` | `-Resource`, `-Type` | Position 0 |
| `Test-DscResourceState` | `-Resource`, `-Type` | Position 0 |
| `Set-DscResourceState` | `-Resource`, `-Type` | Position 0 |

## Matching and Quoting Rules

- **Matching:** Case-insensitive substring matching across discovered `Owner/Resource` type identifiers; active only for single-command pipelines without redirections.
- **Quoting:** Escapes suggestions as safe PowerShell literal arguments.

## Data Sources, Caching, and Refresh

- **Data source:** Invokes read-only local discovery via `dsc resource list --output-format json` in a background task, parsing each resource's `type` field. Performs no network calls or state mutations.
- **Cache TTL:** 60-second in-memory cache guarded by atomic compare-exchange so concurrent keystrokes never spawn overlapping `dsc` processes.
- **No `PowerShell.OnIdle`:** Never subscribes to `PowerShell.OnIdle`.

## Lifecycle

- Automatically registered on `Import-Module Shmuelie.Dsc` when `bin/DscResourcePredictor.dll` is present and not already registered.
- Automatically unregistered via `OnRemove` on `Remove-Module Shmuelie.Dsc`, preserving any caller-owned pre-registered predictor.
