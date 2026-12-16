---
title: Modules
---

**[Home](index.md) · [Modules](modules.md) · [Installation](installation.md) · [Contributing](contributing.md) · [GitHub](https://github.com/shmuelie/powershell-modules)**

# Modules

Each module is self-contained and independently versioned.

## Shmuelie.DevTunnel

Microsoft `devtunnel` CLI wrappers for Windows, Linux, and macOS.
**Version 0.1.0.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.DevTunnel/README.md)

Includes account login/status, tunnel lifecycle, foreground hosting/connections,
ports, access rules/tokens, default selection, and diagnostics. Management output
preserves CLI JSON envelopes; foreground commands stream text. State-changing
operations support `-WhatIf` and confirmation. Requires CLI 1.0.2115 or compatible
1.x, installed separately; import does not execute it or authenticate.
Anonymous access is always explicit. See the README for cancellation and
temporary-tunnel expiration behavior.

Built artifacts also include a bundled `DevTunnel` PSReadLine predictor that
suggests tunnel IDs for tunnel management commands in `-TunnelId`/`-Id` slots
with case-insensitive substring matching. Predictor refresh is lazy (background
`devtunnel list --json`, 120-second TTL, five-second timeout) and fail-closed;
import never starts CLI discovery or idle subscriptions.

## Import startup cost

The modules use a root-level script loader so newly added command and helper
`.ps1` files are dot-sourced automatically. On a Windows PowerShell 7.4+
host, measured from built artifacts with a fresh `pwsh -NoProfile` process per
module and a stopwatch around `Import-Module`, the expected cold import medians
are:

| Module | Median import time |
|---|---:|
| Shmuelie.Utilities | 488.7 ms |
| Shmuelie.Git | 612.0 ms |
| Shmuelie.Copilot | 536.0 ms |
| Shmuelie.Node | 344.3 ms |
| Shmuelie.DotNet | Not yet measured |
| Shmuelie.VisualStudio | Not yet measured |
| **Combined** | **1981.0 ms** |

`Shmuelie.Git`, `Shmuelie.Node`, `Shmuelie.Utilities`, and `Shmuelie.Windows`
perform predictor registration during import when their bundled predictor DLLs
are present in the built module artifacts, without eagerly importing PSReadLine
or registering `PowerShell.OnIdle` subscriptions.

## Shmuelie.Git

Git repository, worktree, status, completion, and PSReadLine prediction helpers.
**Version 0.12.2.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Git/README.md)

Highlights:

- `New-Repository` clones into a standard `<root>/<org>/<repo>/<branch>` layout.
- `Set-Repository` navigates by repository name, preferring its default-branch
  worktree and then its primary worktree, with exact branch/worktree overrides
  and repository-aware local tab completion.
- Worktree lifecycle: `New-Worktree`, `Add-Worktree`, `Set-Worktree`,
  `Remove-Worktree`, `Update-Worktrees`.
- `Get-GitStatusSummary` returns a typed status object.
- `Get-Branch` and `Get-GitTag` inspect local refs as typed objects without fetching.
- `Set-Branch` and `Remove-Branch` make branch changes explicit and support confirmation.
- `Save-GitStash` and `Restore-GitStash` save and restore changes using native Git semantics.
- `Restore-Items` preserves staged changes unless `-IncludeIndex` is specified.
- `Set-Config` writes literal local, global or system settings with confirmation.
- `Update-Worktrees -ChangedOnly` limits output to actionable worktree results.
- A bundled `WorktreePredictor.dll` suggests worktree branches, checkoutable
  local branches, and local repository/organization names for `Shmuelie.Git`
  commands (`Set-Worktree`, `Remove-Worktree`, `Move-Worktree`, `Lock-Worktree`,
  `Unlock-Worktree`, `Get-WorktreePath`, `Add-Worktree`, `Set-Branch`,
  `Remove-Branch`, `Set-Repository`, `Update-AllWorktrees`, and
  `Repair-RepositoryLayout`) using substring matching.

**Worktree navigation change:** `New-Worktree` and `Add-Worktree` now enter the
created worktree by default, like `New-Repository`, even with an explicit `-Path`.
Add `-NoSetLocation` to scripts that must stay in the caller's directory.
The temporary compatibility switch `-SetLocation` still works; explicit
`-SetLocation:$false` still stays put and can be replaced with `-NoSetLocation`.
Do not combine the two switches, even when false. Failed creation and `-WhatIf`
never change location.

`Add-Worktree` branch completion uses the source `-Path` (or its repository
aliases), not an unrelated caller repository. The `-Path` parameter on
`Set-Worktree`, `Move-Worktree` and `Remove-Worktree` instead selects an exact
registered worktree root: existing targets resolve in their own repository.
Branch-name selection stays caller-scoped and cannot be combined with target
`-Path`; deleted/prunable targets still require caller repository context.
Completion does not execute path expressions, fetch remotes or change location.

