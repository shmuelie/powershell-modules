---
title: Modules
description: Catalog overview and versions of all independently versioned Shmuelie PowerShell modules.
---

# Modules

Each module is self-contained and independently versioned.

| Module | Description | Version |
|---|---|---|
| [Shmuelie.Copilot](Shmuelie.Copilot.md) | Copilot CLI sessions, plugins, marketplaces, MCP, and launcher | 0.11.0 |
| [Shmuelie.DevTunnel](Shmuelie.DevTunnel.md) | Microsoft devtunnel CLI accounts, tunnels, hosting, ports, access, and diagnostics | 0.2.1 |
| [Shmuelie.DotNet](Shmuelie.DotNet.md) | User-local .NET SDK installation and tool management | 0.3.1 |
| [Shmuelie.Dsc](Shmuelie.Dsc.md) | DSC v3 resources for developer setup and `dsc` CLI wrapper cmdlets with native `Write-Progress` | 0.5.3 |
| [Shmuelie.Git](Shmuelie.Git.md) | Git worktrees, layout, status, completion, and prediction | 0.13.1 |
| [Shmuelie.GitHub](Shmuelie.GitHub.md) | GitHub CLI (`gh`) accounts, repositories, issues, pull requests, releases, and Actions | 0.1.0 |
| [Shmuelie.MicrosoftStore](Shmuelie.MicrosoftStore.md) | Windows-only wrappers for the public Microsoft Store CLI (`store.exe`) | 0.1.0 |
| [Shmuelie.Node](Shmuelie.Node.md) | Node.js, nvm-windows, npm, and ADO npm credentials | 0.2.1 |
| [Shmuelie.PackageManagement](Shmuelie.PackageManagement.md) | Package update orchestration; see the module README for provider availability | 0.4.0 |
| [Shmuelie.Tui](Shmuelie.Tui.md) | Cross-platform zero-dependency VT/ANSI interactive filterable TUI selector | 0.1.0 |
| [Shmuelie.Tui.Spectre](Shmuelie.Tui.Spectre.md) | Cross-platform `Spectre.Console` rich markup, composable widgets, progress/status/live displays, and prompts | 0.1.0 |
| [Shmuelie.Utilities](Shmuelie.Utilities.md) | Python, VS Code, terminal helpers, and legacy .NET tool entry points | 0.10.0 |
| [Shmuelie.VisualStudio](Shmuelie.VisualStudio.md) | Visual Studio discovery, current-session initialization, MSBuild resolution, and nested developer shells | 0.4.1 |
| [Shmuelie.Windows](Shmuelie.Windows.md) | Windows-only installed-apps, Terminal, WPR, and service helpers | 0.4.1 |
| [Shmuelie.WinRT](Shmuelie.WinRT.md) | Windows-only helpers for safely awaiting and converting WinRT async APIs | 0.2.0 |

## Import startup cost

The modules use a thin `.psm1` loader that dot-sources `Private/` and `Public/`
`.ps1` files automatically. On a Windows PowerShell 7.4+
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
