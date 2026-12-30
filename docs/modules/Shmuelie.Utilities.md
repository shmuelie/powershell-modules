---
title: Shmuelie.Utilities
description: General PowerShell developer utilities for Python tools, VS Code, terminal recovery, duration formatting, and session helpers.
description: General PowerShell developer utilities for Python tools, VS Code, terminal recovery, duration formatting, and session helpers.
---

# Shmuelie.Utilities

General developer utilities for PowerShell, .NET tools, Python packages, VS
Code, terminal recovery, and general developer workflows.

**Version:** 0.11.0 ·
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
- A bundled `UtilitiesCliPredictor.dll` and native tab completer provide
  PSReadLine fuzzy predictions and tab completion for OpenSSH (`ssh`, `scp`,
  `sftp`, `ssh-add`, `ssh-keygen`), `tar`, and `curl` using local read-only
  metadata with safe literal quoting and no `PowerShell.OnIdle` subscriptions.

## Interactive Capabilities Reference

- [Command Predictors (`VsCodePredictor` & `UtilitiesCliPredictor`)](Shmuelie.Utilities-predictors.md)
- [Argument Completers (OpenSSH, `tar`, `curl`, and VS Code parameters)](Shmuelie.Utilities-completers.md)
