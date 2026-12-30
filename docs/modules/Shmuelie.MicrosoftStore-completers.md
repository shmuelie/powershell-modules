---
title: Shmuelie.MicrosoftStore Argument Completers
description: Parameter and Windows-only native store.exe CLI tab completion reference for Shmuelie.MicrosoftStore.
---

# Shmuelie.MicrosoftStore Argument Completers

`Shmuelie.MicrosoftStore` registers parameter argument completers for exported cmdlets and Windows-only native CLI tab completion for `store` and `store.exe` via `Register-ArgumentCompleter` in `Shmuelie.MicrosoftStore.psm1`.

**Module:** [Shmuelie.MicrosoftStore](Shmuelie.MicrosoftStore.md) · **Platform:** Windows 10 / Windows 11 (PowerShell 7.4+)

## Parameter Completers

| Commands | Parameter | Completed Values & Data Source |
|---|---|---|
| [Get-MicrosoftStoreApp](Shmuelie.MicrosoftStore/Get-MicrosoftStoreApp.md) | `-ListingType` | Ranked app listing types (`top-free`, `top-paid`, `new-and-trending`, `most-popular`, `top-grossing`) |
| [Get-MicrosoftStoreApp](Shmuelie.MicrosoftStore/Get-MicrosoftStoreApp.md) | `-Category` | Store app categories from cached `Get-MicrosoftStoreAppCategory` (scoped to bound `-Market`/`-Language`), safely single-quoted when containing spaces |
| [Get-MicrosoftStoreGame](Shmuelie.MicrosoftStore/Get-MicrosoftStoreGame.md) | `-ListingType` | Ranked game listing types (`top-free`, `top-paid`, `top-grossing`) |
| [Get-MicrosoftStoreGame](Shmuelie.MicrosoftStore/Get-MicrosoftStoreGame.md) | `-Category` | Store game categories from cached `Get-MicrosoftStoreGameCategory` (scoped to bound `-Market`/`-Language`), safely single-quoted when containing spaces |
| [Update-MicrosoftStoreApp](Shmuelie.MicrosoftStore/Update-MicrosoftStoreApp.md) | `-Product` | Locally installed Microsoft Store app names and product IDs from cached `Get-MicrosoftStoreInstalledApp` |
| [Get-MicrosoftStoreInstalledApp](Shmuelie.MicrosoftStore/Get-MicrosoftStoreInstalledApp.md), [Get-MicrosoftStoreUpdate](Shmuelie.MicrosoftStore/Get-MicrosoftStoreUpdate.md) | `-Filter` | Locally installed Microsoft Store app names and product IDs from cached `Get-MicrosoftStoreInstalledApp` |

## Native CLI Completers

| Native Command | Behavior |
|---|---|
| `store`, `store.exe` | Windows-only completer suggesting public retail subcommands (`search`, `show`, `similar`, `browse-apps`, `browse-games`, `addons`, `extension`, `protocol`, `publisher`, `app-categories`, `game-categories`, `installed`, `install`, `update`, `updates`), subcommand options (`--category`, `--market`, `--language`, `--format`, `--filter`, `--sort`, `--apply`, etc.), listing types, categories, and locally installed app names with safe PowerShell literal quoting |

## Behavior and Guarantees

- **Zero import-time side effects:** No `store.exe` launches or network calls execute during `Import-Module`; dynamic completion metadata is fetched lazily on Tab press and cached in memory for 60 seconds.
- **Safe quoting:** Candidates containing whitespace or PowerShell metacharacters are emitted as safely escaped single-quoted literals.
- **Fail-closed:** Non-Windows hosts, missing `store.exe`, or CLI errors return no completions instead of throwing interactive errors.
- See also [Shmuelie.MicrosoftStore Command Predictor](Shmuelie.MicrosoftStore-predictors.md) for inline PSReadLine predictions.
