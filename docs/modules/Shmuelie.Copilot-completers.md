---
title: Shmuelie.Copilot Argument Completers
description: Parameter tab completion reference for Shmuelie.Copilot commands.
---

# Shmuelie.Copilot Argument Completers

`Shmuelie.Copilot` registers parameter argument completers via `Register-ArgumentCompleter` in `Shmuelie.Copilot.psm1` and `[ArgumentCompleter(...)]` attributes on exported command parameters.

**Module:** [Shmuelie.Copilot](Shmuelie.Copilot.md) · **Platform:** Cross-platform (PowerShell 7.4+)

## Parameter Completers

| Commands | Parameter | Completed Values & Data Source | Registration |
|---|---|---|---|
| [Get-CopilotSession](Shmuelie.Copilot/Get-CopilotSession.md), [Select-CopilotSession](Shmuelie.Copilot/Select-CopilotSession.md), [Remove-CopilotSession](Shmuelie.Copilot/Remove-CopilotSession.md), [Rename-CopilotSession](Shmuelie.Copilot/Rename-CopilotSession.md), [Resume-CopilotSession](Shmuelie.Copilot/Resume-CopilotSession.md), [Merge-CopilotSession](Shmuelie.Copilot/Merge-CopilotSession.md), [Compress-CopilotSession](Shmuelie.Copilot/Compress-CopilotSession.md), [Repair-CopilotSessionEvents](Shmuelie.Copilot/Repair-CopilotSessionEvents.md) | `-Id` | Local Copilot session directory IDs under `<CopilotHome>/.copilot/session-state`, prefix-filtered by the typed token | `Register-ArgumentCompleter` (`Shmuelie.Copilot.psm1`) |
| [Start-Copilot](Shmuelie.Copilot/Start-Copilot.md), [Get-CopilotLaunchPlan](Shmuelie.Copilot/Get-CopilotLaunchPlan.md) | `-ResumeSession` | Local Copilot session IDs from `<CopilotHome>/.copilot/session-state` with summary tooltips | `[ArgumentCompleter(...)]` |
| [Start-Copilot](Shmuelie.Copilot/Start-Copilot.md), [Get-CopilotLaunchPlan](Shmuelie.Copilot/Get-CopilotLaunchPlan.md) | `-Model` | Supported Copilot CLI model identifiers (`auto`, Claude, and GPT model slugs) plus local config defaults | `[ArgumentCompleter(...)]` |
| [Start-Copilot](Shmuelie.Copilot/Start-Copilot.md), [Get-CopilotLaunchPlan](Shmuelie.Copilot/Get-CopilotLaunchPlan.md) | `-AutoTier` | Supported Copilot CLI Auto routing tiers | `[ArgumentCompleter(...)]` |
| [Start-Copilot](Shmuelie.Copilot/Start-Copilot.md), [Get-CopilotLaunchPlan](Shmuelie.Copilot/Get-CopilotLaunchPlan.md) | `-DynamicRetrieval` | Supported dynamic-retrieval toggle values | `[ArgumentCompleter(...)]` |

## Behavior and Guarantees

- **Read-only local inspection:** All completers read only local filesystem state under the active Copilot home (`$env:COPILOT_HOME` or `~/.copilot`); no network requests, Copilot CLI launches, or session mutations occur during tab completion.
- **Fail-closed:** Missing session directories or unreadable metadata return no completions instead of throwing interactive errors.
- See also [Shmuelie.Copilot Command Predictor](Shmuelie.Copilot-predictors.md) for inline PSReadLine predictions across sessions, MCP servers, plugins, marketplaces, and models.