### Removing worktrees: migration

`Remove-Worktree` now removes the backing local branch after successful worktree
removal by default. This retains its previous `git branch -D` cleanup semantics,
including deletion of unmerged branches. Add `-KeepBranch` to scripts that
previously omitted `-RemoveBranch` in order to preserve unfinished work.
Existing `-RemoveBranch` calls still work, and `-RemoveBranch:$false` still keeps
the branch. Enabling both `-KeepBranch` and `-RemoveBranch` is rejected.

Worktree removal and branch deletion have separate high-impact confirmations;
`-Confirm:$false` is the explicit unattended opt-in. `-WhatIf` previews the planned
operations and changes neither resource. Detached worktrees never delete branches,
failed or declined worktree removal preserves the branch, and no remote branch
is deleted. `-Force` keeps its existing single-`--force` worktree behavior without
bypassing confirmation or escalating after a failure.

## Shmuelie.Copilot

GitHub Copilot CLI sessions, plugins, marketplaces, MCP servers, and the
`Start-Copilot` launcher. **Version 0.8.0.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Copilot/README.md)

Highlights:

- `Start-Copilot` adds session resume, a multi-session picker,
  safe git deny rules, and full Copilot CLI flag mapping.
- Typed launcher flags cover fleet mode, Auto routing preferences, repeated
  dynamic-retrieval settings, native `--no-mouse`, and Windows
  `--no-eager-powershell-resolution`. Retrieval previews stay side-effect free,
  while hidden compatibility switches `--prefer-version` and
  `--enable-reasoning-summaries` remain forwarded.
- `Start-Copilot -PassThru` returns the resolved launch plan without launching,
  so other tools can reuse the built arguments (`-DeferResume` also skips the
  resume picker so an overlay owns session selection).
- `-ChangeDir` / `-C` on `Start-Copilot` and `Get-CopilotLaunchPlan` selects the
  effective directory for sessions, branch preference, and MCP policy before
  planning. Relative paths resolve from the caller; normal plans forward an
  absolute native `-C`. Invalid directories fail before launch, and the caller's
  location is restored on success, errors, and declined confirmation.
- Path-aware MCP startup: a server's `autoConnect` value (`true`/absent, `false`,
  or an array of path globs) decides whether `Start-Copilot` enables it for the
  effective launch directory. See the module README.
- Session tools: `Get-CopilotSession`, `Resume-CopilotSession`,
  `Merge-CopilotSession`, `Compress-CopilotSession`, `Repair-CopilotSessionEvents`.
- Plugin, marketplace, and MCP management wrap the public `copilot` CLI.
- A bundled `CopilotPredictor.dll` suggests session IDs, MCP servers, plugin and
  marketplace names, and models via fuzzy local PSReadLine predictions.

## Shmuelie.Node

Node.js, nvm-windows, npm package, and Azure DevOps npm credential helpers.
**Version 0.1.5.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Node/README.md)

Highlights:

- Node version management via nvm-windows.
- `Get-NpmPackage` / `Update-NpmPackage` for global packages.
- `Update-AdoNpmToken` refreshes a token for an explicit Azure DevOps feed URL.
- Bundled `NodePredictor.dll` adds fuzzy PSReadLine command prediction for
  `Set-NodeVersion`, `Uninstall-NodeVersion`, `Remove-NodeAlias`, and
  `Update-NpmPackage` value slots, with safe quoting for scoped package names.

## Shmuelie.DotNet

User-local .NET SDK installation and canonical tool management for Windows,
Linux, and macOS.
**Version 0.2.2.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.DotNet/README.md)

Highlights:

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
  awareness for `Update-DotNetTool -Local`.
- Import requires no SDK invocation and does not load Utilities.

The four Utilities entry points forward lazily to DotNet and remain available
until Utilities 1.0. Install the dependency explicitly with
`Install-PSResource Shmuelie.DotNet`; importing Utilities does not load DotNet.
Wrappers use the sibling DotNet manifest in a source checkout, or a loaded module
or installation on `$env:PSModulePath` otherwise, without changing caller command
precedence. Missing dependencies report installation guidance. Use module-qualified
`Shmuelie.DotNet` commands in new scripts. See the module README for preserved
scope behavior.

## Shmuelie.Utilities

General developer utilities for PowerShell, .NET tools, Python packages, VS
Code, terminal recovery, and general developer workflows. **Version 0.6.2.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Utilities/README.md)

Highlights:

- Core helpers: `Test-IsElevated`, `Invoke-InLocation`, `Reset-TerminalModes`.
- Tool management for `pip`, `uv`, and VS Code extensions, plus legacy .NET tool
  entry points; `Shmuelie.DotNet` is the canonical owner of .NET tool management.
