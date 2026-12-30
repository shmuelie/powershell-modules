# Shmuelie.Dsc

Class-based [DSC v3](https://learn.microsoft.com/powershell/dsc/overview)
resources for PowerShell module/repository setup and Chocolatey installation,
plus PowerShell wrapper cmdlets for invoking `dsc` with native `Write-Progress`
reporting and structured JSON results. A bundled `DscResourcePredictor.dll`
provides PSReadLine predictions for DSC resource types while typing wrapper
commands. Each resource is a PowerShell class implementing `Get()`, `Test()`,
and `Set()`, exported via `DscResourcesToExport`.

> **Migrated resources:** File-system, developer-tool, and Windows machine-setup
> resources previously shipped in `Shmuelie.Dsc` have moved to native
> NativeAOT-compatible C# DSC v3 tools in
> [`shmuelie/Shmuelie.Dsc`](https://github.com/shmuelie/Shmuelie.Dsc). See
> [Migrated Resources](#migrated-resources) below for the full replacement
> mapping.

**Version:** 0.6.0

## Install

```powershell
Install-PSResource Shmuelie.Dsc
```

## Resources

| Resource | Key | Purpose |
|---|---|---|
| `SavePSResource` | `Name` | Check a saved module's manifest/layout and save missing content via `Save-PSResource` (defaults to `PSGallery`). |
| `SavePSResourceList` | `Path`, `Repository` | Verify and save multiple PowerShell modules in declared order in a single DSC resource invocation, reporting `MissingModules`. |
| `PSResourceRepository` | `Name` | Register and verify a `PSResourceGet` repository with URI normalization, trust, priority, and API version. |
| `PSResourceRepositoryList` | `Name` | Register and verify multiple `PSResourceGet` repositories with a single `Get-PSResourceRepository` query, reporting `DriftedRepositories`. |
| `ChocoInstaller` | `InstallDir` | Install Chocolatey on Windows without legacy `cChoco`. |

## Migrated Resources

The following resources were removed from `Shmuelie.Dsc` and replaced by native
C# DSC v3 command resources in
[`shmuelie/Shmuelie.Dsc`](https://github.com/shmuelie/Shmuelie.Dsc):

| Removed `Shmuelie.Dsc` resource | Replacement in `shmuelie/Shmuelie.Dsc` | Tool package (`command`) |
|---|---|---|
| `Directory` | `Shmuelie.Dsc.FileSystem/Directory` | `Shmuelie.Dsc.Tools.FileSystem` (`shmuelie-dsc-fs`) |
| `FileCopy` | `Shmuelie.Dsc.FileSystem/FileCopy` | `Shmuelie.Dsc.Tools.FileSystem` (`shmuelie-dsc-fs`) |
| `SymbolicLink`, `SymbolicLinkList` | `Shmuelie.Dsc.FileSystem/SymbolicLink` | `Shmuelie.Dsc.Tools.FileSystem` (`shmuelie-dsc-fs`) |
| `CopilotPlugin` | `Shmuelie.Dsc.DevTools/CopilotPlugin` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `CopilotMarketplace` | `Shmuelie.Dsc.DevTools/CopilotMarketplace` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `UvTool`, `UvToolList` | `Shmuelie.Dsc.DevTools/UvTool` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `NuGetSource`, `NuGetSourceList` | `Shmuelie.Dsc.DevTools/NuGetSource` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `PythonRuntime` | `Shmuelie.Dsc.DevTools/PythonRuntime` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `ClaudeMcpServers` | `Shmuelie.Dsc.DevTools/ClaudeMcpServers` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `VsCodeUserProfile` | `Shmuelie.Dsc.DevTools/VsCodeUserProfile` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `EdgeLocalStateFlags` | `Shmuelie.Dsc.DevTools/EdgeLocalStateFlags` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `NpmUserConfig` | `Shmuelie.Dsc.DevTools/NpmUserConfig` | `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`) |
| `RegistryJsonString` | `Shmuelie.Dsc.Windows/RegistryJsonString` | `Shmuelie.Dsc.Tools.Windows` (`shmuelie-dsc-windows`) |
| `ScheduledTask` | `Shmuelie.Dsc.Windows/ScheduledTask` | `Shmuelie.Dsc.Tools.Windows` (`shmuelie-dsc-windows`) |
| `LocalGroupMember` | `Shmuelie.Dsc.Windows/LocalGroupMember` | `Shmuelie.Dsc.Tools.Windows` (`shmuelie-dsc-windows`) |
| `VsSettings` | `Shmuelie.Dsc.Windows/VsSettings` | `Shmuelie.Dsc.Tools.Windows` (`shmuelie-dsc-windows`) |

## Wrapper Cmdlets

| Command | Wraps | Purpose |
|---|---|---|
| `Get-DscConfig` | `dsc config get` | Retrieve current state for a DSC v3 configuration document with native `Write-Progress`. |
| `Test-DscConfig` | `dsc config test` | Test compliance against a DSC v3 configuration document with native `Write-Progress`. |
| `Set-DscConfig` | `dsc config set` | Apply a DSC v3 configuration document (`-WhatIf` maps to `--what-if`; `-Confirm` gates mutation). |
| `Export-DscConfig` | `dsc config export` | Export resources defined in a DSC v3 configuration document. |
| `Resolve-DscConfig` | `dsc config resolve` | Resolve includes, parameters, and expressions in a DSC v3 configuration document. |
| `Find-DscResource` | `dsc resource list` | List or filter available DSC v3 resources from NDJSON output (`-Type` aliases `-Name`). |
| `Get-DscResourceState` | `dsc resource get` | Invoke `get` on a single DSC v3 resource (supports `-Properties`, `-File`, or `-All`; `-Type` aliases `-Resource`). |
| `Test-DscResourceState` | `dsc resource test` | Invoke `test` on a single DSC v3 resource (`-Type` aliases `-Resource`). |
| `Set-DscResourceState` | `dsc resource set` | Invoke `set` on a single DSC v3 resource (`-Type` aliases `-Resource`; `-WhatIf` maps to `--what-if`; `-Confirm` gates mutation). |

## Usage

These are DSC v3 resources, addressed as `Shmuelie.Dsc/<ResourceName>`:

```yaml
- name: Save Pester
  type: Shmuelie.Dsc/SavePSResource
  properties:
    Name: Pester
    Path: C:\Modules

- name: Save multiple modules in one pass
  type: Shmuelie.Dsc/SavePSResourceList
  properties:
    Path: C:\Modules
    Repository: PSGallery
    Names:
      - Pester
      - PSScriptAnalyzer

- name: Register a PSResourceGet repository
  type: Shmuelie.Dsc/PSResourceRepository
  properties:
    Name: ContosoModules
    Uri: https://pkgs.example.invalid/nuget/v3/index.json
    Trusted: true
    Priority: 50
    ApiVersion: V3

- name: Register multiple PSResourceGet repositories in one pass
  type: Shmuelie.Dsc/PSResourceRepositoryList
  properties:
    Name: dev-repos
    Repositories:
      - Name: ContosoModules
        Uri: https://pkgs.example.invalid/nuget/v3/index.json
        Trusted: true
        Priority: 50
        ApiVersion: V3

- name: Install Chocolatey (Windows)
  type: Shmuelie.Dsc/ChocoInstaller
  properties:
    InstallDir: C:\ProgramData\chocolatey
```

## Notes

- **PSReadLine predictor for DSC resource types.** When the built
  `bin/DscResourcePredictor.dll` is present, module import registers a
  `DscResource` command predictor that asynchronously caches `dsc resource list`
  results and suggests `Owner/Resource` values for `Find-DscResource`,
  `Get-DscResourceState`, `Test-DscResourceState`, and `Set-DscResourceState`
  at the `-Type`/`-Resource`/`-Name` positional slot. Matching is
  case-insensitive substring and suggestions are emitted as safe literal
  arguments.
- **`SavePSResource` presence.** Empty directories do not count as saved modules.
  `Test()` and `Get().Installed` require a readable `<Name>.psd1` with a valid
  `ModuleVersion`, plus any declared root module and local startup files
  (`ScriptsToProcess`, `TypesToProcess`, `FormatsToProcess`). Root modules may be
  script or binary files; a data-only manifest need not declare a root module.
  Explicit local file references in `NestedModules` and `RequiredAssemblies`
  must also exist; bare dependency names are not resolved.
  Files are checked literally and must be inside the candidate module directory.
  Without `Version`, either a flat `<Path>/<Name>` layout or at least one
  version subfolder whose manifest version matches its directory is accepted.
- **`SavePSResource` version.** The optional `Version` selects only that exact
  subfolder and requires its manifest version to match; it does not resolve
  version ranges. The value is passed unchanged to `Save-PSResource`.
  Numeric comparison treats omitted build/revision components as zero, so
  `1.0`, `1.0.0`, and `1.0.0.0` are equivalent metadata without changing which
  directory is selected. Use a string for `ModuleVersion`; version casts are
  not permitted by PowerShell's restricted manifest language.
- **`SavePSResource` check limits.** Presence checks never import candidate module
  code, resolve dependencies, contact repositories, or verify runtime/OS
  compatibility or binary contents. Repository provenance is not a presence
  requirement. These are direct file-presence checks, not recursive validation
  of nested manifests or their dependencies. `Set()` retains
  `-SkipDependencyCheck` and the configured `Path` and `Repository`; this is
  saved-content evidence, not a full import test.

## Requirements

- PowerShell 7.4 or later.
- `SavePSResource`, `SavePSResourceList`, `PSResourceRepository`, and `PSResourceRepositoryList` require `Microsoft.PowerShell.PSResourceGet`.
- Wrapper cmdlets (`*-DscConfig`, `Find-DscResource`, `*-DscResourceState`) require the Microsoft DSC v3 CLI (`dsc`) on `PATH`.
- `ChocoInstaller` is Windows-only.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
