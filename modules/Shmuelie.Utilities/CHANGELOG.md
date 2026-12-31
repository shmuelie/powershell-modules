# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

## [0.12.0] - 2026-12-31

### Added
- Added `-Left` and `-Right` parameter aliases to `Compare-PackageVersion` for `-ReferenceVersion` and `-DifferenceVersion`. (#572)
- `Update-InstalledPSResource` now supports opt-in `-ExpandedProgress` for detailed per-module progress, `-FailOnLookupError` for non-terminating lookup errors (`-ErrorAction Stop` compatible), and `-Prune` to safely remove older unlocked side-by-side version directories via rename-before-delete while preserving direct layouts and the newest installed version. (#570)

## [0.11.0] - 2026-12-29

### Added
- `Compare-PackageVersion` to compare dot-separated non-negative numeric package version strings of arbitrary segment length (including 5+ segment versions) with zero right-padding and fail-closed validation. (#541)

## [0.10.0] - 2026-12-28

### Fixed
- `New-GlobalConstant` (and transitively `New-PathVariable`) no longer applies `AllScope` by default, preventing case-insensitive local variable collisions inside functions while keeping the variable immutable in the global scope and readable from child scopes. (#538)

### Added
- Optional `-AllScope` switch on `New-GlobalConstant` and `New-PathVariable` for callers that explicitly want `AllScope` propagation. (#538)

## [0.9.1] - 2026-12-27

### Added
- Wired canonical `HelpUri` and `Get-Help -Online` to published DocFX cmdlet reference pages across all exported commands. (#526)

## [0.9.0] - 2026-12-26

### Added
- Bundle `UtilitiesCliPredictor.dll` and native argument completers for OpenSSH
  CLI tools (`ssh`, `scp`, `sftp`, `ssh-add`, and `ssh-keygen`, with or without
  `.exe`), providing PSReadLine substring prediction and context-aware tab
  completion from local read-only `~/.ssh/config` (with cycle-safe `Include`
  resolution), unhashed `~/.ssh/known_hosts`, and filename-only `~/.ssh` key
  discovery with safe PowerShell literal quoting and fail-closed passphrase and
  remote-path handling. (Fixes #495, #496, #497, #498, #499.)
- Add `tar` (`tar`/`tar.exe`) and `curl` (`curl`/`curl.exe`) PSReadLine
  prediction and native tab completion to `UtilitiesCliPredictor.dll`,
  supporting bundled and separated `tar` flags, prioritized archive/directory
  paths, `--format`, `curl` HTTP methods, quoted headers, `@file` payloads, and
  fail-closed credential flags (`-u`/`--user`/`--oauth2-bearer`). (Fixes #500,
  #501.)

## [0.8.0] - 2026-12-23

### Added
- `Test-SshSession` cross-platform cmdlet to detect inbound SSH sessions via
  non-whitespace `SSH_CONNECTION`, `SSH_CLIENT`, or `SSH_TTY` environment
  variables while ignoring `SSH_AUTH_SOCK`. (Fixes #487.)

## [0.7.0] - 2026-12-16

### Added
- `Update-InstalledPSResource` now accepts an optional `-Credential`
  (`[PSCredential]`) parameter forwarded to `Find-PSResource` and
  `Save-PSResource` for authenticated `PSResourceRepository` feeds; requires an
  explicit `-Repository` to prevent cross-repository credential leakage. (Fixes
  #459.)
- Bundle a compiled `VsCodePredictor.dll` PSReadLine command predictor that
  performs case-insensitive substring matching for VS Code profiles
  (`Start-VsCode`, `Start-VsCodeChat`) and extension IDs
  (`Uninstall-VsCodeExtension`, `Update-VsCodeExtension`), with AST-aware slot
  detection, safe literal quoting, and 30-second background cache refresh.

### Changed
- `Update-VsCodeExtension` now supports targeted extension updates via `-Id`
  (alias `-Name`) while preserving the existing bulk update behavior when no ID
  is supplied.

### Fixed
- VS Code extension mutations now invalidate the predictor cache after successful
  install, uninstall, or update operations.

## [0.6.2] - 2026-09-29

### Fixed
- The lazy `Get-DotNetTool` and `Update-DotNetTool` compatibility commands inherit
  canonical native-failure reporting from Shmuelie.DotNet, preserving errors and
  `-ErrorAction Stop` without duplicate confirmation.

## [0.6.1] - 2026-09-18

### Fixed
- Reject non-container `Invoke-InLocation` targets and stop before invoking the
  callback if location entry fails, even under `Continue`. Pair cleanup only with
  successful entry while preserving streaming output, callback-error cleanup,
  and early downstream termination.
- Recover readable manifest prerelease labels before treating numeric module
  directories as stable when XML version metadata is missing or unreadable.
  Preserve recoverable XML versions, repository provenance, and dynamic-manifest
  fallback, so stable promotion and newer prereleases also report correctly
  through the package-management adapter.

## [0.6.0] - 2026-09-10

### Added
- `Update-VsCodeExtension -Profile` updates extensions in a named profile while
  preserving bulk CLI behavior, argument safety, and `ShouldProcess`.

## [0.5.0] - 2026-09-08

### Changed
- Replace the four .NET tool implementations with lazy forwarding wrappers to
  `Shmuelie.DotNet`, preserving command contracts, streaming, errors, and
  `ShouldProcess`. Install `Shmuelie.DotNet` explicitly to use these wrappers;
  other Utilities commands require no new dependency. Help directs new scripts
  to the canonical module. Wrapper removal remains deferred until Utilities 1.0.

## [0.4.1] - 2026-09-08

### Fixed
- `Update-InstalledPSResource` preserves full prerelease versions from saved
  metadata in versioned and direct module layouts, queries prereleases only for
  installed prereleases, compares labels semantically (including numeric
  identifiers and promotion to stable), and saves the exact selected version.
  Stable installations remain on stable releases; inheriting an older version's
  repository provenance does not inherit its prerelease state.

## [0.4.0] - 2026-08-31

### Added
- `Update-InstalledPSResource` now honors each installed module's repository
  provenance from `PSGetModuleInfo.xml`, resolves source-only provenance against
  registered repositories, and supports wildcard `-Name` / `-Exclude` filters.
  An explicitly bound `-Repository` overrides recorded metadata; modules without
  provenance continue to fall back to PSGallery, while modules with recorded but
  unresolvable source provenance are skipped to avoid cross-feed substitution.
  Versioned layouts use their directory version first so dynamic manifests remain
  discoverable, and a newer metadata-less version inherits older recorded provenance.

## [0.3.1] - 2026-08-27

### Fixed
- `Update-InstalledPSResource` now updates modules deployed with `Save-PSResource`
  to a custom path. The previous implementation called `Update-PSResource` (which
  only recognises `Install-PSResource`-tracked modules in standard scopes and
  ignores `$env:PSModulePath`), causing every custom-path module to error with
  "No installed packages". The cmdlet now discovers the highest installed version
  from the on-disk layout, queries the repository with `Find-PSResource`, and
  saves a newer version alongside the existing ones via `Save-PSResource -Path`.
  An optional `-Repository` parameter (default `PSGallery`) has been added; `-WhatIf`
  still reports modules that would be updated without saving anything.

## [0.3.0] - 2026-08-25

### Added
- `Update-InstalledPSResource` updates PowerShell resources discovered under a
  caller-supplied module path without touching modules outside that path.

### Changed
- Breaking: `Get-InstalledApplications`, `Get-ServiceProcess`, `Get-WindowsTerminalSettings`, `Get-WindowsTerminalProfile`, `Start-WindowsPerformanceRecorder`, and `Stop-WindowsPerformanceRecorder` moved to the new `Shmuelie.Windows` module; import `Shmuelie.Windows` to keep using them.

## [0.2.3] - 2026-08-21

### Changed
- Windows-only utilities now fail fast with clear terminating errors on
  non-Windows platforms before touching registry, Windows Terminal, or WPR state.

## [0.2.2] - 2026-08-20

### Fixed
- Harden `Get-PipPackages` and `Get-UvPackages` JSON parsing to tolerate stray
  warning lines emitted before or after the tool's JSON payload.
- `Get-InstalledApplications -Scope AllUsers` now honors `-WhatIf` for offline
  user hive load/unload operations, checks `REG LOAD`/`REG UNLOAD` exit codes,
  and attempts unload cleanup even when registry reads fail.

## [0.2.1] - 2026-08-14

### Security
- Validate VS Code CLI wrapper arguments before forwarding names, IDs, and path
  values to the `code` shim, and pass open paths after an option separator.

## [0.2.0] - 2026-08-12

### Added
- `Format-Duration` — format a `TimeSpan` as a compact duration string that
  scales with length (`H:MM:SS.mmm`, `M:SS.mmm`, or `<seconds> seconds`), with no
  trailing label so it can be embedded in a sentence (e.g. a prompt's command-time
  line).

## [0.1.0] - 2026-08-05

### Added
- Initial `Shmuelie.Utilities`: general developer utilities for PowerShell, .NET
  tools, Python packages, VS Code, Windows Terminal, Windows services, installed
  applications, and WPR tracing.