- A bundled `VsCodePredictor.dll` offers fuzzy profile/extension predictions for
  VS Code profile and extension commands without subscribing to `PowerShell.OnIdle`.

## Shmuelie.Windows

Windows-only developer utilities for installed applications, Windows Terminal,
Windows Performance Recorder, and service host processes. **Version 0.2.3.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Windows/README.md)

Highlights:

- `Get-InstalledApplications` queries Windows uninstall registry state.
- `Get-ServiceProcess` resolves a Windows service to its hosting process.
- `Get-AppInstallerApp` and `Update-AppInstallerApp` provide existing
  AppInstaller-managed application discovery and update-check requests.
- `Get-WindowsTerminalSettings` and `Get-WindowsTerminalProfile` inspect Windows Terminal configuration.
- Bundled `WindowsTerminalPredictor.dll` adds a `WindowsTerminal` PSReadLine
  predictor for fuzzy `Get-WindowsTerminalProfile -Name` suggestions, with
  optional fragment profile discovery when `-IncludeFragments` is present.
- `Start-WindowsPerformanceRecorder` and `Stop-WindowsPerformanceRecorder` wrap WPR tracing.

AppInstallManager is separate from these AppInstaller commands. Its five
unpublished commands live in the repository-local
[`Shmuelie.AppInstall.Experimental`](https://github.com/shmuelie/powershell-modules/tree/main/experimental/Shmuelie.AppInstall.Experimental)
module, outside the supported module catalog. Windows neither loads nor packages
that implementation. See [the experimental contract](appinstall.md) for the
unchanged private-capability restriction and #233 release hold.

## Shmuelie.Dsc

Class-based [DSC v3](https://learn.microsoft.com/powershell/dsc/overview)
resources for developer machine setup and `dsc` CLI wrapper cmdlets. **Version 0.3.0.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Dsc/README.md)

Highlights:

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

## Shmuelie.VisualStudio

Visual Studio discovery, MSBuild resolution, and developer shell helpers for PowerShell. **Version 0.4.0.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.VisualStudio/README.md)

Highlights:

- `Get-InstalledVsVersion` lists years with complete, launchable installations
  without a provider dependency. `-Channel Release` is the default;
  `-Channel Preview` lists only Preview installations.
- `Set-VS2017`, `Set-VS2019`, `Set-VS2022`, and `Set-VS2026` initialize the current
  session using Visual Studio's own tooling, without PSVSEnv. They retain x86
  defaults, support `-Architecture`/`-HostArchitecture` (`-Arch`/`-HostArch`),
  and honor `-WhatIf`/`-Confirm`. `-Channel Preview` explicitly selects Preview;
  an omitted channel honors `VSDEV_CHANNEL` when set, otherwise Release.
  Exact matches are reused; conflicting active toolsets fail rather than
  switching or stacking environments.
- `Resolve-MSBuild` resolves Visual Studio's real `MSBuild.exe` (not
  `dotnet msbuild`) using `vswhere`, including standalone Build Tools. Optional
  year/version-prefix and executable-architecture filters select the newest
  compatible release; the default architecture is native to the OS. Returns
  typed installation metadata or a path with `-PathOnly`, without running a
  build or changing `PATH`. Windows-only; module import remains cross-platform.
- `Start-DevShell` launches a nested `pwsh` inline with clean toolset state and
  the `VSDEV_VERSION`, `VSDEV_CHANNEL`, `VSDEV_ARCH`, and `VSDEV_HOSTARCH` handoff.
  It defaults to Release; `-Channel Preview` explicitly selects Preview without
  falling back to Release.
  Normal profiles run first, then the module initializes or reuses the exact
  requested environment. It retains amd64 defaults and the caller's filesystem
  directory without changing the parent environment. See the module README
  for profile migration examples.

## Shmuelie.PackageManagement

Provider-neutral package update orchestration. **Version 0.3.0.**
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.PackageManagement/README.md)

`Update-AllPackages` provides provider selection/exclusion, provider-specific
option tables, lazy dependency discovery, per-target `ShouldProcess`, typed
results, and optional fail-fast behavior.

See the module README for provider availability and supported options.
The Windows-only WinGet provider uses optional Microsoft.WinGet.Client and
winget.exe 1.8.1911+ dependencies. It accepts source agreements by default,
including preview discovery; package agreements require explicit Boolean opt-in.
All eight providers are implemented; unavailable integrations report `Skipped` with a reason.
Importing the core is portable and does not import optional provider modules.
The Windows-only AppInstaller adapter lazily uses compiled Shmuelie.Windows
commands with opt-in request results. Its operation-scoped outcomes report
completed update-check requests, never inferred application version changes.
