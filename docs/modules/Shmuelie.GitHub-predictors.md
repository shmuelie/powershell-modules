---
title: Shmuelie.GitHub Command Predictor
description: Reference for GitHubPredictor, the compiled PSReadLine command predictor bundled with Shmuelie.GitHub.
---

# Shmuelie.GitHub Command Predictor

`Shmuelie.GitHub` bundles a compiled [PSReadLine](https://learn.microsoft.com/powershell/module/psreadline/) command predictor (`GitHubPredictor.dll`) that provides cross-platform inline and list predictions for `gh` CLI subcommands/actions as well as authenticated accounts, hosts, and branches on `Shmuelie.GitHub` cmdlets and native `gh` commands.

**Module:** [Shmuelie.GitHub](Shmuelie.GitHub.md) · **Assembly:** `bin/GitHubPredictor.dll` · **Source:** [`modules/Shmuelie.GitHub/Predictor/GitHubPredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.GitHub/Predictor/GitHubPredictor.cs)

## Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `GitHub` |
| Subsystem GUID | `4b8c7d2e-91a3-4f6c-b5e0-2d9f8a1c6e43` |
| Assembly | `bin/GitHubPredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine) |

## Targeted Commands and Parameter Slots

| Commands | Parameter / Slot | Suggested Values |
|---|---|---|
| `Shmuelie.GitHub` cmdlets accepting `-Account`, native `gh` / `gh.exe` `--user` / `-u` | `-Account`, `--user`, `-u` | Authenticated GitHub CLI account logins from `gh auth status --json hosts` |
| `Shmuelie.GitHub` cmdlets accepting `-Hostname`, native `gh` / `gh.exe` `--hostname` / `-h` | `-Hostname`, `--hostname`, `-h` | Configured GitHub CLI hostnames (defaults to `github.com`) |
| `Sync-GitHubFork`, `Get-GitHubPullRequest`, `New-GitHubPullRequest`, `Set-GitHubPullRequest`, `Get-GitHubWorkflowRun`, `Start-GitHubWorkflow` | `-Branch`, `-Base`, `-Head`, `-Ref` | Local Git branch names from `git for-each-ref` |
| Native `gh` / `gh.exe` | Subcommand & action slots | Top-level `gh` subcommands (`pr`, `issue`, `repo`, `auth`, `run`, `workflow`, `release`, `label`, `api`, etc.) and common subcommand actions |

## Matching and Quoting Rules

- **Matching:** Case-insensitive substring matching against the current fragment; restricts activation to single-command pipelines without redirections.
- **Quoting:** Validates bare-word safety via PowerShell's AST parser and escapes values containing whitespace or PowerShell metacharacters as safe single-quoted literal arguments (`'` doubled to `''`).

## Data Sources, Caching, and Refresh

- **Zero import-time side effects:** No `gh` or `git` process launches or network calls occur at `Import-Module` time.
- **Lazy background cache:** Refreshes authenticated accounts/hosts (`gh auth status --json hosts`) and local Git branches (`git for-each-ref`) asynchronously on first prediction with a 60-second TTL and atomic non-overlapping guard (`Interlocked.CompareExchange`).
- **No `PowerShell.OnIdle`:** Never subscribes to `PowerShell.OnIdle` or mutates caller runspaces.
- **Fail-closed:** Missing CLIs, unauthenticated state, timeouts, or malformed output return no suggestions without throwing.

## Lifecycle

- Automatically registered on `Import-Module Shmuelie.GitHub` when `bin/GitHubPredictor.dll` is present and subsystem GUID `4b8c7d2e-91a3-4f6c-b5e0-2d9f8a1c6e43` is not already registered.
- Preserves any caller-owned pre-registered predictor instance.
- Unregisters and cleans up module-owned registration automatically via `OnRemove` on `Remove-Module Shmuelie.GitHub`, and fails closed when the predictor DLL is absent.
