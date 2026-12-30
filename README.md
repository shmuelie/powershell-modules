# Shmuelie PowerShell Modules

Independently versioned PowerShell modules for Git, GitHub Copilot CLI, Node.js,
.NET, Visual Studio, Dev Tunnels, and general developer tooling.

```powershell
Install-PSResource Shmuelie.Git
Install-PSResource Shmuelie.Copilot
Install-PSResource Shmuelie.Node
Install-PSResource Shmuelie.DotNet
Install-PSResource Shmuelie.Utilities
Install-PSResource Shmuelie.Windows
Install-PSResource Shmuelie.Dsc
Install-PSResource Shmuelie.VisualStudio
Install-PSResource Shmuelie.PackageManagement
Install-PSResource Shmuelie.DevTunnel
```

Released modules are also mirrored to the GitHub Packages NuGet feed
(`https://nuget.pkg.github.com/shmuelie/index.json`); see
[Installation & build](docs/installation.md#github-packages-nuget-feed) for
setup instructions.

## Modules

| Module | Focus |
|---|---|
| [Shmuelie.Git](docs/modules/Shmuelie.Git.md) | Git worktrees, layout, status, completion, and prediction |
| [Shmuelie.GitHub](docs/modules/Shmuelie.GitHub.md) | GitHub CLI (`gh`) accounts, repositories, issues, pull requests, releases, and Actions |
| [Shmuelie.Copilot](docs/modules/Shmuelie.Copilot.md) | Copilot CLI sessions, plugins, marketplaces, MCP, and launcher |
| [Shmuelie.Node](docs/modules/Shmuelie.Node.md) | Node.js, nvm-windows, npm, and ADO npm credentials |
| [Shmuelie.DotNet](docs/modules/Shmuelie.DotNet.md) | User-local .NET SDK installation and tool management |
| [Shmuelie.Utilities](docs/modules/Shmuelie.Utilities.md) | Python, VS Code, terminal helpers, and legacy .NET tool entry points |
| [Shmuelie.Windows](docs/modules/Shmuelie.Windows.md) | Windows-only installed-apps, Terminal, WPR, and service helpers |
| [Shmuelie.WinRT](docs/modules/Shmuelie.WinRT.md) | Windows-only helpers for safely awaiting and converting WinRT async APIs |
| [Shmuelie.MicrosoftStore](docs/modules/Shmuelie.MicrosoftStore.md) | Windows-only wrappers for the public Microsoft Store CLI (`store.exe`) |
| [Shmuelie.Dsc](docs/modules/Shmuelie.Dsc.md) | DSC v3 resources for developer setup and `dsc` CLI wrapper cmdlets with native `Write-Progress` |
| [Shmuelie.VisualStudio](docs/modules/Shmuelie.VisualStudio.md) | Visual Studio discovery, current-session initialization, MSBuild resolution, and nested developer shells |
| [Shmuelie.PackageManagement](docs/modules/Shmuelie.PackageManagement.md) | Package update orchestration; see the module README for provider availability |
| [Shmuelie.DevTunnel](docs/modules/Shmuelie.DevTunnel.md) | Microsoft devtunnel CLI accounts, tunnels, ports, access, hosting, and diagnostics |
| [Shmuelie.Tui](docs/modules/Shmuelie.Tui.md) | Cross-platform zero-dependency VT/ANSI interactive filterable TUI selector |
| [Shmuelie.Tui.Spectre](docs/modules/Shmuelie.Tui.Spectre.md) | Cross-platform `Spectre.Console` rich markup, composable widgets, progress/status/live displays, and interactive prompts |

## Documentation

- [Unpublished AppInstallManager development](experimental/Shmuelie.AppInstall.Experimental/README.md)
  is separate from the supported module catalog; its support and release hold
  remains in effect.
- [Overview](docs/index.md)
- [Modules](docs/modules/index.md)
- [Installation & build](docs/installation.md)
- [Contributing](docs/contributing.md)
