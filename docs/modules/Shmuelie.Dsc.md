---
title: Shmuelie.Dsc
description: Class-based DSC v3 resources for developer machine setup and dsc CLI wrapper cmdlets with native PowerShell progress.
---

# Shmuelie.Dsc

Class-based [DSC v3](https://learn.microsoft.com/powershell/dsc/overview)
resources for developer machine setup and `dsc` CLI wrapper cmdlets.

**Version:** 0.6.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Dsc/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Dsc/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Dsc
Import-Module Shmuelie.Dsc
```

## Highlights

- `SavePSResource`, `SavePSResourceList`, `PSResourceRepository`, and
  `PSResourceRepositoryList` manage saved PowerShell modules and PSResourceGet
  repositories (single-item and batched).
- `ChocoInstaller` handles idempotent Chocolatey installation on Windows without
  legacy `cChoco`.
- `Get-DscConfig`, `Test-DscConfig`, `Set-DscConfig`, `Export-DscConfig`,
  `Resolve-DscConfig`, `Find-DscResource`, `Get-DscResourceState`,
  `Test-DscResourceState`, and `Set-DscResourceState` wrap `dsc` with real-time
  `--progress-format json` to native `Write-Progress` streaming and fail-closed
  structured JSON output.
- A bundled `DscResourcePredictor.dll` registers the `DscResource` PSReadLine
  command predictor when present and suggests DSC resource `Owner/Resource`
  types with case-insensitive substring matching at the
  `-Type`/`-Resource`/`-Name` positional slot for resource wrapper commands.

## Migrated Resources

File-system, developer-tool, and Windows machine-setup resources previously
shipped in `Shmuelie.Dsc` (`Directory`, `FileCopy`, `SymbolicLink`,
`SymbolicLinkList`, `CopilotPlugin`, `CopilotMarketplace`, `UvTool`,
`UvToolList`, `NuGetSource`, `NuGetSourceList`, `PythonRuntime`,
`ClaudeMcpServers`, `VsCodeUserProfile`, `EdgeLocalStateFlags`, `NpmUserConfig`,
`RegistryJsonString`, `ScheduledTask`, `LocalGroupMember`, and `VsSettings`)
have moved to native C# DSC v3 command tools in
[`shmuelie/Shmuelie.Dsc`](https://github.com/shmuelie/Shmuelie.Dsc)
(`Shmuelie.Dsc.Tools.FileSystem`, `Shmuelie.Dsc.Tools.DevTools`, and
`Shmuelie.Dsc.Tools.Windows`). See the
[README migration table](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Dsc/README.md#migrated-resources)
for the exact replacement mapping.

## Additional Reference

- [Command Predictor (`DscResourcePredictor`)](Shmuelie.Dsc-predictors.md)
- Browse every exported class-based resource under **DSC Resources** in the sidebar.
