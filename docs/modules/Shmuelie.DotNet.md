---
title: Shmuelie.DotNet
description: Cross-platform PowerShell cmdlets for user-local .NET SDK installation and canonical .NET global tool management.
description: Cross-platform PowerShell cmdlets for user-local .NET SDK installation and canonical .NET global tool management.
---

# Shmuelie.DotNet

User-local .NET SDK installation and canonical tool management for Windows,
Linux, and macOS.

**Version:** 0.3.1 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.DotNet/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.DotNet/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.DotNet
Import-Module Shmuelie.DotNet
```

## Highlights

- `Install-DotNetSdk` installs exact or channel/quality-selected SDKs side by side,
  skips existing matches, and returns typed results. PATH changes are opt-in:
  process-only everywhere, or persistent user plus process on Windows.
- SDK installers use canonical Microsoft URLs, available signature validation,
  isolated staging cleanup, and separate download/install/PATH confirmations.
- `Get-DotNetTool` returns typed tool records with wildcard package filtering.
- `Install-DotNetTool` and `Uninstall-DotNetTool` manage global tools.
- `Update-DotNetTool` accepts names or pipeline objects and supports local tools.
- Bundled `DotNetToolPredictor.dll` provides fuzzy package-ID suggestions for
  `Update-DotNetTool` and `Uninstall-DotNetTool`, including local-manifest
  awareness for `Update-DotNetTool -Local`. See the
  [Command Predictor reference](Shmuelie.DotNet-predictors.md).
- Import requires no SDK invocation and does not load Utilities.

## Compatibility with `Shmuelie.Utilities`

The four Utilities entry points forward lazily to DotNet and remain available
until Utilities 1.0. Install the dependency explicitly with
`Install-PSResource Shmuelie.DotNet`; importing Utilities does not load DotNet.
Wrappers use the sibling DotNet manifest in a source checkout, or a loaded module
or installation on `$env:PSModulePath` otherwise, without changing caller command
precedence. Missing dependencies report installation guidance. Use module-qualified
`Shmuelie.DotNet` commands in new scripts. See the module README for preserved
scope behavior.
