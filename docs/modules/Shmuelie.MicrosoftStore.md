---
title: Shmuelie.MicrosoftStore
description: Windows PowerShell wrappers for Microsoft Store discovery, categories, installed apps, installation, and updates.
---

# Shmuelie.MicrosoftStore

Windows PowerShell 7.4+ wrappers for the public Microsoft Store CLI
(`store.exe`).

**Version:** 0.1.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.MicrosoftStore/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.MicrosoftStore/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.MicrosoftStore
Import-Module Shmuelie.MicrosoftStore
```

## Overview

Wraps the public retail `store.exe` discovery, category, and operations commands using
`--format jsonl` to return strongly typed `Shmuelie.MicrosoftStore.Product`,
`Shmuelie.MicrosoftStore.ProductDetail`, and `Shmuelie.MicrosoftStore.Category`
objects for pipeline composition.

Importing `Shmuelie.MicrosoftStore` performs no `store.exe` execution or network
calls. Commands fail closed on non-Windows hosts or Windows devices where
`store.exe` is unavailable.

## Installed apps and updates

| Cmdlet | Store command | Behavior |
|---|---|---|
| `Get-MicrosoftStoreInstalledApp` | `installed` | List installed apps as typed objects. |
| `Install-MicrosoftStoreApp` | `install` | Install by product ID or name after ShouldProcess approval. |
| `Get-MicrosoftStoreUpdate` | `updates` | Report updates without applying them. |
| `Update-MicrosoftStoreApp` | `update --apply true` | Apply an app update after ShouldProcess approval; `-CheckOnly` checks without applying. |

Installed-app and update lists accept `-Filter`, `-Sort name|publisher|date`,
and `-Reverse`. Installation accepts pipeline strings and discovery objects by
`ProductId`, `Id`, or `Name`. Updates prefer `UpdateId` before those properties.
List commands accept pipeline strings or objects with a `Name` property as filters.

```powershell
Get-MicrosoftStoreInstalledApp -Filter Microsoft -Sort name
Search-MicrosoftStore Spotify | Select-Object -First 1 | Install-MicrosoftStoreApp -WhatIf
Update-MicrosoftStoreApp Spotify -CheckOnly
Get-MicrosoftStoreUpdate | Update-MicrosoftStoreApp -Confirm
```

`Get-MicrosoftStoreUpdate` never passes `--apply`. Applying its results is a
separate, per-app confirmed operation. `-WhatIf` and declined `-Confirm`
prevent installation/update CLI execution; read-only commands earlier in a
pipeline still run. `-WhatIf` also suppresses a single-app `-CheckOnly` query.

Operation results have the `Shmuelie.MicrosoftStore.InstalledApp`,
`Shmuelie.MicrosoftStore.InstallResult`, or `Shmuelie.MicrosoftStore.Update`
type name. CLI data fields are preserved with initial-uppercase property names;
use `Format-List *` for all fields. Metadata, progress, and completion
envelopes are excluded from app output.

## Additional Reference

- [Command Predictor (`MicrosoftStorePredictor`)](Shmuelie.MicrosoftStore-predictors.md)
- [Argument Completers (`store.exe` CLI and parameters)](Shmuelie.MicrosoftStore-completers.md)
