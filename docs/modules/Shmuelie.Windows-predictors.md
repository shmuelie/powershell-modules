---
title: Shmuelie.Windows Command Predictors
description: Reference for WindowsTerminalPredictor and WindowsCliPredictor bundled with Shmuelie.Windows.
---

# Shmuelie.Windows Command Predictors

`Shmuelie.Windows` bundles two compiled Windows-only PSReadLine command predictors:

1. **`WindowsTerminal`** (`WindowsTerminalPredictor.dll`) — predicts Windows Terminal profile names for `Get-WindowsTerminalProfile`.
2. **`WindowsCli`** (`WindowsCliPredictor.dll`) — predicts subcommands, flags, and dynamic local system targets for 13 native Windows CLI tools, and also backs the module's [native CLI tab completers](Shmuelie.Windows-completers.md).

**Module:** [Shmuelie.Windows](Shmuelie.Windows.md) · **Platform:** Windows only (PowerShell 7.4+ with PSReadLine)

---

## 1. `WindowsTerminal` (`WindowsTerminalPredictor.dll`)

**Source:** [`modules/Shmuelie.Windows/Predictor/WindowsTerminalPredictor.cs`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Windows/Predictor/WindowsTerminalPredictor.cs)

### Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `WindowsTerminal` |
| Subsystem GUID | `7c57f8e0-a8c0-4b89-b9e3-1d3d4d1f319f` |
| Assembly | `bin/WindowsTerminalPredictor.dll` |
| Platform | Windows only |

### Targeted Commands and Parameter Slots

| Command | Parameter / Slot | Suggested Values |
|---|---|---|
| `Get-WindowsTerminalProfile` | `-Name` (and positional slot) | Local Windows Terminal profile names from `settings.json` (plus JSON fragments when `-IncludeFragments` is present) |

### Matching, Data Sources, and Caching

- **Matching & quoting:** Case-insensitive substring matching; escapes profile names containing spaces or PowerShell metacharacters as single-quoted literals.
- **Data sources:** Read-only JSON parsing (allowing comments and trailing commas) of local Stable (`Microsoft.WindowsTerminal_8wekyb3d8bbwe`) and Preview (`Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe`) `settings.json` and Windows Terminal fragment directories.
- **Cache TTL:** Separate 30-second caches for settings-only vs fragment-inclusive profile lists; exposes `WindowsTerminalCommandPredictor.InvalidateCache()`.

---

## 2. `WindowsCli` (`WindowsCliPredictor.dll`)

**Source:** [`modules/Shmuelie.Windows/Predictor/WindowsCli/`](https://github.com/shmuelie/powershell-modules/tree/main/modules/Shmuelie.Windows/Predictor/WindowsCli)

### Subsystem Identity

| Property | Value |
|---|---|
| Subsystem Name | `WindowsCli` |
| Subsystem GUID | `9a4c6e12-5d83-4b29-8f1a-2e7b3c90d41e` |
| Assembly | `bin/WindowsCliPredictor.dll` |
| Platform | Windows only |

### Targeted Native Windows CLI Commands (13)

| CLI Group | Commands | Predicted Subcommands, Flags, and Dynamic Local Values |
|---|---|---|
| **WSL & Terminal** | `wsl` / `wsl.exe`, `wt` / `wt.exe` | WSL subcommands (`--list`, `--distribution`, `--terminate`, `--unregister`, `--export`, `--import`, `--mount`) and installed local WSL distros; Windows Terminal subcommands (`new-tab`, `split-pane`, `focus-tab`, `move-focus`), flags (`-p`, `-d`, `-w`), and local WT profile names. |
| **Services & Processes** | `sc.exe` (never bare `sc`), `net` / `net.exe`, `taskkill` / `taskkill.exe`, `tasklist` / `tasklist.exe` | Service control verbs (`query`, `qc`, `start`, `stop`, `config`) and local Windows service names; `net` service/share/user subcommands; process image names (`/IM`) and PIDs (`/PID`) plus filter expressions (`/FI`). |
| **Registry, Tasks & Networking** | `reg` / `reg.exe`, `schtasks` / `schtasks.exe`, `netsh` / `netsh.exe` | Registry verbs (`query`, `add`, `delete`, `export`, `import`) and root hives (`HKLM`, `HKCU`, `HKCR`, `HKU`, `HKCC`); scheduled task verbs and local task paths; `netsh` contexts (`interface`, `wlan`, `advfirewall`, `http`, `winsock`, `portproxy`) and sub-verbs. |
| **File Security & Servicing** | `robocopy` / `robocopy.exe`, `icacls` / `icacls.exe`, `certutil` / `certutil.exe`, `dism` / `dism.exe` | Copy/mirror/retry/logging flags for `robocopy`; permission/inheritance flags (`/grant`, `/deny`, `/remove`, `/inheritance`) and well-known principals for `icacls`; hash algorithms (`-hashfile`) and certificate store names for `certutil`; image servicing switches (`/Online`, `/Cleanup-Image`, `/RestoreHealth`, `/Enable-Feature`) for `dism`. |

### Matching, Data Sources, and Caching

- **Matching & quoting:** Case-insensitive substring matching with safe PowerShell literal quoting via `CliFormatting`.
- **Data sources:** Read-only local Windows APIs/registry/settings discovery (WSL registry distros, WT `settings.json`, SCM service list, running processes, local scheduled tasks/interfaces). Zero network calls or system mutations.
- **No `PowerShell.OnIdle`:** Neither predictor subscribes to `PowerShell.OnIdle`.

## Lifecycle

- Automatically registered on `Import-Module Shmuelie.Windows` on Windows when their compiled DLLs exist under `bin/` and their subsystem GUIDs are not already registered.
- Preserves caller-owned pre-registered predictors and cleans up module-owned registrations on `Remove-Module Shmuelie.Windows`.
