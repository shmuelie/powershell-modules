---
title: Shmuelie.Dsc
description: Class-based DSC v3 resources for developer machine setup and dsc CLI wrapper cmdlets with native PowerShell progress.
---

# Shmuelie.Dsc

Class-based [DSC v3](https://learn.microsoft.com/powershell/dsc/overview)
resources for developer machine setup and `dsc` CLI wrapper cmdlets.

**Version:** 0.5.3 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Dsc/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Dsc/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Dsc
Import-Module Shmuelie.Dsc
```

## Highlights

- `Directory`, `FileCopy`, `SymbolicLink`, `SavePSResource`, and
  `PSResourceRepository` manage folders, SHA-256-verified file copies with
  optional backup, symbolic links, saved PowerShell modules, and PSResourceGet
  repositories.
- `CopilotPlugin`, `CopilotMarketplace`, `ClaudeMcpServers`, `UvTool`,
  `NuGetSource`, `NpmUserConfig`, `PythonRuntime`, `VsCodeUserProfile`, and
  `EdgeLocalStateFlags` manage Copilot/Claude/uv/NuGet/npm/Python tooling, VS
  Code profiles, and Microsoft Edge experiment flags.
- `ScheduledTask`, `LocalGroupMember`, `ChocoInstaller`, `RegistryJsonString`,
  and `VsSettings` handle Windows scheduled tasks, additive local group
  membership, Chocolatey installation, compressed JSON registry values, and
  idempotent Visual Studio `.vssettings` import.
- `Get-DscConfig`, `Test-DscConfig`, `Set-DscConfig`, `Export-DscConfig`,
  `Resolve-DscConfig`, `Find-DscResource`, `Get-DscResourceState`,
  `Test-DscResourceState`, and `Set-DscResourceState` wrap `dsc` with real-time
  `--progress-format json` to native `Write-Progress` streaming and fail-closed
  structured JSON output.
- A bundled `DscResourcePredictor.dll` registers the `DscResource` PSReadLine
  command predictor when present and suggests DSC resource `Owner/Resource`
  types with case-insensitive substring matching at the
  `-Type`/`-Resource`/`-Name` positional slot for resource wrapper commands.

## Additional Reference

- [Command Predictor (`DscResourcePredictor`)](Shmuelie.Dsc-predictors.md)
- Browse every exported class-based resource under **DSC Resources** in the sidebar.
