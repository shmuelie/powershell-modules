# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

## [0.2.1] - 2026-12-27

### Added
- Wired canonical `HelpUri` and `Get-Help -Online` to published DocFX cmdlet reference pages across all exported commands. (#526)

## [0.2.0] - 2026-12-16

### Added
- Add bundled `NodePredictor.dll` PSReadLine command prediction with
  case-insensitive substring matching for `Set-NodeVersion`,
  `Uninstall-NodeVersion`, `Remove-NodeAlias`, and `Update-NpmPackage`
  argument value slots. Suggestions fail closed for unrelated parameter slots
  and non-literal expressions, single-quote scoped package names such as
  `@scope/pkg`, use background cache refresh with a 30-second TTL, and avoid
  `PowerShell.OnIdle` subscriptions.

### Changed
- Invalidate Node predictor caches after successful `Install-NodeVersion`,
  `Uninstall-NodeVersion`, `Set-NodeVersion`, `Set-NodeAlias`,
  `Remove-NodeAlias`, and `Update-NpmPackage` mutations.

## [0.1.5] - 2026-09-18

### Fixed
- Validate `Update-NpmPackage` registry names before native invocation, including
  local/global and property-bound pipeline input, so package-name data cannot
  execute shell commands through Windows `npm.cmd`. Preserve scoped names,
  global `@latest` updates, streaming, confirmation, and typed results.

## [0.1.4] - 2026-08-27

### Fixed
- `Update-AdoNpmToken` now cleans up its temporary directory and partially
  initialized `.npmrc` when ACL hardening, file creation, or initial writes
  fail before the credential provider runs.

## [0.1.3] - 2026-08-21

### Changed
- Fail fast with a clear Windows-only error when nvm-windows wrapper cmdlets are used on non-Windows platforms.

## [0.1.2] - 2026-08-20

### Added
- Add Pester coverage for `Update-AdoNpmToken` and exported nvm wrapper
  cmdlets.

### Fixed
- Preserve existing temporary file owners when hardening `Update-AdoNpmToken`
  scratch ACLs to avoid requiring elevated privileges.
- Gate `Get-NvmRoot -Path` with `SupportsShouldProcess` so `-WhatIf` and
  `-Confirm` are honored before changing the nvm root.
- Tolerate npm stdout warning lines before or after JSON when parsing
  `Get-NpmPackage` list and outdated results.

## [0.1.1] - 2026-08-14

### Security
- Harden `Update-AdoNpmToken` temporary `.npmrc` handling on Windows with
  owner-only ACLs and best-effort overwrite before deletion.

## [0.1.0] - 2026-08-05

### Added
- Initial `Shmuelie.Node`: Node.js and nvm-windows version management, npm
  package helpers, and `Update-AdoNpmToken` for an explicit Azure DevOps feed.
