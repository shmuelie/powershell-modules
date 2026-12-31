# Shmuelie.Windows

Windows-only developer utilities for installed applications, Windows Terminal,
Windows Performance Recorder, and Windows service host processes.

**Version:** 0.4.1

## Install

```powershell
Install-PSResource Shmuelie.Windows
Import-Module Shmuelie.Windows
```

## Commands

| Area | Commands |
|---|---|
| App Installer | `Get-AppInstallerApp`, `Update-AppInstallerApp` (compiled, Windows-only; non-forcing updates with explicit in-use errors; supports `ByName` and explicit `ByUri` requests; opt-in `-PassThru` per-item status output) |
| Inventory | `Get-InstalledApplications` (compiled binary cmdlet) |
| Services | `Get-ServiceProcess` (compiled binary cmdlet) |
| Virtual drives | `Get-SubstDrive`, `New-SubstDrive`, `Remove-SubstDrive` (compiled binary cmdlets) |
| Windows Terminal | `Get-WindowsTerminalSettings`, `Get-WindowsTerminalProfile` (plus bundled `WindowsTerminal` PSReadLine predictor for fuzzy `-Name` suggestions) |
| WPR profile aliases | `Get-WindowsPerformanceRecorderProfile`, `Register-WindowsPerformanceRecorderProfile`, `Unregister-WindowsPerformanceRecorderProfile` |
| Diagnostics | `Start-WindowsPerformanceRecorder`, `Stop-WindowsPerformanceRecorder` (supports registered profile aliases via `-PerformanceProfile`) |

AppInstallManager development is isolated in the repository-local
[Shmuelie.AppInstall.Experimental module](../../experimental/Shmuelie.AppInstall.Experimental/README.md).
It is not included in this module or published to the Gallery. Existing
`Get-AppInstallerApp` and `Update-AppInstallerApp` commands remain here.

## Windows Terminal profile predictor

When `bin\WindowsTerminalPredictor.dll` is present, importing
`Shmuelie.Windows` registers a `WindowsTerminal` PSReadLine command predictor
that suggests profile names for `Get-WindowsTerminalProfile -Name` (including
positional `-Name` input). Suggestions use case-insensitive substring matching
and PowerShell-safe literal quoting.

Profile names are read from local Windows Terminal configuration:

- `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json`
- `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json`

With `-IncludeFragments`, suggestions also include fragment profiles from:

- `%LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments`
- `%ProgramData%\Microsoft\Windows Terminal\Fragments`

The predictor refreshes in the background with a 30-second cache TTL and does
not subscribe to `PowerShell.OnIdle`.

## Native Windows CLI predictor and tab completion

When `bin\WindowsCliPredictor.dll` is present on Windows, importing
`Shmuelie.Windows` also registers the `WindowsCli` PSReadLine command predictor
and native argument completers (`Register-ArgumentCompleter -Native`) for:

