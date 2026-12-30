---
_layout: landing
title: Shmuelie PowerShell Modules
description: Independently versioned PowerShell 7.4+ modules for Git, GitHub Copilot CLI, Node.js, .NET, Visual Studio, DSC v3, Dev Tunnels, and developer tooling.
---

# Shmuelie PowerShell Modules

Independently versioned PowerShell modules for developer workflows across Git,
GitHub Copilot CLI, Node.js, .NET, Visual Studio, Dev Tunnels, and general tooling.

Each module ships its own manifest, README, changelog, package artifact,
semantic version, and release tag. Versions are not kept in lockstep, so you can
install and upgrade each module on its own.

## Modules

| Module | Description | Version |
|---|---|---|
| [Shmuelie.Git](modules/Shmuelie.Git.md) | Git worktrees, layout, status, completion, and prediction | 0.13.1 |
| [Shmuelie.GitHub](modules/Shmuelie.GitHub.md) | GitHub CLI (`gh`) accounts, repositories, issues, pull requests, releases, and Actions | 0.1.0 |
| [Shmuelie.Copilot](modules/Shmuelie.Copilot.md) | Copilot CLI sessions, plugins, marketplaces, MCP, and launcher | 0.11.0 |
| [Shmuelie.Node](modules/Shmuelie.Node.md) | Node.js, nvm-windows, npm, and ADO npm credentials | 0.2.1 |
| [Shmuelie.DotNet](modules/Shmuelie.DotNet.md) | User-local .NET SDK installation and tool management | 0.3.1 |
| [Shmuelie.Utilities](modules/Shmuelie.Utilities.md) | Python, VS Code, terminal helpers, and legacy .NET tool entry points | 0.10.0 |
| [Shmuelie.Windows](modules/Shmuelie.Windows.md) | Windows-only installed-apps, Terminal, WPR, and service helpers | 0.4.1 |
| [Shmuelie.Dsc](modules/Shmuelie.Dsc.md) | DSC v3 resources for developer setup and `dsc` CLI wrapper cmdlets with native `Write-Progress` | 0.5.3 |
| [Shmuelie.VisualStudio](modules/Shmuelie.VisualStudio.md) | Visual Studio discovery, current-session initialization, MSBuild resolution, and nested developer shells | 0.4.1 |
| [Shmuelie.PackageManagement](modules/Shmuelie.PackageManagement.md) | Package update orchestration; see the module README for provider availability | 0.4.0 |
| [Shmuelie.DevTunnel](modules/Shmuelie.DevTunnel.md) | Microsoft devtunnel CLI accounts, tunnels, hosting, ports, access, and diagnostics | 0.2.1 |
| [Shmuelie.Tui](modules/Shmuelie.Tui.md) | Cross-platform zero-dependency VT/ANSI interactive filterable TUI selector | 0.1.0 |
| [Shmuelie.Tui.Spectre](modules/Shmuelie.Tui.Spectre.md) | Cross-platform `Spectre.Console` rich markup, composable widgets, progress/status/live displays, and prompts | 0.1.0 |
| [Shmuelie.WinRT](modules/Shmuelie.WinRT.md) | Windows-only helpers for safely awaiting and converting WinRT async APIs | 0.2.0 |
| [Shmuelie.MicrosoftStore](modules/Shmuelie.MicrosoftStore.md) | Windows-only wrappers for the public Microsoft Store CLI (`store.exe`) | 0.1.0 |

## Quick start

```powershell
Install-PSResource Shmuelie.Git
Import-Module Shmuelie.Git
```

See the [installation guide](installation.md) for gallery status, updates, and
building from source.

## Public by design

These modules are for public distribution and exclude internal-only tooling,
private endpoints, organization-specific systems, and credentials. The build
scans sources and documentation for forbidden markers. See the
[contribution guide](contributing.md).
