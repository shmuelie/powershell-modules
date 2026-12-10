---
title: Shmuelie PowerShell Modules
---

**[Home](index.md) · [Modules](modules.md) · [Installation](installation.md) · [Contributing](contributing.md) · [GitHub](https://github.com/shmuelie/powershell-modules)**

Independently versioned PowerShell modules for developer workflows across Git,
GitHub Copilot CLI, Node.js, .NET, Visual Studio, Dev Tunnels, and general tooling.

Each module ships its own manifest, README, changelog, package artifact,
semantic version, and release tag. Versions are not kept in lockstep, so you can
install and upgrade each module on its own.

## Modules

| Module | Description | Version |
|---|---|---|
| [Shmuelie.Git](modules.md#shmuelie-git) | Git worktrees, layout, status, completion, and prediction | 0.12.1 |
| [Shmuelie.Copilot](modules.md#shmuelie-copilot) | Copilot CLI sessions, plugins, marketplaces, MCP, and launcher | 0.7.5 |
| [Shmuelie.Node](modules.md#shmuelie-node) | Node.js, nvm-windows, npm, and ADO npm credentials | 0.1.5 |
| [Shmuelie.DotNet](modules.md#shmuelie-dotnet) | User-local .NET SDK installation and tool management | 0.2.2 |
| [Shmuelie.Utilities](modules.md#shmuelie-utilities) | Python, VS Code, terminal helpers, and legacy .NET tool entry points | 0.6.2 |
| [Shmuelie.Windows](modules.md#shmuelie-windows) | Windows-only installed-apps, Terminal, WPR, and service helpers | 0.2.3 |
| [Shmuelie.Dsc](modules.md#shmuelie-dsc) | DSC v3 resources for setup: modules, files/directories, symlinks, Copilot, NuGet, Python, and Windows setup | 0.2.1 |
| [Shmuelie.VisualStudio](modules.md#shmuelie-visualstudio) | Visual Studio discovery, current-session initialization, MSBuild resolution, and nested developer shells | 0.4.0 |
| [Shmuelie.PackageManagement](modules.md#shmuelie-packagemanagement) | Package update orchestration; see the module README for provider availability | 0.3.0 |
| [Shmuelie.DevTunnel](modules.md#shmuelie-devtunnel) | Microsoft devtunnel CLI accounts, tunnels, hosting, ports, access, and diagnostics | 0.1.0 |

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
