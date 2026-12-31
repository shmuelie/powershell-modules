# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

## [0.5.0] - 2026-12-31

### Added
- Added named WPR profile alias management commands:
  `Get-WindowsPerformanceRecorderProfile`,
  `Register-WindowsPerformanceRecorderProfile`, and
  `Unregister-WindowsPerformanceRecorderProfile`. Aliases are stored in a
  user-editable JSON file (`SHMUELIE_WPR_PROFILES_PATH` override supported for
  deterministic tests and custom locations).
- `Update-AppInstallerApp` now supports a `ByUri` parameter set with explicit
  `-Uri` updates (pipeline by value/property name) and optional display `-Name`,
  without requiring package discovery.

### Changed
- `Start-WindowsPerformanceRecorder -PerformanceProfile` now resolves
  registered alias names to `.wprp` paths, validates missing alias target files
  with explicit errors, and exposes alias-name tab completion while preserving
  existing built-in profile name and direct-path behavior.
- `Update-AppInstallerApp -PassThru` now emits structured per-item results with
  `Status`, `RequestCompleted`, `Error`, and `Uri` (alias of
  `AppInstallerUri`) while keeping existing identity fields and operation name.
- Batch updates now isolate per-item failures as non-terminating errors so
  remaining requests continue (unless the caller opts into stopping behavior).

## [0.4.1] - 2026-12-27

