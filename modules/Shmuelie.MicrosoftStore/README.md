# Shmuelie.MicrosoftStore

Windows PowerShell 7.4+ wrappers for the public Microsoft Store CLI
(`store.exe`) shipped with the Microsoft Store on Windows 10 and Windows 11.

**Version:** 0.1.0

## Install

```powershell
Install-PSResource Shmuelie.MicrosoftStore
Import-Module Shmuelie.MicrosoftStore
```

## Commands

| Area | Commands |
|---|---|
| Discovery | `Search-MicrosoftStore`, `Get-MicrosoftStoreProduct`, `Find-MicrosoftStoreSimilarProduct`, `Get-MicrosoftStoreApp`, `Get-MicrosoftStoreGame`, `Get-MicrosoftStoreAddOn`, `Find-MicrosoftStoreExtensionApp`, `Find-MicrosoftStoreProtocolApp`, `Get-MicrosoftStorePublisherProduct` |
| Categories | `Get-MicrosoftStoreAppCategory`, `Get-MicrosoftStoreGameCategory` |
| Operations | `Get-MicrosoftStoreInstalledApp`, `Install-MicrosoftStoreApp`, `Update-MicrosoftStoreApp`, `Get-MicrosoftStoreUpdate` |

## Highlights

- **Structured JSONL parsing:** Invokes public `store.exe` commands with
  `--format jsonl` and emits strongly typed `Shmuelie.MicrosoftStore.Product`,
  `Shmuelie.MicrosoftStore.ProductDetail`, and `Shmuelie.MicrosoftStore.Category`
  objects ready for pipeline composition.
- **Safe import, fail-closed runtime:** Importing `Shmuelie.MicrosoftStore`
  never launches `store.exe` or performs network calls. On non-Windows hosts or
  Windows systems without `store.exe`, commands fail closed with actionable
  diagnostics.
- **Explicit changes:** Installation and updates honor `-WhatIf` and `-Confirm`.
  `Get-MicrosoftStoreUpdate` only reports updates; pipe results to
  `Update-MicrosoftStoreApp` to apply them with per-app confirmation.
- **Interactive completion & PSReadLine prediction:** Registers parameter
  completers (`-Category`, `-ListingType`, `-Product`, `-Filter`), Windows-only
  native `store` / `store.exe` CLI tab completion, and a bundled compiled
  PSReadLine predictor (`bin/MicrosoftStorePredictor.dll`) with safe literal
  quoting, lazy local caching, and clean lifecycle ownership.
- **Input safety & zero aliases:** Arguments are validated and passed via
  `ProcessStartInfo.ArgumentList` (native `.exe` only, no shell interpolation),
  and `AliasesToExport` is empty.

## Examples

```powershell
Search-MicrosoftStore 'Visual Studio Code' -Type apps -Market US
Get-MicrosoftStoreProduct 9NCBCSZSJRSB
Get-MicrosoftStoreApp -ListingType top-free -Category 'Developer tools'
Get-MicrosoftStoreGame -ListingType top-free -OnlyGamePass
Find-MicrosoftStoreExtensionApp pdf
Find-MicrosoftStoreProtocolApp mailto
Get-MicrosoftStoreAppCategory
Get-MicrosoftStoreInstalledApp -Filter Microsoft -Sort date
Install-MicrosoftStoreApp -Product 9NCBCSZSJRSB -WhatIf
Update-MicrosoftStoreApp -Product Spotify -CheckOnly
Get-MicrosoftStoreUpdate | Update-MicrosoftStoreApp -Confirm
```

## Operations and output

`Get-MicrosoftStoreInstalledApp` wraps `installed`; `Get-MicrosoftStoreUpdate`
wraps `updates` without `--apply`. Both accept `-Filter` (name or publisher),
`-Sort name|publisher|date`, and `-Reverse`, as well as pipeline strings or
objects with `Name` properties for filtering.

`Install-MicrosoftStoreApp` accepts product IDs or names and discovery results
by `ProductId`, `Id`, or `Name`. `Update-MicrosoftStoreApp` applies updates by
default (`update --apply true`), preferring pipeline `UpdateId` over `ProductId`,
`Id`, or `Name`. Use `-CheckOnly` to check a single app without applying updates.
`-WhatIf` suppresses CLI execution for installation and update commands,
including `-CheckOnly`; declined mutation confirmation also never launches
`store.exe`. A preceding discovery or update-list command in a pipeline still
performs its read-only query.

Operation results have the `Shmuelie.MicrosoftStore.InstalledApp`,
`Shmuelie.MicrosoftStore.InstallResult`, or `Shmuelie.MicrosoftStore.Update`
type name. CLI data fields are preserved with initial-uppercase property names,
including operation-specific fields; metadata, progress, and completion
envelopes are not emitted as app objects. Use `Format-List *` to inspect all
returned fields.

## Requirements

- Windows 10 or Windows 11 with PowerShell 7.4 or later.
- The public Microsoft Store CLI (`store.exe`) available on `PATH`.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
