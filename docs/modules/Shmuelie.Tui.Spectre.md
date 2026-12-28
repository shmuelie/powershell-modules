---
title: Shmuelie.Tui.Spectre
description: Cross-platform PowerShell 7.4+ cmdlets exposing Spectre.Console rich markup, composable widgets, progress/status/live displays, and interactive prompts.
---

# Shmuelie.Tui.Spectre

Cross-platform compiled PowerShell 7.4+ cmdlets exposing
[`Spectre.Console`](https://spectreconsole.net/) rich terminal formatting,
composable widgets, progress/status/live displays, and interactive prompts on
Windows, Linux, and macOS.

**Version:** 0.1.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Tui.Spectre/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Tui.Spectre/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Tui.Spectre
Import-Module Shmuelie.Tui.Spectre
```

## Highlights

- **Isolated `Spectre.Console` hosting:** Stages `Spectre.Console.dll` and
  `Spectre.Console.Ansi.dll` under `bin/lib/` inside a dedicated
  `AssemblyLoadContext` so bundled dependencies never conflict with other
  modules or pollute `AssemblyLoadContext.Default`.
- **Markup & formatted output:** `Write-SpectreMarkup`, `Write-SpectreHost`,
  `ConvertTo-SpectreEscapedMarkup` (markup escaping + VT sanitization),
  `Write-SpectreException`, and `Get-SpectreCapabilities` (`NO_COLOR` and
  terminal capability inspection).
- **Composable widgets & layouts:** `New-SpectreTable`, `New-SpectrePanel`,
  `New-SpectreRule`, `New-SpectreTree`, `New-SpectreBarChart`,
  `New-SpectreBreakdownChart`, `New-SpectreGrid`, `New-SpectreColumns`,
  `New-SpectreRows`, `New-SpectreFigletText`, `New-SpectreCalendar`, and
  `New-SpectreTextPath` emit composable `SpectreRenderable` objects that nest
  cleanly and pipe to `Write-SpectreHost`.
- **Runspace-safe progress, status & live displays:** `Invoke-SpectreStatus`,
  `Invoke-SpectreProgress`, and `Invoke-SpectreLive` execute PowerShell
  scriptblocks on the active pipeline thread with `StopProcessing()`
  cancellation and guaranteed terminal cursor restoration.
- **Fail-closed interactive prompts:** `Read-SpectreText` (including `-Secret`
  and validation), `Read-SpectreConfirm`, `Read-SpectreSelection`, and
  `Read-SpectreMultiSelection` preserve exact PowerShell object references and
  fail closed in non-interactive hosts without replacing `ShouldProcess`.
