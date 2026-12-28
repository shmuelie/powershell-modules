---
title: Shmuelie.Copilot
description: PowerShell cmdlets for GitHub Copilot CLI sessions, plugins, marketplaces, MCP servers, and the Start-Copilot launcher.
---

# Shmuelie.Copilot

GitHub Copilot CLI sessions, plugins, marketplaces, MCP servers, and the
`Start-Copilot` launcher.

**Version:** 0.11.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Copilot/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Copilot/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.Copilot
Import-Module Shmuelie.Copilot
```

## Highlights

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

## Interactive Capabilities Reference

- [Command Predictor (`CopilotPredictor`)](Shmuelie.Copilot-predictors.md)
- [Argument Completers](Shmuelie.Copilot-completers.md)
