---
title: Shmuelie.Utilities Command Predictors
description: Reference for VsCodePredictor and UtilitiesCliPredictor bundled with Shmuelie.Utilities.
---

# Shmuelie.Utilities Command Predictors

`Shmuelie.Utilities` bundles two compiled PSReadLine command predictors:

1. **`VsCode`** (`VsCodePredictor.dll`) — predicts VS Code user profiles and installed extension IDs for `Shmuelie.Utilities` VS Code cmdlets.
2. **`UtilitiesCli`** (`UtilitiesCliPredictor.dll`) — predicts subcommands, flags, hosts, keys, and arguments for cross-platform native CLI tools (OpenSSH, `tar`, and `curl`), and also backs the module's [native CLI tab completers](Shmuelie.Utilities-completers.md).

**Module:** [Shmuelie.Utilities](Shmuelie.Utilities.md)

---

## 1. `VsCode` (`VsCodePredictor.dll`)

**Source:** [`modules/Shmuelie.Utilities/Predictor/VsCodePredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Utilities/Predictor/VsCodePredictor.cs)

### Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `VsCode` |
| Subsystem GUID | `c6f47c82-5d7e-4d03-9d8f-92854f9f09f1` |
| Assembly | `bin/VsCodePredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine) |

### Targeted Commands and Parameter Slots

| Commands | Parameter / Slot | Suggested Values |
|---|---|---|
| `Start-VsCode`, `Start-VsCodeChat` | `-Profile` | Local VS Code user profile names |
| `Update-VsCodeExtension`, `Uninstall-VsCodeExtension` | `-Id` / `-Name` | Installed VS Code extension IDs (scoped to `-Profile` when supplied) |

### Matching, Data Sources, and Caching

- **Matching & quoting:** Case-insensitive substring matching with deduplication and safe PowerShell literal quoting (prevents command execution from crafted profile/extension names).
- **Data sources:** Reads local VS Code `globalStorage/storage.json` profile metadata and installed extension directories/CLI lists. Read-only, no network access.
- **Cache TTL & invalidation:** 30-second background cache; `Install-VsCodeExtension`, `Uninstall-VsCodeExtension`, and `Update-VsCodeExtension` invoke `VsCodeCommandPredictor.InvalidateCache()` after successful mutations.

---

## 2. `UtilitiesCli` (`UtilitiesCliPredictor.dll`)

**Source:** [`modules/Shmuelie.Utilities/Predictor/UtilitiesCli/`](https://github.com/shmuelie/powershell-modules/tree/main/modules/Shmuelie.Utilities/Predictor/UtilitiesCli)

### Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `UtilitiesCli` |
| Subsystem GUID | `3f7a2c91-8b4e-4d61-a21f-6e9c4b0d1f58` |
| Assembly | `bin/UtilitiesCliPredictor.dll` |
| Platform | Cross-platform (PowerShell 7.4+ with PSReadLine) |

### Targeted Native CLI Commands

| CLI Group | Commands (with or without `.exe`) | Predicted Slots and Patterns |
|---|---|---|
| **OpenSSH** | `ssh`, `scp`, `sftp`, `ssh-add`, `ssh-keygen` | Host aliases from `~/.ssh/config` (with cycle-safe `Include` expansion), unhashed `~/.ssh/known_hosts` hostnames, `~/.ssh` key filenames (`-i`, `-f`), SSH options (`-o`), cipher/MAC/key types (`-t`), and common flags. Fails closed on passphrase flags and remote paths. |
| **tar** | `tar` | Bundled short flags (`-xvf`, `-czf`, `-tvf`) and separated flags (`--extract`, `--create`, `--list`, `--file`, `--directory`, `--format`), prioritizing matching archive files and directories for `-f`/`-C`. |
| **curl** | `curl` | HTTP methods (`-X`/`--request`), common headers (`-H`/`--header`), `@file` payload paths (`-d`/`--data*`/`-F`), output/redirect/TLS options. Fails closed on credential flags (`-u`, `--user`, `--oauth2-bearer`) so secrets are never suggested. |

### Matching, Data Sources, and Caching

- **Matching & quoting:** Case-insensitive substring matching with safe literal PowerShell quoting via `CliFormatting`.
- **Data sources:** Local read-only inspection of `~/.ssh/config`, `~/.ssh/known_hosts`, `~/.ssh` filenames (never reads private key contents), and current working directory entries. Zero network calls.
- **No `PowerShell.OnIdle`:** Neither predictor subscribes to `PowerShell.OnIdle`.

## Lifecycle

- Both predictors register automatically on `Import-Module Shmuelie.Utilities` when their compiled DLLs exist under `bin/` and their subsystem GUIDs are not already registered.
- Pre-existing caller-owned predictors are preserved; module-owned registrations are cleanly removed on `Remove-Module Shmuelie.Utilities`.
