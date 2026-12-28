---
title: Shmuelie.VisualStudio Argument Completers
description: Parameter tab completion reference for Shmuelie.VisualStudio commands.
---

# Shmuelie.VisualStudio Argument Completers

`Shmuelie.VisualStudio` provides dynamic version tab completion for `Start-DevShell`.

**Module:** [Shmuelie.VisualStudio](Shmuelie.VisualStudio.md) · **Platform:** Windows (PowerShell 7.4+)

## Parameter Completers

| Command | Parameter | Completed Values & Context Rules | Registration |
|---|---|---|---|
| [Start-DevShell](Shmuelie.VisualStudio/Start-DevShell.md) | `-Version` | Installed Visual Studio release years/versions discovered via `Get-InstalledVsVersion`, honoring a bound `-Channel` parameter (defaults to `Release`) and prefix-matched against the typed token | `Register-ArgumentCompleter` (`Shmuelie.VisualStudio.psm1`) and `[ArgumentCompleter(...)]` |

## Behavior and Guarantees

- **Read-only local discovery:** Queries installed Visual Studio instances locally without launching a developer shell or mutating environment variables.
- **Fail-closed:** Swallows discovery failures (such as missing `vswhere.exe` or non-Windows hosts) and returns an empty completion set instead of throwing during interactive typing.