### Added
- Added full MAML XML help for `Shmuelie.Windows.Cmdlets.dll` (5 cmdlets) and `Get-AppInstallerApp`, and wired canonical `HelpUri` / `Get-Help -Online` across all exported functions and compiled cmdlets. (#526)

## [0.4.0] - 2026-12-26

### Added
- Bundle `WindowsCliPredictor.dll` and native argument completers for `wsl`
  (`wsl`/`wsl.exe`) and `wt` (`wt`/`wt.exe`), providing PSReadLine substring
  prediction and context-aware tab completion using read-only local WSL
  Registry (`Lxss`) and Windows Terminal settings/fragment discovery with safe
  PowerShell literal quoting, non-Windows fail-closed gating, and no
  `PowerShell.OnIdle` subscriptions. (Fixes #502, #503.)
- Extend `WindowsCliPredictor.dll` and native tab completers to cover `sc.exe`
  (leaving PowerShell's `sc` alias for `Set-Content` untouched), `net`,
  `taskkill`, and `tasklist` using read-only local `ServiceController` and
  `Process` caches with fail-closed credential and remote-target handling.
  (Fixes #506, #508, #509, #514.)
- Extend `WindowsCliPredictor.dll` and native tab completers to cover `reg`,
  `schtasks` (zero-spawn local task discovery), and `netsh` (context hierarchy
  and local network adapter names) with fail-closed credential and remote-target
  handling. (Fixes #507, #511, #513.)
- Extend `WindowsCliPredictor.dll` and native tab completers to cover
  `robocopy`, `icacls`, `certutil`, and `dism` with safe PowerShell literal
  quoting (including `icacls` parentheses and `robocopy` trailing-backslash
  safety) and fail-closed password handling for `certutil -p`. (Fixes #504,
  #505, #510, #512.)

## [0.3.0] - 2026-12-16

### Added
- Added a bundled `WindowsTerminal` PSReadLine command predictor
  (`WindowsTerminalPredictor.dll`) that suggests
  `Get-WindowsTerminalProfile -Name` values using case-insensitive substring
  matching and PowerShell-safe literal quoting.
- Predictor profile discovery is read-only and mirrors module paths:
  `settings.json` under stable/preview Windows Terminal packages, plus optional
  fragment profile names from `%LOCALAPPDATA%` / `%ProgramData%` fragment trees
  when `-IncludeFragments` is present.

### Changed
- `Shmuelie.Windows` now imports and cleans up the bundled
  `WindowsTerminal` predictor only when this module owns that predictor
  registration.

## [0.2.3] - 2026-09-24

### Fixed
- `Update-AppInstallerApp` uses the non-forcing App Installer-specific request
  on every supported Windows build. This fixes 0.2.2's synchronous
  `0x80070057` failure when the generic URI API receives an App Installer URI
  with deferred registration enabled. Correct the deferral documentation:
  in-use errors remain explicit; no application is force-closed, no failed
  request is retried, and request-completion output remains unchanged. (#322)

## [0.2.2] - 2026-09-22

### Fixed
- `Update-AppInstallerApp` uses the original App Installer URI with deferred
  registration for in-use main/dependency packages on Windows build 22556+.
  Registration occurs at next activation without forcing applications to close
  or restart. Older supported builds keep the non-forcing legacy operation and
  explicit in-use errors; failed modern requests are not retried through it.
  Default void output and opt-in request-completion results remain unchanged,
  including the aggregate AppInstaller provider's request-only meaning. (#256)

## [0.2.1] - 2026-09-18

### Changed
- Extract unpublished AppInstallManager commands, help and formatting into a
  separate repository-local experimental module excluded from Windows builds,
  default tests and publication. Existing AppInstaller commands and projection
  dependencies remain in Windows; the AppInstallManager support hold is unchanged.

### Fixed
- WPR start/stop helpers now report invocation failures and nonzero native exit
  codes as PowerShell errors that honor `-ErrorAction Stop`, independently of
  native-error preferences. Failed operations emit no success output.
  Stop requires a nonblank `-File`; argument boundaries, confirmation, caller
  preferences and prior exit state are preserved.
- `New-SubstDrive` rejects ambiguous `-TargetPath` resolutions instead of mapping
  the first match. Targets must resolve to exactly one FileSystem directory,
  including under `-WhatIf`; single-match wildcards and confirmation behavior
  are unchanged.
- `Get-ServiceProcess` no longer resolves PIDs from stopped, start/stop-pending,
  or unknown native service states. Only the four Win32-guaranteed states use
  the PID from the same status snapshot; unavailable snapshots retain the
  existing zero-PID/null-process result instead of exposing an actionable
  process. Valid-state lookup, shared-host output, and configuration are unchanged.
- `Get-InstalledApplications` now dispatches all accepted `-Scope` casing
  variants consistently. Lowercase, uppercase, and mixed-case values query the
  same scopes as their canonical spellings instead of silently returning an
  empty inventory; elevation, preview, and hive cleanup behavior is unchanged.
- `Update-AppInstallerApp` no longer turns empty pipelines or failed identity
  binding into updates for every application. Null, empty, and whitespace-only
  identities are rejected. Standalone unfiltered calls retain update-all
  behavior, while valid selections, confirmation, and opt-in request-completion
  results are unchanged.
- Correct the all-profile Windows Terminal help example to include `-Name '*'`
  with `-IncludeFragments`, preserving the default current-profile selection. (#269)

## [0.2.0] - 2026-09-11

### Added
- Opt-in `Update-AppInstallerApp -PassThru` typed per-package update-check
  request completion. Default calls remain void, and unmatched, skipped, or
  failed requests never emit completion. Results do not claim installation
  success or version changes.

## [0.1.2] - 2026-08-27

### Fixed
- `Get-InstalledApplications -AllUsers`: after a successful `RegLoadKey`, the
  `RegUnLoadKey` cleanup in `finally` was gated behind a second `ShouldProcess`
  call, allowing a user to decline the unload and leave `HKU\temp` mounted.
  Unload is now unconditional once the load succeeds. `-WhatIf` is unaffected
  because the initial load is declined and `finally` is never entered.
  Closes #149.

## [0.1.1] - 2026-08-26

### Changed
- Converted `Get-InstalledApplications` from a script function into a compiled
  C# binary cmdlet (`Shmuelie.Windows.Cmdlets.dll`). It now enumerates the
  uninstall registry keys through `Microsoft.Win32.RegistryKey` and mounts
  offline user hives with the Win32 `RegLoadKey` / `RegUnLoadKey` APIs (instead
  of shelling out to `reg.exe`), guaranteeing each hive is unmounted even when a
  read fails. Public behavior — the `-Scope` values, emitted object shape, and
  `-WhatIf` preview of the mount/unmount operations — is unchanged.
- Converted `Get-ServiceProcess` from a script function into a compiled C#
  binary cmdlet (`Shmuelie.Windows.Cmdlets.dll`). The hosting process id and
  status are now resolved through the Win32 Service Control Manager APIs
  (`OpenSCManager` / `OpenService` / `QueryServiceStatusEx`), the binary command
  line through `QueryServiceConfig`, and `-PerService` reconfigures a service to
  its own process through `ChangeServiceConfig` instead of shelling out to
  `sc.exe`. Public behavior and output shape are unchanged.
- Converted `Get-SubstDrive`, `New-SubstDrive`, and `Remove-SubstDrive` from
  script functions into compiled C# binary cmdlets
  (`Shmuelie.Windows.Cmdlets.dll`) backed by the Win32 `DefineDosDevice` /
  `QueryDosDevice` APIs instead of shelling out to `subst.exe`. Public behavior
  is unchanged.
- Converted `Get-AppInstallerApp` and `Update-AppInstallerApp` from script
  functions into compiled C# binary cmdlets. They now read App Installer
  metadata and trigger updates through the in-process WinRT
  `Windows.Management.Deployment.PackageManager` API
  (`FindPackagesForUser` / `GetAppInstallerInfo` /
  `AddPackageByAppInstallerFileAsync`), removing the shell-out to Windows
  PowerShell 5.1. Because that API requires a Windows-targeted assembly
  (`Shmuelie.Windows.AppInstaller.dll`, `net8.0-windows10.0.19041.0`) that
  cannot load on Linux/macOS, these two cmdlets are now available only on
  Windows; the rest of the module still imports on any platform. The emitted
  object shape (`Shmuelie.Windows.AppInstallerApplication`) and the update
  matching / update-all / `-WhatIf` behavior are unchanged.

## [0.1.0] - 2026-08-25

### Added
- Added `Get-AppInstallerApp` and `Update-AppInstallerApp` for enumerating and triggering updates for apps installed from `.appinstaller` files.
- Added `Get-SubstDrive`, `New-SubstDrive`, and `Remove-SubstDrive` for
  managing Windows subst virtual drive mappings.
- Initial `Shmuelie.Windows` module containing the Windows-only
  `Get-InstalledApplications`, `Get-ServiceProcess`,
  `Get-WindowsTerminalSettings`, `Get-WindowsTerminalProfile`,
  `Start-WindowsPerformanceRecorder`, and `Stop-WindowsPerformanceRecorder`
  cmdlets moved from `Shmuelie.Utilities` with behavior unchanged.
