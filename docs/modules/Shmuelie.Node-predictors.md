---
title: Shmuelie.Node Command Predictor
description: Reference for NodePredictor, the compiled PSReadLine command predictor bundled with Shmuelie.Node.
---

# Shmuelie.Node Command Predictor

`Shmuelie.Node` bundles a compiled PSReadLine command predictor (`NodePredictor.dll`) that suggests installed Node.js versions, configured NVM aliases, and installed npm package names.

**Module:** [Shmuelie.Node](Shmuelie.Node.md) · **Assembly:** `bin/NodePredictor.dll` · **Source:** [`modules/Shmuelie.Node/Predictor/NodePredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Node/Predictor/NodePredictor.cs)

## Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `Node` |
| Subsystem GUID | `5e5e6f9c-d7f8-4de5-8fcb-09022ca95f69` |
| Assembly | `bin/NodePredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine; NVM suggestions apply where `nvm` is installed) |

## Targeted Commands and Parameter Slots

| Command | Target Parameter / Positional Slot | Suggested Values | Notes |
|---|---|---|---|
| `Set-NodeVersion` | `-Version` (pos 0) | Installed Node versions and aliases | Suppressed when `-Latest` switch is present |
| `Uninstall-NodeVersion` | `-Version` (pos 0) | Installed Node versions and aliases | — |
| `Remove-NodeAlias` | `-Name` (named only) | Configured Node aliases | — |
| `Update-NpmPackage` | `-Name` (pos 0) | Installed global/local npm package names | Respects `-Global` switch |

## Matching and Quoting Rules

- **Matching:** Case-insensitive substring matching over AST-validated single-command inputs; validates semantic version patterns (`v?\d+\.\d+\.\d+`) and alias names.
- **Quoting:** Formats values as safe PowerShell literal arguments (including scoped npm packages such as `@scope/pkg`).

## Data Sources, Caching, and Refresh

- **Local read-only sources:** Inspects local NVM installation metadata / installed version directories and local `npm` package lists. Fails silently when `nvm` or `npm` is unavailable and performs no remote registry queries.
- **Cache TTL:** 30-second in-memory cache refreshed asynchronously on background `Task.Run`.
- **Invalidation:** Mutating commands call `NodeCommandPredictor.InvalidateCache()` after version, alias, or package changes.
- **No `PowerShell.OnIdle`:** Never subscribes to `PowerShell.OnIdle`.

## Lifecycle

- Automatically registered on `Import-Module Shmuelie.Node` when `bin/NodePredictor.dll` is present and not already registered.
- Unregistered cleanly on `Remove-Module Shmuelie.Node` without disturbing caller-owned registrations.
