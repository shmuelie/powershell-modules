---
title: Shmuelie.Node
description: PowerShell cmdlets for Node.js, nvm-windows version management, npm packages, and Azure DevOps npm credential helpers.
description: PowerShell cmdlets for Node.js, nvm-windows version management, npm packages, and Azure DevOps npm credential helpers.
---

# Shmuelie.Node

Node.js, nvm-windows, npm package, and Azure DevOps npm credential helpers.

**Version:** 0.2.1 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Node/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Node/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Node
Import-Module Shmuelie.Node
```

## Highlights

- Node version management via nvm-windows.
- `Get-NpmPackage` / `Update-NpmPackage` for global packages.
- `Update-AdoNpmToken` refreshes a token for an explicit Azure DevOps feed URL.
- Bundled `NodePredictor.dll` adds fuzzy PSReadLine command prediction for
  `Set-NodeVersion`, `Uninstall-NodeVersion`, `Remove-NodeAlias`, and
  `Update-NpmPackage` value slots, with safe quoting for scoped package names.
  See the [Command Predictor reference](Shmuelie.Node-predictors.md).