- **`wsl` / `wsl.exe`**: subcommands, flags, `--list` sub-options,
  `--shell-type`, and installed distribution names discovered read-only from
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Lxss` (failing closed after
  `--` and `-e`/`--exec`).
- **`wt` / `wt.exe`**: subcommands and aliases (`new-tab`/`nt`,
  `split-pane`/`sp`, `focus-tab`/`ft`, `move-focus`/`mf`, `move-pane`/`mp`,
  `swap-pane`, `focus-pane`/`fp`), `;`-chained segments, profile names
  (`-p`/`--profile`), and color schemes (`--colorScheme`) from local Windows
  Terminal `settings.json` and fragment JSON files.
- **`sc.exe`** (strictly `sc.exe` — never bare `sc`, leaving PowerShell's
  `Set-Content` alias untouched): subcommands, read-only local Windows service
  names via `ServiceController`, `key= value` option syntax, and fail-closed
  handling for `\\server` remote targets and `password=`.
- **`net` / `net.exe`**: subcommands, local Windows service names for
  `start`/`stop`/`pause`/`continue`, `net help` subcommands, and subcommand `/`
  switches.
- **`taskkill` / `taskkill.exe`** and **`tasklist` / `tasklist.exe`**:
  switches, running local process image names (`/IM`) and PIDs (`/PID`), `/FO`
  output formats, safely single-quoted `/FI` filter expressions, and fail-closed
  handling for `/P` and remote `/S`.
- **`reg` / `reg.exe`**: subcommands, root hives, read-only local subkey and
  `/v` value-name discovery via `Microsoft.Win32.Registry` (never reading value
  data), `/t` value types, and fail-closed handling for `/d` and remote
  `\\machine\` paths.
- **`schtasks` / `schtasks.exe`**: verbs, read-only local scheduled task
  discovery (`%SystemRoot%\System32\Tasks`, zero subprocess spawn), `/FO`,
  `/SC`, and `/RL` values, and fail-closed handling for `/RP`, `/P`, and remote
  `/S`.
- **`netsh` / `netsh.exe`**: hierarchical contexts (`interface`, `wlan`,
  `advfirewall`, `http`, `winsock`, `winhttp`, `trace`), `key=` parameters, and
  local network adapter names via `NetworkInterface.GetAllNetworkInterfaces()`.
- **`robocopy` / `robocopy.exe`**: positional source/destination directories
  (stripping trailing backslashes to avoid quoting pitfalls), `/COPY:`/`/DCOPY:`
  flag values, and copy/selection/logging switches.
- **`icacls` / `icacls.exe`**: target paths, switches, well-known principals,
  integrity levels, and safely single-quoted permission/inheritance masks (such
  as `'BUILTIN\Users:(OI)(CI)RX'`).
- **`certutil` / `certutil.exe`**: verbs, `-hashfile <path> <algorithm>`,
  standard Windows certificate stores, `-urlcache` options, and fail-closed
  handling for `-p` passwords.
- **`dism` / `dism.exe`**: image targets (`/Online`, `/Image:`, mount verbs),
  servicing commands, and command-scoped sub-options (`/Cleanup-Image`,
  `/Enable-Feature`, `/Mount-Image`) without spawning `dism.exe`.

All handlers use non-blocking background cache refreshes where local discovery
is needed, safe PowerShell literal quoting, fail closed on non-Windows
platforms, and never subscribe to `PowerShell.OnIdle`.

## Windows Performance Recorder failures

`Start-WindowsPerformanceRecorder` and `Stop-WindowsPerformanceRecorder` report
sudo/WPR invocation failures and nonzero exit codes as PowerShell errors,
regardless of `$PSNativeCommandUseErrorActionPreference`. Use `-ErrorAction Stop`
with `try`/`catch` when automation must stop on failure. Errors identify the
operation and, when available, the native exit code and captured diagnostics.
Native output is returned only after a successful exit; failed stops do not
produce success output claiming a saved trace.

`Stop-WindowsPerformanceRecorder -File` requires a nonblank ETL output filename,
including with `-WhatIf`, as required by the
[WPR stop contract](https://learn.microsoft.com/windows-hardware/test/wpt/wpr-command-line-options#stop).
Profile and output paths containing spaces remain separate arguments.
Both commands retain `-WhatIf`/`-Confirm` and preserve the caller's preferences
and original `LASTEXITCODE` value (or its absence).

## Subst target paths

`New-SubstDrive -TargetPath` must resolve to exactly one existing FileSystem
directory. Wildcards remain supported when they match a single directory;
multiple matches produce a terminating `AmbiguousTargetPath` error instead of
mapping the first result. This validation also applies under `-WhatIf`, before
checking the drive letter's availability or requesting confirmation. Ambiguous
targets create no mapping and emit no success object. Missing targets, files,
and non-FileSystem providers remain invalid.

## Service process results

`Get-ServiceProcess` uses a process ID only when the same
`QueryServiceStatusEx` snapshot reports `Running`, `PausePending`, `Paused`,
or `ContinuePending`, the states for which Win32 guarantees PID validity.
`Stopped`, `StartPending`, `StopPending`, and unknown native states instead
produce the existing `ServiceProcessInfo` fallback: `ProcessId = 0`,
`Process = $null`, and an empty `ProcessName`. No process lookup is attempted
for those snapshots.

A single successfully resolved service still returns its `System.Diagnostics.Process`;
multiple matches still return per-service `ServiceProcessInfo` objects, including
services sharing a host. `-PerService` configuration and confirmation are unchanged.
The service status and process lookup are separate observations: this state check
is not an atomic snapshot or a guarantee that a process continues to own a service.
See the [Win32 PID-validity contract](https://learn.microsoft.com/windows/win32/api/winsvc/nf-winsvc-queryservicestatusex#remarks).

## App Installer request results

On all supported Windows builds (**19041 and later**), `Update-AppInstallerApp` passes the original
`.appinstaller` URI to
[`Windows.Management.Deployment.PackageManager.AddPackageByAppInstallerFileAsync`](https://learn.microsoft.com/uwp/api/windows.management.deployment.packagemanager.addpackagebyappinstallerfileasync)
with `AddPackageByAppInstallerOptions.None`.
Windows processes the original App Installer document, including its source,
update settings and dependencies; the command does not extract or replace it
with package/dependency download URIs.

This route has **no deferred-registration option**. The command does not force
applications to close or restart, retry a failed request through another route,
or promise registration at the next activation. In-use and other errors remain
explicit.

This corrects the 0.2.2 behavior: passing an App Installer URI to the generic
`AddPackageByUriAsync` API with `DeferRegistrationWhenPackagesAreInUse = true`
can fail immediately with `0x80070057` ("The parameter is incorrect").
Support for App Installer URIs does not establish support for that option
combination. The App Installer-specific route is selected before submission,
not used as a fallback after failure.

`Update-AppInstallerApp` still emits nothing by default. Opt in to typed
per-item request output when an orchestrator needs evidence:

```powershell
Get-AppInstallerApp | Update-AppInstallerApp -PassThru
```

A standalone `Update-AppInstallerApp` without `-Name` requests updates for all
discovered App Installer apps. An empty upstream pipeline selects nothing:
it performs no discovery, requests no updates, and emits no completion results.
Supplied names and pipeline identity properties reject null, empty, and
whitespace-only values instead of becoming an update-all request. Objects that
fail pipeline binding retain their PowerShell errors; with the default error
policy, other valid input records still select only their matching apps.

Each `Shmuelie.Windows.AppInstallerUpdateRequestResult` has `Name`,
`PackageFullName`, `PackageFamilyName`, `AppInstallerUri` (and alias `Uri`),
`Operation = UpdateCheck`, `Status`, `RequestCompleted`, and `Error`.
Completed requests emit `Status = Completed`, `RequestCompleted = true`, and
`Error = $null`; failed requests emit `Status = Failed`,
`RequestCompleted = false`, and the failure message in `Error` while writing a
non-terminating error record. These objects do **not** assert installation
success, an upgraded running application, an installed-version change, or that
registration was deferred, and include no resulting version. The same
request-only meaning applies to `Update-AllPackages -Provider AppInstaller`:
its `Updated` status retains the explicit installation/version-change disclaimer.
Earlier completed results remain visible if a later request fails.

Unmatched/disappeared registrations, missing URIs, `-WhatIf`, and declined
confirmation emit no completion result. `-WhatIf` still performs read-only
enumeration but never initiates an update check. Identity matching remains
exact and case-insensitive. `Name` accepts pipeline input by property name with
`PackageName`, `PackageFullName`, and `PackageFamilyName` aliases; when piping a
complete application object its `Name` property takes precedence. To select
one exact registration, pipe only its `PackageFullName` property:

```powershell
Get-AppInstallerApp | Select-Object PackageFullName | Update-AppInstallerApp -PassThru -WhatIf
```

For explicit URI-driven updates (without package discovery), use the `ByUri`
parameter set:

```powershell
'https://example.com/app.appinstaller' | Update-AppInstallerApp -PassThru
```

## Requirements

- PowerShell 7.4 or later.
- Windows. These commands report their platform requirements in command help.

The `Get-AppInstallerApp` and `Update-AppInstallerApp` cmdlets are compiled into
a separate Windows-targeted assembly (`Shmuelie.Windows.AppInstaller.dll`, built
for `net8.0-windows10.0.19041.0`) because they call the WinRT
`Windows.Management.Deployment.PackageManager` API in-process. That assembly is
loaded only on Windows, so those two cmdlets are unavailable on other platforms;
the rest of the module still imports everywhere PowerShell 7 runs.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
