---
title: Shmuelie.Windows
description: Windows-only PowerShell utilities for installed applications, AppInstaller MSIX apps, Windows Terminal, WPR traces, and services.
description: Windows-only PowerShell utilities for installed applications, AppInstaller MSIX apps, Windows Terminal, WPR traces, and services.
---

# Shmuelie.Windows

Windows-only developer utilities for installed applications, Windows Terminal,
Windows Performance Recorder, and service host processes.

**Version:** 0.4.1 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Windows/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Windows/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Windows
Import-Module Shmuelie.Windows
```

## Highlights

- `Get-InstalledApplications` queries Windows uninstall registry state.
- `Get-ServiceProcess` resolves a Windows service to its hosting process.
- `Get-AppInstallerApp` and `Update-AppInstallerApp` provide existing
  AppInstaller-managed application discovery and update-check requests.
- `Get-WindowsTerminalSettings` and `Get-WindowsTerminalProfile` inspect Windows Terminal configuration.
- `Get-WindowsPerformanceRecorderProfile`,
  `Register-WindowsPerformanceRecorderProfile`, and
  `Unregister-WindowsPerformanceRecorderProfile` manage named `.wprp` profile
  aliases in user JSON configuration (`SHMUELIE_WPR_PROFILES_PATH` override supported).
- Bundled `WindowsTerminalPredictor.dll` adds a `WindowsTerminal` PSReadLine
  predictor for fuzzy `Get-WindowsTerminalProfile -Name` suggestions, with
  optional fragment profile discovery when `-IncludeFragments` is present.
- Bundled `WindowsCliPredictor.dll` and native tab completers add PSReadLine
  fuzzy prediction and tab completion for `wsl`, `wt`, `sc.exe`, `net`,
  `taskkill`, `tasklist`, `reg`, `schtasks`, `netsh`, `robocopy`, `icacls`,
  `certutil`, and `dism` using read-only local Windows metadata without
  subscribing to `PowerShell.OnIdle`.
- `Start-WindowsPerformanceRecorder` and `Stop-WindowsPerformanceRecorder` wrap WPR tracing.
- `Start-WindowsPerformanceRecorder -PerformanceProfile` resolves registered
  alias names to `.wprp` paths before invoking WPR.

## Interactive Capabilities Reference

- [Command Predictors (`WindowsTerminalPredictor` & `WindowsCliPredictor`)](Shmuelie.Windows-predictors.md)
- [Argument Completers (13 native Windows CLIs)](Shmuelie.Windows-completers.md)

## Experimental `AppInstallManager` boundary

AppInstallManager is separate from these AppInstaller commands. Its five
unpublished commands live in the repository-local
[`Shmuelie.AppInstall.Experimental`](https://github.com/shmuelie/powershell-modules/tree/main/experimental/Shmuelie.AppInstall.Experimental)
module, outside the supported module catalog. Windows neither loads nor packages
that implementation. See [the experimental contract](../appinstall.md) for the
unchanged private-capability restriction and #233 release hold.
