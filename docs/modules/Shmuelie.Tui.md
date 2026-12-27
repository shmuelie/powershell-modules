---
title: Shmuelie.Tui
description: Cross-platform zero-dependency VT/ANSI interactive filterable TUI selector for PowerShell 7.4+.
---

# Shmuelie.Tui

Cross-platform, zero-dependency interactive VT/ANSI terminal selector for
PowerShell 7.4+ on Windows, Linux, and macOS.

**Version:** 0.1.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Tui/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Tui/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Tui
Import-Module Shmuelie.Tui
```

## Highlights

- `Select-TuiItem` provides live substring/fuzzy filtering, full keyboard
  navigation (`Up`/`Down`, `PageUp`/`PageDown`, `Home`/`End`), multi-select
  (`-MultiSelect`), responsive preview layouts (`Wide`, `Medium`, `Compact`),
  `F1` full-details overlay, custom actions, and explicit cancellation with no
  accidental default selection.
- Always returns a typed `Shmuelie.Tui.TuiSelectionResult` (`Item`, `Action`,
  or `Cancelled`) preserving exact original PowerShell object references.
- Sanitizes terminal escape sequences and control characters from untrusted
  labels and previews, measures grapheme-cluster and East Asian/emoji widths,
  honors `NO_COLOR`, restores terminal state cleanly on exit or error, and
  fails closed in non-interactive hosts.
- Self-contained `net8.0` assembly with zero external binaries or third-party
  UI framework dependencies.
