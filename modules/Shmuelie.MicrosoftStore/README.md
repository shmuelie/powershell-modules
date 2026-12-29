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

## Highlights

- **Structured JSONL parsing:** Invokes public `store.exe` commands with
  `--format jsonl` and emits strongly typed `Shmuelie.MicrosoftStore.Product`,
  `Shmuelie.MicrosoftStore.ProductDetail`, and `Shmuelie.MicrosoftStore.Category`
  objects ready for pipeline composition.
- **Safe import, fail-closed runtime:** Importing `Shmuelie.MicrosoftStore`
  never launches `store.exe` or performs network calls. On non-Windows hosts or
  Windows systems without `store.exe`, commands fail closed with actionable
  diagnostics.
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
```

## Requirements

- Windows 10 or Windows 11 with PowerShell 7.4 or later.
- The public Microsoft Store CLI (`store.exe`) available on `PATH`.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
