---
title: Shmuelie.Windows Argument Completers
description: Parameter and native CLI argument completers in Shmuelie.Windows.
---

# Shmuelie.Windows Argument Completers

`Shmuelie.Windows` provides both PowerShell parameter completers and native CLI
tab completers.

## WPR profile alias parameter completers

Registered WPR profile aliases are completed for these parameters:

| Command | Parameter | Behavior |
|---|---|---|
| `Start-WindowsPerformanceRecorder` | `-PerformanceProfile` (`-Profile`) | Suggests registered alias names from the JSON alias store. |
| `Get-WindowsPerformanceRecorderProfile` | `-Name` | Suggests registered alias names while still supporting wildcard filters. |
| `Unregister-WindowsPerformanceRecorderProfile` | `-Name` | Suggests registered alias names for remove operations. |

Alias-completion suggestions are sourced from the same alias store used by
`Start-WindowsPerformanceRecorder`: `SHMUELIE_WPR_PROFILES_PATH` when set, else
`%LOCALAPPDATA%\Shmuelie.Windows\wpr-profiles.json` on Windows, with
`$XDG_CONFIG_HOME/Shmuelie.Windows/wpr-profiles.json` or
`$HOME/.config/Shmuelie.Windows/wpr-profiles.json` fallback.

## Native Windows CLI completers (13 commands)

On Windows, `Shmuelie.Windows` also registers native CLI tab completers (`Register-ArgumentCompleter -Native`) for 13 built-in Windows command-line tools backed by `WindowsCliPredictor.dll`.

**Module:** [Shmuelie.Windows](Shmuelie.Windows.md) · **Platform:** Windows only (PowerShell 7.4+) · **Source:** [`modules/Shmuelie.Windows/Private/NativeCliTabCompletion.ps1`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Windows/Private/NativeCliTabCompletion.ps1)

## Registered Native CLI Commands (13)

| CLI | Registered Names | Completed Subcommands, Flags, and Dynamic Local Values |
|---|---|---|
| **WSL** | `wsl`, `wsl.exe` | Subcommands (`--list`, `--distribution`, `-d`, `--terminate`, `-t`, `--unregister`, `--export`, `--import`, `--mount`, `--shutdown`, `--status`, `--update`) and locally installed WSL distribution names |
| **Windows Terminal** | `wt`, `wt.exe` | Subcommands (`new-tab`, `nt`, `split-pane`, `sp`, `focus-tab`, `ft`, `move-focus`, `mf`), flags (`-p`, `-d`, `-w`, `-M`, `-F`), and local Windows Terminal profile names from `settings.json` |
| **Service Control** | `sc.exe` *(bare `sc` intentionally excluded)* | Verbs (`query`, `queryex`, `qc`, `start`, `stop`, `pause`, `continue`, `config`, `description`, `failure`, `delete`) and local Windows service names from SCM. **Note:** bare `sc` is intentionally not registered because PowerShell defines `sc` as a built-in alias for `Set-Content`. |
| **Net** | `net`, `net.exe` | Subcommands (`start`, `stop`, `pause`, `continue`, `use`, `share`, `user`, `localgroup`, `view`, `accounts`, `session`, `statistics`) and local Windows service names for service verbs |
| **Taskkill** | `taskkill`, `taskkill.exe` | Switches (`/IM`, `/PID`, `/F`, `/T`, `/FI`) with running local process image names and PIDs |
| **Tasklist** | `tasklist`, `tasklist.exe` | Switches (`/FI`, `/FO`, `/M`, `/SVC`, `/V`, `/NH`) with output formats (`TABLE`, `LIST`, `CSV`) and filter keys |
| **Registry** | `reg`, `reg.exe` | Verbs (`query`, `add`, `delete`, `copy`, `save`, `restore`, `load`, `unload`, `compare`, `export`, `import`, `flags`), root hives (`HKLM`, `HKCU`, `HKCR`, `HKU`, `HKCC`), and value types (`REG_SZ`, `REG_DWORD`, `REG_QWORD`, `REG_EXPAND_SZ`, `REG_MULTI_SZ`, `REG_BINARY`) |
| **Task Scheduler** | `schtasks`, `schtasks.exe` | Verbs (`/Query`, `/Run`, `/End`, `/Create`, `/Delete`, `/Change`), options (`/TN`, `/FO`, `/V`, `/F`), and local scheduled task names/paths |
| **Netsh** | `netsh`, `netsh.exe` | Contexts (`interface`, `wlan`, `advfirewall`, `http`, `winsock`, `portproxy`, `trace`) and nested sub-verbs/options |
| **Robocopy** | `robocopy`, `robocopy.exe` | Copy, mirror, thread, retry, attribute, and logging switches (`/E`, `/MIR`, `/Z`, `/B`, `/MT:`, `/R:`, `/W:`, `/COPY:`, `/XD`, `/XF`, `/L`, `/NFL`, `/NDL`, `/NP`) and local directory paths |
| **icacls** | `icacls`, `icacls.exe` | ACL switches (`/grant`, `/deny`, `/remove`, `/inheritance`, `/save`, `/restore`, `/reset`, `/T`, `/C`, `/Q`), inheritance modes, and well-known Windows principals |
| **Certutil** | `certutil`, `certutil.exe` | Verbs (`-hashfile`, `-store`, `-viewstore`, `-dump`, `-verify`, `-encode`, `-decode`, `-urlcache`), hash algorithms (`SHA256`, `SHA384`, `SHA512`, `SHA1`, `MD5`), and certificate store names (`My`, `Root`, `CA`, `Trust`) |
| **DISM** | `dism`, `dism.exe` | Target & servicing switches (`/Online`, `/Image:`, `/Cleanup-Image`, `/CheckHealth`, `/ScanHealth`, `/RestoreHealth`, `/StartComponentCleanup`, `/Get-Features`, `/Enable-Feature`, `/Disable-Feature`, `/Get-Capabilities`, `/Add-Capability`) |

## Behavior and Guarantees

- **Windows-only gating:** Registrations run only when `$IsWindows` is `$true`.
- **Fail-closed:** Delegates to `[WindowsCliPredictor.WindowsCliCommandPredictor]::CompleteNativeCommand(...)` and returns no completions if `WindowsCliPredictor.dll` is absent.
- **Read-only & safely quoted:** All dynamic value lookups are read-only local queries with zero network calls or system changes, and values containing spaces or PowerShell metacharacters are formatted as safe single-quoted literals.
- See also [Shmuelie.Windows Command Predictors](Shmuelie.Windows-predictors.md) for inline PSReadLine predictions.
