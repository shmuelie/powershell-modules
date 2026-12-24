---
title: Shmuelie.Utilities
description: General PowerShell developer utilities for Python tools, VS Code, terminal recovery, duration formatting, and session helpers.
description: General PowerShell developer utilities for Python tools, VS Code, terminal recovery, duration formatting, and session helpers.
---

# Shmuelie.Utilities

General developer utilities for PowerShell, .NET tools, Python packages, VS
Code, terminal recovery, and general developer workflows.

**Version:** 0.8.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Utilities/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Utilities/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Utilities
Import-Module Shmuelie.Utilities
```

## Highlights

- Core helpers: `Test-IsElevated`, `Test-SshSession`, `Invoke-InLocation`, `Reset-TerminalModes`.
- Tool management for `pip`, `uv`, and VS Code extensions, plus legacy .NET tool
  entry points; `Shmuelie.DotNet` is the canonical owner of .NET tool management.
- A bundled `VsCodePredictor.dll` offers fuzzy profile/extension predictions for
  VS Code profile and extension commands without subscribing to `PowerShell.OnIdle`.
