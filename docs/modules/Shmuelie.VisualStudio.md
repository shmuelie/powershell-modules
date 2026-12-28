---
title: Shmuelie.VisualStudio
description: PowerShell cmdlets for Visual Studio discovery, MSBuild resolution, developer environment initialization, and nested dev shells.
---

# Shmuelie.VisualStudio

Visual Studio discovery, MSBuild resolution, and developer shell helpers for PowerShell.

**Version:** 0.4.1 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.VisualStudio/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.VisualStudio/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.VisualStudio
Import-Module Shmuelie.VisualStudio
```

## Highlights

- `Get-InstalledVsVersion` lists years with complete, launchable installations
  without a provider dependency. `-Channel Release` is the default;
  `-Channel Preview` lists only Preview installations.
- `Set-VS2017`, `Set-VS2019`, `Set-VS2022`, and `Set-VS2026` initialize the current
  session using Visual Studio's own tooling, without PSVSEnv. They retain x86
  defaults, support `-Architecture`/`-HostArchitecture` (`-Arch`/`-HostArch`),
  and honor `-WhatIf`/`-Confirm`. `-Channel Preview` explicitly selects Preview;
  an omitted channel honors `VSDEV_CHANNEL` when set, otherwise Release.
  Exact matches are reused; conflicting active toolsets fail rather than
  switching or stacking environments.
- `Resolve-MSBuild` resolves Visual Studio's real `MSBuild.exe` (not
  `dotnet msbuild`) using `vswhere`, including standalone Build Tools. Optional
  year/version-prefix and executable-architecture filters select the newest
  compatible release; the default architecture is native to the OS. Returns
  typed installation metadata or a path with `-PathOnly`, without running a
  build or changing `PATH`. Windows-only; module import remains cross-platform.
- `Start-DevShell` launches a nested `pwsh` inline with clean toolset state and
  the `VSDEV_VERSION`, `VSDEV_CHANNEL`, `VSDEV_ARCH`, and `VSDEV_HOSTARCH` handoff.
  It defaults to Release; `-Channel Preview` explicitly selects Preview without
  falling back to Release.
  Normal profiles run first, then the module initializes or reuses the exact
  requested environment. It retains amd64 defaults and the caller's filesystem
  directory without changing the parent environment. See the module README
  for profile migration examples.

## Interactive Capabilities Reference

- [Argument Completers](Shmuelie.VisualStudio-completers.md)
