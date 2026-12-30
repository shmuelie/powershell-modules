---
title: Shmuelie.GitHub
description: Cross-platform PowerShell wrappers for GitHub CLI (gh) accounts, repositories, issues, pull requests, releases, and Actions workflows.
---

# Shmuelie.GitHub

Cross-platform PowerShell 7.4+ wrappers for common GitHub developer workflows
backed by the official GitHub CLI (`gh`).

**Version:** 0.1.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.GitHub/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.GitHub/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.GitHub
Import-Module Shmuelie.GitHub
```

## Overview

Provides typed, pipeline-friendly cmdlets for authenticated `gh` accounts,
repositories, fork discovery and strict fast-forward upstream sync, issues,
labels, milestones, pull requests, status checks, releases, and GitHub Actions
workflows and runs.

Importing `Shmuelie.GitHub` performs no `gh` process execution or network calls.
Per-command `-Account` selection resolves an ephemeral token via `gh auth token`
and applies it via process-scoped `GH_TOKEN` inside `try`/`finally` without
mutating global `gh` account state or logging credentials. All state-changing
commands support `-WhatIf` and `-Confirm`.

## Additional Reference

- [Command Predictor (`GitHubPredictor`)](Shmuelie.GitHub-predictors.md)
- [Argument Completers (`gh` CLI and parameters)](Shmuelie.GitHub-completers.md)
