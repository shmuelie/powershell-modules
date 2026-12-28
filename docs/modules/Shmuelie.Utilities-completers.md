---
title: Shmuelie.Utilities Argument Completers
description: Native CLI tab completion (OpenSSH, tar, curl) and VS Code parameter completer reference for Shmuelie.Utilities.
---

# Shmuelie.Utilities Argument Completers

`Shmuelie.Utilities` registers cross-platform native CLI tab completers backed by `UtilitiesCliPredictor.dll` and parameter completers for VS Code launcher commands.

**Module:** [Shmuelie.Utilities](Shmuelie.Utilities.md) · **Platform:** Cross-platform (PowerShell 7.4+)

## Native CLI Tab Completers

**Source:** [`modules/Shmuelie.Utilities/Private/NativeCliTabCompletion.ps1`](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.Utilities/Private/NativeCliTabCompletion.ps1)

Registered via `Register-ArgumentCompleter -Native` for each command name both with and without `.exe`:

| CLI | Supported Options & Subcommands | Dynamic Local Value Sources | Safety & Fail-Closed Rules |
|---|---|---|---|
| `ssh`, `ssh.exe` | Connection, forwarding, identity, and option flags (`-i`, `-p`, `-l`, `-o`, `-L`, `-R`, `-D`, `-J`, `-F`, `-v`) | Host aliases from `~/.ssh/config` (with cycle-safe `Include` expansion), unhashed `~/.ssh/known_hosts` hostnames, and `~/.ssh` key filenames | Read-only local files; never reads private key material or opens network connections |
| `scp`, `scp.exe` | Copy flags (`-r`, `-P`, `-i`, `-o`, `-C`, `-p`, `-J`) | Local paths and SSH host aliases from `~/.ssh/config` / `known_hosts` | Fails closed on remote paths (`host:...`) without connecting over SSH |
| `sftp`, `sftp.exe` | Transfer flags (`-P`, `-i`, `-o`, `-b`, `-r`, `-J`) | SSH host aliases from `~/.ssh/config` / `known_hosts` and `~/.ssh` key filenames | Never executes remote directory listings |
| `ssh-add`, `ssh-add.exe` | Agent flags (`-l`, `-L`, `-d`, `-D`, `-t`, `-c`, `-k`) | Local key filenames under `~/.ssh` | Filename-only inspection; fails closed on passphrase inputs |
| `ssh-keygen`, `ssh-keygen.exe` | Key generation & inspection flags (`-t`, `-b`, `-f`, `-C`, `-l`, `-y`, `-R`, `-F`) | Key types (`ed25519`, `rsa`, `ecdsa`, `ed25519-sk`, `ecdsa-sk`) and local `~/.ssh` key paths | Fails closed on `-N` / `-P` passphrase flags |
| `tar`, `tar.exe` | Bundled short flags (`-xvf`, `-czf`, `-tvf`) and long options (`--extract`, `--create`, `--list`, `--file`, `--directory`, `--format`) | Prioritized local archive files for `-f`/`--file`, directories for `-C`/`--directory`, and archive format names for `--format` | Local filesystem enumeration only; never extracts or modifies archives |
| `curl`, `curl.exe` | HTTP method (`-X`/`--request`), header (`-H`/`--header`), payload (`-d`/`--data*`, `-F`), output (`-o`/`-O`), redirect (`-L`), and TLS flags | HTTP verbs, common headers, and local `@file` payload paths | Fails closed on credential flags (`-u`, `--user`, `--oauth2-bearer`) |

- **Dependency handling:** Delegates to `[UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::CompleteNativeCommand(...)` and fails closed cleanly (returning no completions) if `UtilitiesCliPredictor.dll` is not loaded.
- **Quoting:** Applies safe PowerShell literal quoting for paths, headers, and hostnames containing spaces or special characters.

## Parameter Completers

| Commands | Parameter | Completed Values & Data Source | Registration |
|---|---|---|---|
| [Start-VsCode](Shmuelie.Utilities/Start-VsCode.md), [Start-VsCodeChat](Shmuelie.Utilities/Start-VsCodeChat.md) | `-Profile` | Local VS Code user profile names read from VS Code `storage.json` | `[ArgumentCompleter(...)]` |
| [Start-VsCodeChat](Shmuelie.Utilities/Start-VsCodeChat.md) | `-Mode` | Supported VS Code Chat interaction modes (`ask`, `edit`, `agent`) | `[ArgumentCompleter(...)]` |

See also [Shmuelie.Utilities Command Predictors](Shmuelie.Utilities-predictors.md) for inline PSReadLine predictions.
