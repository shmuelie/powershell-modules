# Shmuelie.Utilities

General developer utilities for PowerShell, .NET tools, Python packages, VS
Code, terminal recovery, and general developer workflows.

**Version:** 0.12.0

## Install

```powershell
Install-PSResource Shmuelie.Utilities
Import-Module Shmuelie.Utilities
```

## Commands

| Area | Commands |
|---|---|
| Core | `Test-IsElevated`, `Test-SshSession`, `New-GlobalConstant`, `New-PathVariable`, `Get-SessionTitle`, `Invoke-InLocation`, `Import-ModuleSafe`, `Repair-GlobalJson`, `Format-Duration`, `Compare-PackageVersion` |
| Terminal | `Reset-TerminalModes` |
| .NET tools (compatibility wrappers until 1.0) | `Get-DotNetTool`, `Install-DotNetTool`, `Update-DotNetTool`, `Uninstall-DotNetTool` |
| Python | `Get-PipPackages`, `Update-PipPackage`, `Get-UvPackages`, `Update-UvPackage` |
| PowerShell resources | `Update-InstalledPSResource` |
| VS Code | `Start-VsCode`, `Start-VsCodeChat`, `Get-VsCodeExtension`, `Install-VsCodeExtension`, `Uninstall-VsCodeExtension`, `Update-VsCodeExtension` (bulk update by default, or targeted update with `-Id`/`-Name`, optional `-Profile`) |

## Highlights

The four .NET tool commands now have their canonical home in
[Shmuelie.DotNet](../Shmuelie.DotNet/README.md). Utilities retains thin forwarding
wrappers until Utilities 1.0, preserving parameter sets, streaming pipeline input,
output types, errors, and `-WhatIf`/`-Confirm`. Only the canonical command performs
confirmation; the wrappers do not prompt again.

Install the dependency explicitly before using these four wrappers:

```powershell
Install-PSResource Shmuelie.DotNet
Shmuelie.Utilities\Get-DotNetTool | Shmuelie.Utilities\Update-DotNetTool
```

Importing Utilities does not load DotNet. On first use, a wrapper uses the sibling
DotNet source manifest when working from a source checkout; otherwise it uses an
already loaded DotNet module or discovers it on `$env:PSModulePath`. Dependencies
are imported in a private scope without replacing the caller's unqualified
commands. Missing dependencies produce installation guidance, never an automatic
download or fallback implementation. Other Utilities commands need no DotNet module.

New scripts should use `Shmuelie.DotNet\Get-DotNetTool` and the other
module-qualified DotNet commands directly. Deprecation guidance is in each
wrapper's help, not repeated warnings or success-stream output.
The `Get-DotNetTool` and `Update-DotNetTool` wrappers also forward canonical
native-failure errors and honor `-ErrorAction Stop`, without converting failed
discovery into a successful empty inventory or failed updates into unchanged
results. They do not add their own confirmation or native-invocation layer.

- `Reset-TerminalModes` recovers a terminal left in a bad state (mouse tracking,
  alternate screen, bracketed paste, kitty keyboard flags) by a crashed TUI.
- A bundled `VsCodePredictor.dll` suggests VS Code profile names and extension IDs
  for `Start-VsCode`, `Start-VsCodeChat`, `Uninstall-VsCodeExtension`, and
  `Update-VsCodeExtension` with case-insensitive substring matching. It uses
  lazy background cache refresh with a 30-second TTL and does not subscribe to
  `PowerShell.OnIdle`.
- A bundled `UtilitiesCliPredictor.dll` and native tab completer provide
  PSReadLine fuzzy predictions and `Register-ArgumentCompleter -Native`
  completions for cross-platform native CLI tools: OpenSSH (`ssh`, `scp`,
  `sftp`, `ssh-add`, `ssh-keygen`), `tar`, and `curl` (with or without `.exe`).
  OpenSSH discovery is strictly local and read-only (`~/.ssh/config` with
  cycle-safe `Include` expansion, unhashed `~/.ssh/known_hosts` entries, and
  filename-only key listings under `~/.ssh`) with a 30-second background cache
  TTL, safe PowerShell literal quoting, and no network calls, remote probing,
  or credential/passphrase suggestions.
- `Invoke-InLocation` runs a script block only after entering an existing container.
  Files and missing locations are rejected; entry failures stop before the callback,
  even under `-ErrorAction Continue`. Relative, wildcard, and provider-qualified
  paths retain `Push-Location -Path` semantics and must resolve to one location.
  Successful entry is paired with cleanup on completion, callback errors, and early
  downstream termination (including interruption); output remains streaming.
- Tool helpers list and update .NET global tools, Python packages, uv tools, VS
  Code extensions, and PowerShell resources deployed with `Save-PSResource` to
  caller-supplied module paths (`Update-InstalledPSResource`). The PowerShell
  resource updater honors recorded repository provenance, supports explicit
  repository override (with optional `-Credential` for authenticated feeds such
  as GitHub Packages NuGet, requiring `-Repository` to prevent sending
  credentials to unrelated repositories), and can include/exclude module names
  with wildcards.
  If recorded source provenance cannot be matched to a configured repository,
  the module is skipped rather than silently falling back to PSGallery.
  Prerelease installations retain their full version from `PSGetModuleInfo.xml`
  and include prereleases when checking for updates; stable installations query
  stable releases only. Version comparison respects numeric prerelease identifiers
  (`beta.10` is newer than `beta.2`) and promotion to a stable release with the same
  numeric version. The exact selected version is saved to the supplied path.
  A metadata-less newer version can inherit older repository provenance, but
  never the older version's prerelease state.
  When XML metadata is missing, corrupt, or cannot supply a version, a readable
  manifest supplies `ModuleVersion` and `PrivateData.PSData.Prerelease` before
  its numeric directory can imply a stable version. Recoverable XML versions
  (including a prerelease label completed by a numeric directory) retain
  precedence. Numeric directories remain the fallback for unreadable or dynamic
  manifests, so those layouts remain discoverable without evaluating script.

## Examples

```powershell
if (Test-IsElevated) { 'admin' }
Get-DotNetTool | Update-DotNetTool
Update-InstalledPSResource -Path (Join-Path $HOME 'PowerShellModules')
Update-InstalledPSResource -Path (($env:PSModulePath -split [IO.Path]::PathSeparator)[0]) -Name 'Shmuelie.*' -Exclude '*.Local'
Update-InstalledPSResource -Path D:\PowerShell\Modules -Repository GitHubShmuelie -Credential $cred -Name 'Shmuelie.*'
Reset-TerminalModes
Update-VsCodeExtension -Profile 'Backend' -WhatIf
Update-VsCodeExtension -Id ms-dotnettools.csharp -Profile 'Backend' -Confirm:$false
```

## Requirements

- PowerShell 7.4 or later.
- `Shmuelie.DotNet` and a .NET SDK on `PATH` when using the four .NET tool wrappers.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
