---
title: Shmuelie.DevTunnel Command Predictor
description: Reference for DevTunnelPredictor, the compiled PSReadLine command predictor bundled with Shmuelie.DevTunnel.
---

# Shmuelie.DevTunnel Command Predictor

`Shmuelie.DevTunnel` bundles a compiled PSReadLine command predictor (`DevTunnelPredictor.dll`) that suggests existing Microsoft Dev Tunnel IDs across tunnel, port, access, and token commands.

**Module:** [Shmuelie.DevTunnel](Shmuelie.DevTunnel.md) · **Assembly:** `bin/DevTunnelPredictor.dll` · **Source:** [`modules/Shmuelie.DevTunnel/Predictor/DevTunnelPredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.DevTunnel/Predictor/DevTunnelPredictor.cs)

## Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `DevTunnel` |
| Subsystem GUID | `5e5ac5c3-2b41-4f4a-af0d-76dc7a6dd7be` |
| Assembly | `bin/DevTunnelPredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine) |

## Targeted Commands and Parameter Slots

| Command | Positional TunnelId | `-TunnelId` | `-Id` Alias |
|---|---|---|---|
| `Start-DevTunnel` | Yes | Yes | No |
| `Connect-DevTunnel` | Yes | Yes | No |
| `Set-DevTunnel` | Yes | Yes | Yes |
| `Remove-DevTunnel` | No | Yes | Yes |
| `Get-DevTunnel` | No | Yes | Yes |
| `Get-DevTunnelPort`, `New-DevTunnelPort`, `Set-DevTunnelPort`, `Remove-DevTunnelPort` | Yes | Yes | Yes |
| `Get-DevTunnelAccess`, `Remove-DevTunnelAccess`, `Reset-DevTunnelAccess` | Yes | Yes | Yes |
| `Add-DevTunnelAccess` | No | Yes | Yes |
| `New-DevTunnelToken` | Yes | Yes | Yes |

## Matching and Quoting Rules

- **Matching:** Case-insensitive substring matching against cached tunnel IDs; skips suggestions while typing a switch/parameter prefix starting with `-`.
- **Quoting:** Formats suggestions with safe PowerShell literal quoting so special characters cannot be evaluated as expressions.

## Data Sources, Caching, and Refresh

- **Data source:** Queries the local `devtunnel` CLI (`devtunnel list --json`) asynchronously with a bounded 5-second command timeout; never runs during module import or triggers interactive login prompts.
- **Cache TTL:** 120-second in-memory cache refreshed lazily on background `Task.Run` when expired.
- **Invalidation:** Tunnel creation/removal cmdlets call `DevTunnelCommandPredictor.InvalidateCache()`.
- **No `PowerShell.OnIdle`:** Uses only background TTL refresh without hooking `PowerShell.OnIdle`.

## Lifecycle

- Automatically registered on `Import-Module Shmuelie.DevTunnel` if `bin/DevTunnelPredictor.dll` exists and `5e5ac5c3-2b41-4f4a-af0d-76dc7a6dd7be` is not already registered.
- Removed cleanly on `Remove-Module Shmuelie.DevTunnel` without disturbing pre-existing caller-owned registrations.
