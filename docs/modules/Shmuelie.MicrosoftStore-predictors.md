---
title: Shmuelie.MicrosoftStore Command Predictor
description: Reference for MicrosoftStorePredictor, the compiled PSReadLine command predictor bundled with Shmuelie.MicrosoftStore.
---

# Shmuelie.MicrosoftStore Command Predictor

`Shmuelie.MicrosoftStore` bundles a compiled [PSReadLine](https://learn.microsoft.com/powershell/module/psreadline/) command predictor (`MicrosoftStorePredictor.dll`) that provides Windows-only inline and list predictions for public `store` / `store.exe` subcommands, options, listing types, categories, and locally installed Store apps across both `Shmuelie.MicrosoftStore` cmdlets and native `store.exe` invocations.

**Module:** [Shmuelie.MicrosoftStore](Shmuelie.MicrosoftStore.md) · **Assembly:** `bin/MicrosoftStorePredictor.dll` · **Source:** [`modules/Shmuelie.MicrosoftStore/Predictor/MicrosoftStorePredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.MicrosoftStore/Predictor/MicrosoftStorePredictor.cs)

## Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `MicrosoftStore` |
| Subsystem GUID | `c3e7a914-6d28-4f1b-9a52-8e4c1b70d3f9` |
| Assembly | `bin/MicrosoftStorePredictor.dll` |
| Platform | Windows 10 / Windows 11 (PowerShell 7.4+ with PSReadLine) |

## Targeted Commands and Parameter Slots

| Commands | Parameter / Slot | Suggested Values |
|---|---|---|
| Native `store` / `store.exe` | Subcommand & option slots | Public retail `store.exe` subcommands (`search`, `show`, `similar`, `browse-apps`, `browse-games`, `addons`, `extension`, `protocol`, `publisher`, `app-categories`, `game-categories`, `installed`, `install`, `update`, `updates`) and subcommand options (`--category`, `--market`, `--language`, `--format`, `--filter`, `--sort`, `--apply`, etc.) |
| `Get-MicrosoftStoreApp`, native `store browse-apps` | `-ListingType` (positional), `-Category` / `--category` | App listing types (`top-free`, `top-paid`, `new-and-trending`, `most-popular`, `top-grossing`) and Store app categories |
| `Get-MicrosoftStoreGame`, native `store browse-games` | `-ListingType` (positional), `-Category` / `--category` | Game listing types (`top-free`, `top-paid`, `top-grossing`) and Store game categories |
| `Update-MicrosoftStoreApp`, `Get-MicrosoftStoreInstalledApp`, `Get-MicrosoftStoreUpdate`, native `store update` / `store installed --filter` / `store updates --filter` | `-Product` (positional), `-Filter` / `--filter` | Locally installed Microsoft Store app names cached from `store.exe installed --format jsonl` |

## Matching and Quoting Rules

- **Matching:** Case-insensitive substring matching against the current fragment; restricts activation to single-command pipelines without redirections.
- **Quoting:** Validates bare-word safety via PowerShell's AST parser and escapes values containing whitespace or PowerShell metacharacters as safe single-quoted literal arguments (`'` doubled to `''`).

## Data Sources, Caching, and Refresh

- **Zero import-time side effects:** No `store.exe` launches or network calls occur at `Import-Module` time.
- **Lazy local refresh:** On Windows, installed app names refresh lazily in the background (`store.exe installed --format jsonl`) with a 60-second TTL, 4-second process timeout, and atomic non-overlapping guard (`Interlocked.CompareExchange`). Listing types and baseline categories are served from local static metadata with zero network calls.
- **No `PowerShell.OnIdle`:** Never subscribes to `PowerShell.OnIdle` or mutates caller runspaces.
- **Fail-closed:** Non-Windows hosts, missing `store.exe`, timeouts, or malformed output return no suggestions without throwing.

## Lifecycle

- Automatically registered on Windows during `Import-Module Shmuelie.MicrosoftStore` when `bin/MicrosoftStorePredictor.dll` is present and subsystem GUID `c3e7a914-6d28-4f1b-9a52-8e4c1b70d3f9` is not already registered.
- Preserves any caller-owned pre-registered predictor instance.
- Unregisters and cleans up module-owned registration automatically via `OnRemove` on `Remove-Module Shmuelie.MicrosoftStore`, and fails closed when the predictor DLL is absent.
