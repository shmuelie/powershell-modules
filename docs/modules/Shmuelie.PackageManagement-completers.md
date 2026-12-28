---
title: Shmuelie.PackageManagement Argument Completers
description: Parameter tab completion reference for Shmuelie.PackageManagement commands.
---

# Shmuelie.PackageManagement Argument Completers

`Shmuelie.PackageManagement` attaches `[ArgumentCompleter(...)]` attributes to provider-selection parameters on `Update-AllPackages`.

**Module:** [Shmuelie.PackageManagement](Shmuelie.PackageManagement.md) · **Platform:** Cross-platform (PowerShell 7.4+)

## Parameter Completers

| Command | Parameters | Completed Values & Data Source | Registration |
|---|---|---|---|
| [Update-AllPackages](Shmuelie.PackageManagement/Update-AllPackages.md) | `-Provider`, `-ExcludeProvider` | Registered package-provider names discovered dynamically from `Shmuelie.PackageManagement`'s provider registry, prefix-matched against the typed token | `[ArgumentCompleter(...)]` |

## Behavior and Guarantees

- **Read-only local lookup:** Enumerates only registered provider metadata in memory without invoking external package managers, checking remote feeds, or triggering updates.
- **Fail-closed:** Returns no suggestions if provider metadata cannot be queried.
