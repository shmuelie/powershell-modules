---
title: Shmuelie.PackageManagement
description: Provider-neutral PowerShell package update orchestration across supported package managers.
---

# Shmuelie.PackageManagement

Provider-neutral package update orchestration.

**Version:** 0.4.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.PackageManagement/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.PackageManagement/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.PackageManagement
Import-Module Shmuelie.PackageManagement
```

## Overview

`Update-AllPackages` provides provider selection/exclusion, provider-specific
option tables, lazy dependency discovery, per-target `ShouldProcess`, typed
results, and optional fail-fast behavior.

See the module README for provider availability and supported options.
The Windows-only WinGet provider uses optional Microsoft.WinGet.Client and
winget.exe 1.8.1911+ dependencies. It accepts source agreements by default,
including preview discovery; package agreements require explicit Boolean opt-in.
All ten providers are implemented; unavailable integrations report `Skipped` with a reason.
Importing the core is portable and does not import optional provider modules.
The cross-platform `Rust` provider updates outdated `rustup` toolchains and
`cargo`-installed binaries (preferring `cargo-install-update` when available, or
plain crates.io fallback installs otherwise).
The cross-platform `Copilot` provider updates the GitHub Copilot CLI with an
explicit channel (`stable` or `prerelease`, default `stable`) and managed
installed Copilot plugins (using `Shmuelie.Copilot` lazily when available).
The Windows-only AppInstaller adapter lazily uses compiled Shmuelie.Windows
commands with opt-in request results. Its operation-scoped outcomes report
completed update-check requests, never inferred application version changes.

## Interactive Capabilities Reference

- [Argument Completers](Shmuelie.PackageManagement-completers.md)
