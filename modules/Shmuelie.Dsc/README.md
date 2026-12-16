# Shmuelie.Dsc

Class-based [DSC v3](https://learn.microsoft.com/powershell/dsc/overview)
resources for developer machine setup, plus PowerShell wrapper cmdlets for
invoking `dsc` with native `Write-Progress` reporting and structured JSON
results. A bundled `DscResourcePredictor.dll` provides PSReadLine predictions
for DSC resource types while typing wrapper commands. Each resource is a
PowerShell class implementing `Get()`, `Test()`, and `Set()`, exported via
`DscResourcesToExport`. External-CLI resources wrap `copilot`, `uv`, `dotnet`,
`pymanager`, and `claude`; the wrapper cmdlets wrap `dsc`; the others use
built-in PowerShell and .NET APIs.

**Version:** 0.4.0

## Install

```powershell
Install-PSResource Shmuelie.Dsc
```

## Resources

| Resource | Key | Purpose |
|---|---|---|
| `SavePSResource` | `Name` | Check a saved module's manifest/layout and save missing content via `Save-PSResource` (defaults to `PSGallery`). |
| `SavePSResourceList` | `Path`, `Repository` | Verify and save multiple PowerShell modules in declared order in a single DSC resource invocation, reporting `MissingModules`. |
| `SymbolicLink` | `Path` | Create/verify a symbolic link to a target path. |
| `SymbolicLinkList` | `Name` | Create and verify multiple `{ Path, Target }` symbolic links in a single DSC resource invocation, reporting `DriftedPaths`. |
| `CopilotPlugin` | `Source` | Install a GitHub Copilot CLI plugin (`owner/repo`, `plugin@marketplace`, or URL). |
| `CopilotMarketplace` | `Name` | Register a GitHub Copilot CLI plugin marketplace from `Repository` (`owner/repo`, URL, or local path), using its manifest name as the identity. |
| `UvTool` | `Name` | Install a Python tool via `uv tool install`. |
| `UvToolList` | `Name` | Verify and install multiple `uv` tools in declared order with a single `uv tool list` query, reporting `MissingTools`. |
| `Directory` | `Path` | Ensure a directory exists (`Ensure: true`) or is absent (`Ensure: false`). |
| `FileCopy` | `Destination` | Copy a file when missing or when its SHA-256 hash differs from `Source`, with optional backup. |
| `NuGetSource` | `Name` | Add, enable, or disable a NuGet package source via `dotnet nuget`, with optional `UrlPattern` matching. |
| `NuGetSourceList` | `Name` | Add, enable, or disable multiple NuGet package sources with a single `dotnet nuget list source` query, reporting `DriftedSources`. |
| `PythonRuntime` | `Version` | Install and verify a managed Python runtime (`major.minor`) via `pymanager`. |
| `ScheduledTask` | `Name` | Register and verify a Windows scheduled task via XML or action/principal properties. |
| `LocalGroupMember` | `GroupName` | Ensure local Windows group membership additively via `LocalAccounts`. |
| `ChocoInstaller` | `InstallDir` | Install Chocolatey on Windows without legacy `cChoco`. |
| `RegistryJsonString` | `KeyPath`, `ValueName` | Serialize a JSON file as a compressed Windows registry `String` value. |
| `VsCodeUserProfile` | `Name` | Manage a named VS Code user data profile in `storage.json` and symlink its config files. |
| `ClaudeMcpServers` | `SourceFile` | Synchronize MCP server definitions from a shared JSON file into Claude Code user scope via `claude mcp`. |
| `EdgeLocalStateFlags` | `LocalStatePath` | Manage `browser.enabled_labs_experiments` flags in Microsoft Edge's `Local State` JSON file. |
| `NpmUserConfig` | `Path` | Manage a user's `.npmrc` default `registry` and required feed/auth configuration lines. |
| `PSResourceRepository` | `Name` | Register and verify a `PSResourceGet` repository with URI normalization, trust, priority, and API version. |
| `PSResourceRepositoryList` | `Name` | Register and verify multiple `PSResourceGet` repositories with a single `Get-PSResourceRepository` query, reporting `DriftedRepositories`. |
| `VsSettings` | `ProductId`, `ChannelId` | Idempotently import a Visual Studio `.vssettings` file via `devenv.exe` with per-instance SHA-256 stamp tracking. |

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

- name: Symlink .gitconfig
  type: Shmuelie.Dsc/SymbolicLink
  properties:
    Path: C:\Users\me\.gitconfig
    Target: C:\dotfiles\.gitconfig

- name: Install a Copilot plugin
  type: Shmuelie.Dsc/CopilotPlugin
  properties:
    Source: owner/repo

- name: Register a Copilot marketplace
  type: Shmuelie.Dsc/CopilotMarketplace
  properties:
    Name: team-tools # The name declared in the source's marketplace.json
    Repository: example-org/plugin-catalog

- name: Install a uv tool
  type: Shmuelie.Dsc/UvTool
  properties:
    Name: fast-agent-mcp

- name: Ensure a directory exists
  type: Shmuelie.Dsc/Directory
  properties:
    Path: C:\repos
    Ensure: true

- name: Copy a file with SHA-256 drift detection
  type: Shmuelie.Dsc/FileCopy
  properties:
    Destination: C:\Users\me\AppData\Local\Tool\config.dat
    Source: C:\dotfiles\config.dat
    BackupExisting: true

- name: Disable nuget.org source
  type: Shmuelie.Dsc/NuGetSource
  properties:
    Name: nuget.org
    Enabled: false

- name: Install Python 3.14 via pymanager
  type: Shmuelie.Dsc/PythonRuntime
  properties:
    Version: '3.14'

- name: Register a scheduled task (Windows)
  type: Shmuelie.Dsc/ScheduledTask
  properties:
    Name: UserSetup
    Execute: C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe
    Arguments: -NoProfile -File C:\Setup\Run.ps1
    GroupId: S-1-5-32-545
    RunLevel: Highest
    TriggerAtLogOn: true

- name: Ensure local group membership (Windows)
  type: Shmuelie.Dsc/LocalGroupMember
  properties:
    GroupName: Hyper-V Administrators
    Members:
      - alice

- name: Install Chocolatey (Windows)
  type: Shmuelie.Dsc/ChocoInstaller
  properties:
    InstallDir: C:\ProgramData\chocolatey

- name: Write compressed JSON to a registry value (Windows)
  type: Shmuelie.Dsc/RegistryJsonString
  properties:
    KeyPath: HKCU:\Software\Policies\Microsoft\Windows\Explorer
    ValueName: StartLayout
    JsonFile: C:\dotfiles\start-layout.json

- name: Configure a VS Code user profile
  type: Shmuelie.Dsc/VsCodeUserProfile
  properties:
    Name: Work
    SourceDir: C:\dotfiles\vscode\work

- name: Synchronize Claude Code MCP servers
  type: Shmuelie.Dsc/ClaudeMcpServers
  properties:
    SourceFile: C:\dotfiles\mcp-servers.json

- name: Configure Microsoft Edge experiment flags
  type: Shmuelie.Dsc/EdgeLocalStateFlags
  properties:
    LocalStatePath: C:\Users\me\AppData\Local\Microsoft\Edge\User Data\Local State
    FlagsFile: C:\dotfiles\edge-flags.json

- name: Configure user .npmrc
  type: Shmuelie.Dsc/NpmUserConfig
  properties:
    Path: C:\Users\me\.npmrc
    Registry: https://registry.npmjs.org/
    AuthLines:
      - '//pkgs.example.invalid/npm/registry/:_authToken=${NPM_TOKEN}'

- name: Register a PSResourceGet repository
  type: Shmuelie.Dsc/PSResourceRepository
  properties:
    Name: ContosoModules
    Uri: https://pkgs.example.invalid/nuget/v3/index.json
    Trusted: true
    Priority: 50
    ApiVersion: V3

- name: Import Visual Studio settings (Windows)
  type: Shmuelie.Dsc/VsSettings
  properties:
    ProductId: Microsoft.VisualStudio.Product.Enterprise
    ChannelId: VisualStudio.18.Release
    SettingsFile: C:\dotfiles\vs\settings.vssettings

- name: Save multiple modules in one pass
  type: Shmuelie.Dsc/SavePSResourceList
  properties:
    Path: C:\Modules
    Repository: PSGallery
    Names:
      - Pester
      - PSScriptAnalyzer

- name: Manage multiple symbolic links in one pass
  type: Shmuelie.Dsc/SymbolicLinkList
  properties:
    Name: dotfiles
    Links:
      - Path: C:\Users\me\.gitconfig
        Target: C:\dotfiles\.gitconfig
      - Path: C:\Users\me\.gitignore
        Target: C:\dotfiles\.gitignore

- name: Manage multiple NuGet sources in one pass
  type: Shmuelie.Dsc/NuGetSourceList
  properties:
    Name: dev-feeds
    Sources:
      - Name: nuget.org
        Enabled: false
      - Name: ContosoFeed
        Source: https://pkgs.example.invalid/nuget/v3/index.json
        Enabled: true

- name: Install multiple uv tools in one pass
  type: Shmuelie.Dsc/UvToolList
  properties:
    Name: dev-tools
    Tools:
      - ruff
      - mypy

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
```

## Notes

- **Idempotency / presence checks.** `CopilotPlugin`, `CopilotMarketplace`, and
  `UvTool` determine "already installed" by a whole-token match against the
  relevant CLI list output (color/ANSI is stripped first), so a desired name
  that is a substring of another entry does not produce a false positive.
  List output is parsed only after a confirmed zero exit code. A failed list
  command or unknown completion raises a terminating error from both `Test()`
  and `Get()` instead of reporting installed or absent, even if error text
  contains the requested name. The underlying exception retains the CLI output
  and exit status in `Data['Output']` and `Data['ExitCode']`; an unknown exit is
  not success.
  Native exit tracking is reset per invocation and the caller's previous value
  and color environment are restored. These checks do not install anything.
- **CLI `PATH` refresh and missing executables.** All CLI-backed resources
  (`CopilotPlugin`, `CopilotMarketplace`, `UvTool`, `NuGetSource`,
  `PythonRuntime`, and `ClaudeMcpServers`) refresh the process `PATH` from Machine and User environment
  variables on Windows before resolving their backing executable, so tools
  installed earlier in the same `dsc` run are discovered without restarting the
  host. When the backing executable is absent, `Test()` returns `$false` and
  `Get()` reports the absent state (`Installed = $false`, `Enabled = $false`,
  or empty `Executable`), while `Set()` throws a terminating `DscCliNotFound`
  error naming the missing executable. When the executable is present, non-zero
  exit codes or unknown completion still raise terminating errors from `Test()`,
  `Get()`, and `Set()`.
- **`CopilotMarketplace` source and identity.** `Set()` passes `Repository`
  unchanged as the single source in `copilot plugin marketplace add <source>`.
  `Name` must match the actual name declared by that source's `marketplace.json`
  and shown in the CLI's marketplace list, even when it differs from the
  repository or directory name. The CLI does not accept a custom local name;
  `Name` is the key for `Test()` and `Get()`, not an argument to registration.
  For the example above, the manifest must declare `"name": "team-tools"`.
  With that identity configured, registration makes the presence check pass.
  A different `Name` leaves `Test()` and `Get().Installed` false after
  registration: correct the configured identity rather than reapplying to
  rename it. Presence does not verify repository provenance or replace the
  source of an existing same-named registration. See the public
  [CLI plugin reference](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-plugin-reference#cli-commands).
- **`CopilotPlugin` URL sources.** The installed plugin name is derived from
  `Source` for `owner/repo`, `plugin@marketplace`, and `market:plugin@marketplace`
  forms. For a URL source the name cannot be derived reliably — set the optional
  `Name` property so the presence check matches, otherwise the plugin is
  re-installed on every apply.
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
- **Shell-safe arguments.** Values passed to the `copilot`/`uv` CLIs are
  validated to reject characters that Windows would re-parse when the CLI
  resolves to a `.cmd`/`.bat` shim.
- **`SymbolicLink` target comparison.** `Test()` compares immediate target
  pathnames, with relative targets anchored to the link's parent directory.
  Exact normalized matches are compliant even for dangling links. Case-only
  differences require directory-entry enumeration and successful literal
  lookups: distinct stored names are noncompliant, while one unambiguous stored
  name accepted under both spellings is equivalent. This uses observed
  filesystem behavior, not an operating-system case assumption.
  If missing or inaccessible components, ambiguous entries, or differing root
  spellings prevent proving case equivalence, `Test()` raises
  `DscSymbolicLinkComparisonUnknown` rather than reporting absence and requesting
  replacement. Drive-letter case is normalized as path syntax.
  Checks do not create probe files or resolve final file identity; different
  hard-link names or symlink chains are not made equivalent by sharing a final
  target. `Get()` retains the observed target spelling; `Set()` is unchanged.

## Requirements

- PowerShell 7.4 or later.
- `SavePSResource` and `PSResourceRepository` require `Microsoft.PowerShell.PSResourceGet`.
- `CopilotPlugin` / `CopilotMarketplace` require the GitHub Copilot CLI (`copilot`) on `PATH`.
- `UvTool` requires the `uv` CLI on `PATH`.
- `NuGetSource` requires the .NET SDK CLI (`dotnet`) on `PATH`.
- `PythonRuntime` requires Python Install Manager (`pymanager`) on `PATH`.
- `ClaudeMcpServers` requires the Claude Code CLI (`claude`) on `PATH`.
- Wrapper cmdlets (`*-DscConfig`, `Find-DscResource`, `*-DscResourceState`) require the Microsoft DSC v3 CLI (`dsc`) on `PATH`.
- `SymbolicLink` and `VsCodeUserProfile` on Windows require Developer Mode or an elevated session.
- `ScheduledTask`, `LocalGroupMember`, `ChocoInstaller`, `RegistryJsonString`, and `VsSettings` are Windows-only.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
