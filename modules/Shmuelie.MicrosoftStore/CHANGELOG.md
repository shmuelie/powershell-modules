# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

### Added
- Typed wrappers for `installed`, `install`, `update`, and `updates`:
  `Get-MicrosoftStoreInstalledApp`, `Install-MicrosoftStoreApp`,
  `Update-MicrosoftStoreApp`, and `Get-MicrosoftStoreUpdate`. Includes pipeline
  input, installed/update filtering and sorting, read-only update reporting,
  explicit single-app checks, and PowerShell `-WhatIf`/`-Confirm` protection
  for installation and per-app updates. (#548)
- Initial `Shmuelie.MicrosoftStore` module wrapping the 11 public `store.exe`
  discovery and category commands (`Search-MicrosoftStore`,
  `Get-MicrosoftStoreProduct`, `Find-MicrosoftStoreSimilarProduct`,
  `Get-MicrosoftStoreApp`, `Get-MicrosoftStoreGame`, `Get-MicrosoftStoreAddOn`,
  `Find-MicrosoftStoreExtensionApp`, `Find-MicrosoftStoreProtocolApp`,
  `Get-MicrosoftStorePublisherProduct`, `Get-MicrosoftStoreAppCategory`, and
  `Get-MicrosoftStoreGameCategory`) with `--format jsonl` parsing, Windows-only
  fail-closed CLI resolution, and zero exported aliases. (#547)
