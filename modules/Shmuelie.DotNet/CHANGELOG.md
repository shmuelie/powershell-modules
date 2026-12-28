# Changelog

All notable changes to this module are documented here.
Versions change only when a release is cut; pending work lives under [Unreleased].

## [Unreleased]

## [0.3.1] - 2026-12-27

### Added
- Wired canonical `HelpUri` and `Get-Help -Online` to published DocFX cmdlet reference pages across all exported commands. (#526)

## [0.3.0] - 2026-12-16

### Added

- Bundle `DotNetToolPredictor.dll` and register a `DotNetTool` PSReadLine
  command predictor for `Update-DotNetTool` and `Uninstall-DotNetTool` package
  argument slots. Suggestions use case-insensitive substring matching, safe
  literal quoting, local-scope awareness for `-Local`, and non-blocking cache
  refresh with explicit cache invalidation after successful install/update/uninstall.

## [0.2.2] - 2026-09-29

### Fixed

- Report native discovery and update failures from `Get-DotNetTool` and
  `Update-DotNetTool` as PowerShell errors, including exit status and diagnostics,
  independently of native-error preferences. Do not parse failed output or emit
  unchanged update results on failure; preserve successful shapes, streaming,
  confirmation, location behavior, and fresh exit codes for adapters. Do not
  install a tool when its prerequisite inventory check fails.

## [0.2.1] - 2026-09-18

### Fixed
- Align the private location helper with Utilities: reject non-container targets,
  stop before the callback on entry failure, and clean up only a successful entry.
  Preserve cleanup on callback errors and early downstream termination.

## [0.2.0] - 2026-09-10

### Added

- `Install-DotNetSdk` installs exact or channel-selected SDKs side by side using
  Microsoft's canonical installer, detects existing SDKs, validates available
  signatures, and cleans staging content on success and failure.
- Explicit process PATH integration on every platform and persistent user PATH
  integration on Windows, with independent `ShouldProcess` decisions and typed
  installation results reporting actual PATH changes. Neither is on by default.
- Preserve existing non-versioned hosts across SDK feature bands and runtime-only
  installs; verify the exact SDK's host/runtime compatibility before reporting
  success. Environment failures stop the command even under `Continue`.

## [0.1.0] - 2026-09-08

### Added

- Establish `Shmuelie.DotNet` as the canonical home for `Get-DotNetTool`,
  `Install-DotNetTool`, `Update-DotNetTool`, and `Uninstall-DotNetTool`, preserving
  existing parameters, pipeline binding, output types, and `ShouldProcess`.
- Extract the private location helper so discovery works without loading
  `Shmuelie.Utilities`; importing the module runs no external tools.
- Utilities forwards its four compatibility commands to this module lazily;
  removal of those entry points remains deferred until Utilities 1.0.
