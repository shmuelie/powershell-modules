---
title: Shmuelie.Copilot Command Predictor
description: Reference for CopilotPredictor, the compiled PSReadLine command predictor bundled with Shmuelie.Copilot.
---

# Shmuelie.Copilot Command Predictor

`Shmuelie.Copilot` bundles a compiled [PSReadLine](https://learn.microsoft.com/powershell/module/psreadline/) command predictor (`CopilotPredictor.dll`) that provides interactive inline and list predictions for Copilot CLI sessions, models, MCP servers, plugins, and marketplaces.

**Module:** [Shmuelie.Copilot](Shmuelie.Copilot.md) · **Assembly:** `bin/CopilotPredictor.dll` · **Source:** [`modules/Shmuelie.Copilot/Predictor/CopilotPredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Copilot/Predictor/CopilotPredictor.cs)

## Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `Copilot` |
| Subsystem GUID | `8e8d0d5f-3f5b-4ee7-8fa4-b3bc65857f52` |
| Assembly | `bin/CopilotPredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine) |

## Targeted Commands and Parameter Slots

| Commands | Parameter / Slot | Suggested Values |
|---|---|---|
| `Get-CopilotSession`, `Select-CopilotSession`, `Resume-CopilotSession`, `Remove-CopilotSession`, `Rename-CopilotSession`, `Merge-CopilotSession`, `Compress-CopilotSession`, `Repair-CopilotSessionEvents` | `-Id` | Local Copilot session IDs from `~/.copilot/session-state` |
| `Start-Copilot`, `Get-CopilotLaunchPlan` | `-ResumeSession` | Local Copilot session IDs |
| `Start-Copilot`, `Get-CopilotLaunchPlan` | `-Model` | Known Copilot model identifiers (`auto`, Claude, and GPT model slugs) plus configured/discovered local model names |
| `Start-Copilot`, `Get-CopilotLaunchPlan` | `-EnableMcpServer`, `-DisableMcpServer`, `Unregister-CopilotMcpServer` `-Name`, `Enable-CopilotMcpServer` `-Name`, `Disable-CopilotMcpServer` `-Name` | Configured MCP server names (supports comma-separated list slots on launch commands) |
| `Update-CopilotPlugin`, `Uninstall-CopilotPlugin` | `-Name` | Installed Copilot plugin names |
| `Unregister-CopilotMarketplace`, `Get-CopilotMarketplacePlugin` | `-Name` | Registered Copilot marketplace names |

## Matching and Quoting Rules

- **Matching:** Case-insensitive substring matching against the current value fragment at the cursor offset; restricts activation to single-command pipelines without redirections.
- **Quoting:** Escapes values containing whitespace or PowerShell metacharacters as safe single-quoted literal arguments (`'` doubled to `''`).
- **List parameters:** Preserves already-entered comma-separated MCP server names while predicting the active list item.

## Data Sources, Caching, and Refresh

- **Local read-only sources:** Reads local Copilot CLI metadata under the active Copilot home (`$env:COPILOT_HOME` / `~/.copilot`), including `session-state/`, MCP configuration, installed plugins, and registered marketplaces. Makes no network requests.
- **Cache TTL:** 30-second in-memory `MetadataSnapshot` refreshed asynchronously via `Task.Run` with atomic non-overlapping guard (`Interlocked.CompareExchange`).
- **Invalidation:** Mutating cmdlets call `CopilotCommandPredictor.InvalidateCache()` to clear stale entries immediately.
- **No `PowerShell.OnIdle`:** Never subscribes to `PowerShell.OnIdle` or mutates caller runspaces.

## Lifecycle

- Automatically registered on `Import-Module Shmuelie.Copilot` when `bin/CopilotPredictor.dll` is present and no `Copilot` predictor is already registered.
- Preserves any caller-owned pre-registered predictor instance.
- Unregisters and cleans up module-owned registration automatically via `OnRemove` on `Remove-Module Shmuelie.Copilot`.
