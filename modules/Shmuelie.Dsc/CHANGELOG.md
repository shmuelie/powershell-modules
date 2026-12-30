# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

## [0.6.0] - 2026-12-29

### Removed
- **Breaking:** Removed 19 PowerShell class-based DSC v3 resources (and their
  orphaned private helper files) that have migrated to native C# DSC v3 command
  tools in [`shmuelie/Shmuelie.Dsc`](https://github.com/shmuelie/Shmuelie.Dsc):
  - `Shmuelie.Dsc.Tools.FileSystem` (`shmuelie-dsc-fs`): `Directory` →
    `Shmuelie.Dsc.FileSystem/Directory`, `FileCopy` →
    `Shmuelie.Dsc.FileSystem/FileCopy`, `SymbolicLink` / `SymbolicLinkList` →
    `Shmuelie.Dsc.FileSystem/SymbolicLink`.
  - `Shmuelie.Dsc.Tools.DevTools` (`shmuelie-dsc-devtools`): `CopilotPlugin` →
    `Shmuelie.Dsc.DevTools/CopilotPlugin`, `CopilotMarketplace` →
    `Shmuelie.Dsc.DevTools/CopilotMarketplace`, `UvTool` / `UvToolList` →
    `Shmuelie.Dsc.DevTools/UvTool`, `NuGetSource` / `NuGetSourceList` →
    `Shmuelie.Dsc.DevTools/NuGetSource`, `PythonRuntime` →
    `Shmuelie.Dsc.DevTools/PythonRuntime`, `ClaudeMcpServers` →
    `Shmuelie.Dsc.DevTools/ClaudeMcpServers`, `VsCodeUserProfile` →
    `Shmuelie.Dsc.DevTools/VsCodeUserProfile`, `EdgeLocalStateFlags` →
    `Shmuelie.Dsc.DevTools/EdgeLocalStateFlags`, `NpmUserConfig` →
    `Shmuelie.Dsc.DevTools/NpmUserConfig`.
  - `Shmuelie.Dsc.Tools.Windows` (`shmuelie-dsc-windows`): `RegistryJsonString`
    → `Shmuelie.Dsc.Windows/RegistryJsonString`, `ScheduledTask` →
    `Shmuelie.Dsc.Windows/ScheduledTask`, `LocalGroupMember` →
    `Shmuelie.Dsc.Windows/LocalGroupMember`, `VsSettings` →
    `Shmuelie.Dsc.Windows/VsSettings`.
  - Retained `SavePSResource`, `SavePSResourceList`, `PSResourceRepository`,
    `PSResourceRepositoryList`, `ChocoInstaller`, all 9 `dsc` CLI wrapper
    cmdlets, and `DscResourcePredictor`. (Closes #537.)

## [0.5.3] - 2026-12-27

### Added
- Wired canonical `HelpUri` and `Get-Help -Online` to published DocFX cmdlet reference pages across all exported commands. (#526)

## [0.5.2] - 2026-12-23

### Fixed
- `VsSettings` (`Invoke-DscVsWhere`) now passes `-all` to `vswhere.exe` so
  Visual Studio instances with a pending reboot (`isRebootRequired: true`) are
  discovered instead of reported as not installed. `Find-DscVsInstance` prefers
  complete, non-reboot-required instances over launchable pending-reboot or
  incomplete instances, allows launchable instances to import settings, and
  reports actionable reboot/incomplete errors for non-launchable matches.
  (Fixes #486.)
- `ClaudeMcpServers` now checks user-scope MCP server presence and
  configuration directly against `~/.claude.json` (or `ClaudeConfigPath`)
  instead of invoking the unsupported `claude mcp list --scope user` command,
  while verifying `claude` CLI availability via `PATH` resolution and
  consistently normalizing horizontal whitespace in source server names to `-`
  across `Test()` and `Set()` with collision detection. (Fixes #485.)

## [0.5.1] - 2026-12-18

### Fixed
- Normalized `ScheduledTask` `RunLevel` values (`Limited` / `LeastPrivilege` →
  `Limited`, `Highest` / `HighestAvailable` → `Highest`) across argument
  validation, `New-ScheduledTaskPrincipal`, and both property and `XmlPath`
  `Test()` comparisons so non-elevated and XML-based tasks register and test
  without enum conversion errors or false drift. (Fixes #480.)

## [0.5.0] - 2026-12-16

### Added
- `SavePSResourceList` companion DSC resource to verify and save multiple
  PowerShell modules in declared order under a shared `Path` and `Repository`,
  reporting `MissingModules` in `Get()`, short-circuiting `Set()` when
  compliant, and rejecting scalar `Version` with multiple modules. (Fixes #463.)
- `SymbolicLinkList` companion DSC resource to create and verify multiple
  `{ Path, Target }` symbolic links in one invocation, reporting `DriftedPaths`
  in `Get()`, auto-creating parent directories, and remediating only drifted
  links in `Set()`. (Fixes #464.)
- `NuGetSourceList` companion DSC resource to add, enable, or disable multiple
  NuGet package sources using a single `dotnet nuget list source --format Detailed`
  query, reporting `DriftedSources` in `Get()`, preserving same-name URL
  conflict checks, and short-circuiting `Set()` when compliant. (Fixes #467.)
- `UvToolList` companion DSC resource to verify and install multiple `uv` tools
  in declared order with a single `uv tool list` query, reporting
  `MissingTools` in `Get()`, short-circuiting `Set()` when compliant, and
  handling missing `uv` cleanly. (Fixes #468.)
- `PSResourceRepositoryList` companion DSC resource to register and verify
  multiple `PSResourceGet` repositories with a single `Get-PSResourceRepository`
  query, reporting `DriftedRepositories` in `Get()`, handling URI normalization
  and `ApiVersion` force re-registration, and short-circuiting `Set()` when
  compliant. (Fixes #469.)

## [0.4.0] - 2026-12-16

### Added
- Bundled `DscResourcePredictor` PSReadLine command predictor for
  `Find-DscResource`, `Get-DscResourceState`, `Test-DscResourceState`, and
  `Set-DscResourceState`, with case-insensitive substring matching on DSC
  resource types, AST-aware `-Type`/`-Resource`/`-Name` positional slot parsing,
  safe PowerShell literal quoting, asynchronous `dsc resource list` discovery
  cache refresh, and fail-closed behavior when `dsc` output is unavailable or
  malformed. (Fixes #432.)

### Fixed
- Guarded `Set()` in all `Shmuelie.Dsc` resources so already-compliant state is
  a direct no-op while preserving required validation, preventing redundant
  mutation calls (for example `SavePSResource.Set()` no longer re-invokes
  `Save-PSResource` when the target module/version is already present). Added
  focused tests covering direct idempotent `Set()` behavior for the
  non-trivial/destructive resources. (Fixes #455.)

## [0.3.0] - 2026-12-14

### Added
- `VsSettings` DSC resource (Windows-only) to idempotently import Visual Studio
  `.vssettings` files for a target product/channel instance via `vswhere.exe`
  and `devenv.exe /NoSplash /ResetSettings ... /Command "File.Exit"`, with
  per-instance SHA-256 stamp tracking, running-IDE refusal, and bounded
  timeout. (Fixes #423.)
- PowerShell wrapper cmdlets for Microsoft DSC v3 (`Get-DscConfig`,
  `Test-DscConfig`, `Set-DscConfig`, `Export-DscConfig`, `Resolve-DscConfig`,
  `Find-DscResource`, `Get-DscResourceState`, `Test-DscResourceState`, and
  `Set-DscResourceState`) that invoke `dsc --progress-format json` with
  real-time native `Write-Progress` streaming and guaranteed `-Completed`
  cleanup, clean stderr passthrough, `-WhatIf`/`-Confirm` support, and
  fail-closed structured JSON results. (Fixes #421.)
- `PSResourceRepository` DSC resource to register and verify
  `Microsoft.PowerShell.PSResourceGet` repositories on PowerShell 7.4+ with URI
  normalization (`file://`, UNC, and trailing slashes), `Trusted`/`Priority`
  updates, and `-Force` re-registration on `ApiVersion` drift. (Fixes #418.)
- `NpmUserConfig` DSC resource to manage a user's `.npmrc` default `registry`
  and required feed/auth lines while preserving unrelated entries and writing
  UTF-8 without BOM. (Fixes #417.)
- `EdgeLocalStateFlags` DSC resource to declaratively manage
  `browser.enabled_labs_experiments` in Microsoft Edge's `Local State` JSON file
  while preserving unrelated keys and writing UTF-8 without BOM. (Fixes #416.)
- `ClaudeMcpServers` DSC resource to synchronize MCP server definitions from a
  shared JSON file (`.servers` map) into Claude Code user scope via `claude mcp`,
  with normalized JSON drift detection against `~/.claude.json` and optional
  `ClaudeConfigPath` override. (Fixes #415.)
- `VsCodeUserProfile` DSC resource to manage named Visual Studio Code user data
  profiles in `globalStorage/storage.json`, create profile `globalStorage` and
  `snippets` directories, and symlink `settings.json`, `keybindings.json`, and
  `extensions.json` from a source directory. (Fixes #414.)

## [0.2.1] - 2026-12-09

### Fixed
- Refresh process `PATH` in `Invoke-DscCliCommand` before resolving backing
  executables for CLI-backed DSC resources (`CopilotPlugin`,
  `CopilotMarketplace`, `UvTool`, `NuGetSource`, and `PythonRuntime`) so
  executables installed earlier in a `dsc` run are discovered without restarting
  the host, return `$false`/absent state from `Test()` and `Get()` when the
  backing CLI is absent, and throw an actionable `DscCliNotFound` error from
  `Set()`. (Fixes #403.)

## [0.2.0] - 2026-12-02

### Added
- `RegistryJsonString` DSC resource to serialize JSON files as compressed
  Windows registry String values while preserving single-element arrays. (Fixes #393.)
- `ChocoInstaller` DSC resource to install Chocolatey in PowerShell 7+ without
  legacy `cChoco/cChocoInstaller`. (Fixes #388.)
- `LocalGroupMember` DSC resource to ensure additive local Windows group
  membership with qualified and leaf name matching. (Fixes #387.)
- `ScheduledTask` DSC resource to register and verify Windows scheduled tasks
  from XML or action/trigger/principal properties. (Fixes #383.)
- `PythonRuntime` DSC resource to install and verify managed Python runtimes
  via Python Install Manager (`pymanager`). (Fixes #386.)
- `NuGetSource` DSC resource to add, enable, or disable NuGet package sources
  via `dotnet nuget`, with `UrlPattern` matching and Windows process `PATH`
  refresh. (Fixes #385.)
- `FileCopy` DSC resource to copy files with SHA-256 drift detection and
  optional timestamped backups of differing existing files. (Fixes #382.)
- `Directory` DSC resource to ensure a directory is present or absent without
  Windows PowerShell 5.1 / WinRM `PSDesiredStateConfiguration/File`. (Fixes #381.)

## [0.1.2] - 2026-09-22

### Fixed
- `CopilotMarketplace.Set()` passes only `Repository` to the native
  `copilot plugin marketplace add <source>` command. `Name` is the source
  manifest's actual registered identity used by `Test()` and `Get()`, not a
  custom registration alias. Document source formats and presence-only
  convergence; retain shell-safe validation and native failure handling.
  (Fixes #261.)

## [0.1.1] - 2026-09-18

### Fixed
- `SymbolicLink.Test()` anchors relative targets to the link parent and uses
  read-only directory-entry and literal-lookup evidence for case differences.
  Distinct names are noncompliant; unknown equivalence raises an explicit error
  rather than requesting replacement. Exact normalized dangling targets remain
  compliant, without assuming filesystem case rules from the OS. (Fixes #260.)
- `CopilotPlugin`, `CopilotMarketplace`, and `UvTool` validate discovery exit
  status before matching list output. `Test()` and `Get()` now raise explicit
  errors with diagnostics and exit status on failure or unknown completion,
  rather than reporting a guessed installed/absent state. CLI wrappers reject
  missing exit status without reusing a previous command's exit code and restore
  caller state. Existing known-exit `Set()` behavior is unchanged. (Fixes #259.)
- `SavePSResource.Test()` and `Get().Installed` require a readable, correctly
  named module manifest, matching version layout, and declared root/startup
  files instead of accepting empty or incomplete directories. Checks remain
  read-only and do not import candidate code or resolve dependencies; save
  options and repository/path selection are unchanged. Numeric versions compare
  with omitted components treated as zero. (Fixes #258.)

## [0.1.0] - 2026-08-24

### Added
- Initial class-based DSC v3 resources: `SavePSResource` (save a module to a
  local path, with an optional `Version`), `SymbolicLink` (create/verify a
  symbolic link), `CopilotPlugin` (install a GitHub Copilot CLI plugin, with an
  optional `Name` for URL sources), `CopilotMarketplace` (register a Copilot CLI
  marketplace), and `UvTool` (install a Python tool via `uv`). Presence checks
  use whole-token matching over ANSI-stripped CLI output, CLI arguments are
  validated as shell-safe, `Get()` reports actual state, and CLI failures
  include the tool's output.
