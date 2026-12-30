# Copilot instructions for `shmuelie/powershell-modules`

This repository is a set of **independently versioned PowerShell 7.4+ modules**
published to the PowerShell Gallery. One module also ships a compiled C#
PSReadLine command predictor. These instructions tell an AI coding agent how to
make changes that fit the project's conventions. For the human-facing version,
see [`docs/contributing.md`](../docs/contributing.md).

## Modules

| Module | Purpose |
|---|---|
| `Shmuelie.Git` | Git repository, worktree, status, completion, and PSReadLine prediction helpers (includes the compiled `WorktreePredictor`) |
| `Shmuelie.GitHub` | Cross-platform GitHub CLI (`gh`) wrappers for accounts, repositories, issues, pull requests, releases, and Actions workflows |
| `Shmuelie.Copilot` | GitHub Copilot CLI session, plugin, marketplace, and MCP helpers, plus the `Start-Copilot` launcher |
| `Shmuelie.Node` | Node.js, nvm-windows, npm, and Azure DevOps npm credential helpers |
| `Shmuelie.DotNet` | Canonical .NET tool discovery, installation, updates, and removal |
| `Shmuelie.Utilities` | General developer utilities, plus .NET tool compatibility wrappers until Utilities 1.0 |
| `Shmuelie.PackageManagement` | Provider-neutral package update orchestration; see its README for provider availability |
| `Shmuelie.DevTunnel` | Microsoft devtunnel CLI accounts, tunnel/port/access management, foreground hosting, and diagnostics |
| `Shmuelie.WinRT` | Windows-only helpers for safely awaiting and converting Windows Runtime (WinRT) async APIs |
| `Shmuelie.MicrosoftStore` | Windows-only wrappers for the public Microsoft Store CLI (`store.exe`) |
| `Shmuelie.Tui` | Cross-platform zero-dependency VT/ANSI interactive filterable TUI selector |
| `Shmuelie.Tui.Spectre` | Cross-platform compiled `Spectre.Console` rich markup, composable widgets, progress/status/live displays, and interactive prompts |

## Repository layout

```text
modules/<Module>/
├── <Module>.psd1       # manifest: ModuleVersion + FunctionsToExport (+ DscResourcesToExport)
├── <Module>.psm1       # thin loader + completers/lifecycle + Export-ModuleMember (no inline functions/classes)
├── Public/             # one <Verb-Noun>.ps1 file per exported function
├── Private/            # focused internal helper .ps1 files (never exported)
├── DscResources/       # (Shmuelie.Dsc) one <Resource>.ps1 per [DscResource()] class (assembled into staged .psm1 at build)
├── Classes/            # (optional) shared PowerShell/C# helper classes
├── README.md           # command table + Version header
└── CHANGELOG.md        # Keep a Changelog; [Unreleased] holds pending work
modules/<Module>/Predictor/       # C# source for bundled PSReadLine predictors
build/                            # Build-Module / Test-Modules / Invoke-Tests / Publish-Module
tests/<Module>.Tests.ps1          # Pester v6, imports the module from source
docs/                             # DocFX Markdown docs site (docfx.json, toc.yml, modules/<Module>.md, contributing, installation)
```

## Golden rules

- **This is a public repo. Never commit or push to `main`.** Do all work on a
  branch and open a pull request — even for a one-line or docs-only change.
- **Never `git push --force`, rebase, amend, or `git pull`.** Use `git fetch` +
  fast-forward. To resolve conflicts, merge `origin/main` into the branch and
  fix the working tree; do not rewrite history.
- **Do not bump `ModuleVersion` for a content change.** A version changes only
  when a release is cut (see Releasing). Between releases, changes accumulate
  under `[Unreleased]`.
- **No internal-only references.** No private endpoints, org-specific systems,
  internal tooling, or credentials. Prefer parameters and environment variables
  over hardcoded hosts or feeds.
- **Modules export no command aliases.** Keep `AliasesToExport` empty and define
  no `Set-Alias` in a `.psm1`. (Parameter `[Alias()]` attributes are fine — they
  are part of a command's contract.)
- **Port shared changes to `shmuelie/bash-scripts`.** When a change also applies
  to the bash port, open an `upstream-parity` issue there — the port is a
  separate repo and is not updated in this PR (see [Bash port parity](#bash-port-parity)).

## Adding or changing a command

1. Add or edit `Public/<Verb-Noun>.ps1` under the owning module — one exported
   function per file, matching the filename. Place shared or internal helpers
   in focused `Private/<Topic>.ps1` files, and keep `<Module>.psm1` thin with
   no inline function or class definitions. For DSC resource classes in
   `Shmuelie.Dsc`, add one `[DscResource()]` class per file under
   `DscResources/<ResourceName>.ps1` (`Build-Module.ps1` assembles them into
   the staged `.psm1` for `using module` and DSC v3 discovery).
2. Export commands from **both** the `.psm1` `Export-ModuleMember -Function`
   list **and** the `.psd1` `FunctionsToExport` list. Private helpers stay out
   of both lists.
3. Include comment-based help, wire `HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/<Module>/<Command>.html'`
   on `[CmdletBinding(...)]` (or `[Cmdlet(...)]` + MAML XML for compiled cmdlets;
   when external `.LINK` entries are present, keep the DocFX URL as the first
   `.LINK`), and add `SupportsShouldProcess` for any destructive or state-changing
   operation (honor `-WhatIf`/`-Confirm`). Cmdlet reference Markdown is generated
   at DocFX build time via `.\build\Build-CmdletDocs.ps1` (do not commit generated
   `docs/modules/<Module>/` directories).
4. Update the module README command table and add an entry under `[Unreleased]`
   in that module's `CHANGELOG.md` (`### Added` / `### Fixed` / `### Changed`).
   When adding or changing exported DSC v3 resources, bundled PSReadLine
   predictors (`Predictor/`), or argument completers
   (`Register-ArgumentCompleter` / `[ArgumentCompleter]`), keep their DocFX
   reference docs up to date (`DscResources/*.ps1` comment help +
   `docs/modules/<Module>-predictors.md` / `docs/modules/<Module>-completers.md`,
   `docs/modules/toc.yml`, and `docs/modules/<Module>.md`; `Private/` helpers
   remain excluded). `build/Test-Modules.ps1` enforces this coverage.
5. Add or update tests in the same pull request (see Testing).
6. If the change applies to the bash port, file an `upstream-parity` issue in
   `shmuelie/bash-scripts` (see [Bash port parity](#bash-port-parity)).

## Interactive input

- Use `$Host.UI.Prompt(...)` / `FieldDescription` for module-owned fields, and
  `$Host.UI.PromptForChoice(...)` / `ChoiceDescription` for defined options.
  Supply meaningful captions, messages, labels/help and intentional defaults;
  preserve exact candidate mapping, cancellation, and explicit selector hooks.
- Put descriptive session names in actual choice labels, with 22 sessions per
  page and unique single-character session keys. Reserve `M`/`P` for Next/Previous
  page and `N`/`C` for New session/Cancel; keep every candidate reachable in order,
  with an exit action and no default on every page. Navigate through native
  `PromptForChoice` calls, not key-reading or number-parsing loops. Put the assigned
  `&` marker before session data so literal ampersands cannot assign keys.
  Sanitize controls, cap normalized names at 80 Unicode text elements including
  `...`, and append available branches only for names duplicated after
  sanitization/truncation across the full candidate set. Keep full sanitized
  names and identity/context in help; no duplicated message list or RawUI/width logic.
- No automatic grid dependencies, custom menu rendering, number-parsing loops,
  or console key reads. Host capability, not `Environment.UserInteractive` or
  console availability, determines whether prompting works. Host errors and
  invalid responses must fail closed, including under `-ErrorAction Continue`.
- Input is not confirmation. Leave `SupportsShouldProcess`, `ShouldProcess`,
  `ConfirmImpact`, `$ConfirmPreference`, `-Confirm`, `-WhatIf`, existing
  `ShouldContinue`, and mandatory-parameter prompts framework managed.
  Preview and explicit noninteractive paths must not acquire input prompts.
- Consuming modules may lazily auto-detect `Shmuelie.Tui\Select-TuiItem` when
  installed on an interactive VT terminal (without an eager manifest
  dependency), preserving explicit selector callbacks, `-NoTui` /
  `SHMUELIE_COPILOT_DISABLE_TUI=1` opt-out, `-WhatIf` silence, and automatic
  fallback to `$Host.UI.PromptForChoice`.
- Use controlled host UI tests with synthetic input and fail-closed native
  boundaries, plus bounded profile-free ConsoleHost tests for real key acceptance
  and pagination; see [Interactive input and confirmation](../docs/contributing.md#interactive-input-and-confirmation).

## .NET tool compatibility

`Shmuelie.DotNet` owns the four .NET tool implementations. Utilities keeps thin,
lazy wrappers until Utilities 1.0. Preserve parameter metadata, streaming input,
errors, and canonical-only confirmation; never duplicate the tool logic.
Dependencies resolve from the sibling source manifest or a loaded/installed
DotNet module on `PSModulePath`. Import only in a private scope so wrapper use
does not change caller command precedence. Do not add an eager manifest dependency
or automatically install anything; document `Install-PSResource Shmuelie.DotNet`
and keep deprecation guidance in wrapper help.

## Changelogs

- Format: [Keep a Changelog](https://keepachangelog.com/). Pending work lives
  under `## [Unreleased]` with `### Added` / `### Fixed` / `### Changed`.
- Each module owns its `CHANGELOG.md`. The **root** `CHANGELOG.md` tracks only
  catalog-level changes (build/CI/docs infrastructure), not per-module fixes.
- A user-visible behavior change should have a changelog entry.

## Bash port parity

[`shmuelie/bash-scripts`](https://github.com/shmuelie/bash-scripts) is a bash
port of these modules (Git, Copilot CLI, Node.js, and developer utilities). It
is a **separate repository** and is never edited from this PR. When a change here
also applies to the port — a new command, a changed parameter or output shape, a
cross-platform bug fix, corrected help/docs for shared behavior — open a tracking
issue in the port so the update isn't lost:

```powershell
gh issue create --repo shmuelie/bash-scripts --label upstream-parity `
  --title "Port: <short description>" `
  --body "Upstream shmuelie/powershell-modules#<PR-or-issue>: <what changed and why the port needs it>."
```

- Use the **`upstream-parity`** label — it exists to track parity with this repo.
- Reference the upstream PR/issue and describe the *behavior* to port, not the
  PowerShell implementation details.
- First check for an existing open `upstream-parity` issue for the same change
  to avoid duplicates.
- Skip only when the change can't apply to the port: Windows-only commands (WPR,
  nvm-windows, the compiled predictor, `Shmuelie.Windows`/`Shmuelie.Dsc`),
  PowerShell-specific packaging (`.psd1`/`.psm1`, manifests), or repo-internal
  build/CI/docs with no bash equivalent.

## Testing

- Unpublished AppInstallManager development lives under
  `experimental/Shmuelie.AppInstall.Experimental/`, outside the default build/test
  and publication catalog. Keep its implementation, formatting, help and fake
  tests separate from the supported Windows/AppInstaller commands. The explicit
  experimental build and test paths do not authorize live access or publication.
- Draft PRs skip automated build/test jobs. Do not mark a PR ready or dispatch
  validation workflows while validation is on hold; skipped jobs are not evidence.

- One Pester v6 file per module: `tests/<Module>.Tests.ps1`. Each imports its
  module directly from source (`modules/<Module>/<Module>.psd1`) — no build step.
- **Every new cmdlet and every behavioral change ships with tests in the same
  PR.** Add a `Describe` for a new cmdlet or extend the existing one.
- Keep tests deterministic and self-contained: use `$TestDrive` for scratch
  files, construct synthetic input objects, and prefer table-driven
  `It ... -ForEach` cases for pure formatters/helpers. Only reach for real
  external tools (e.g. a temporary `git` repo) when behavior can't be exercised
  another way.
- Use stable Pester 6.2 or later within major version 6. Parameter-filtered mocks
  must cover every expected call; unmatched calls fail instead of invoking the
  original command. Prefer explicit cases and fail-closed stubs. Never add a
  fallback that runs real package, credential, or deployment operations.
- For command discovery, capture required metadata from loaded source commands
  before mocking and return it only for allowlisted names. Do not use a blanket
  successful discovery mock to hide missing dependencies.

## Validate before opening a PR

```powershell
.\build\Test-Modules.ps1   # build, manifest validation, import/remove, forbidden-marker scan
.\build\Invoke-Tests.ps1   # full Pester suite using the shared framework policy
```

Run the smallest relevant slice while iterating
(`.\build\Invoke-Tests.ps1 -Path tests\Shmuelie.Git.Tests.ps1`), then the full
commands above before pushing. CI runs both on `windows-latest` as the required
**`validate`** status check; `main` is protected and requires the branch to be
up to date, so update the branch and let `validate` pass before merging. Merges
are squash merges titled `... (#N)`.

## Cross-platform

Non-Windows-specific commands must run anywhere PowerShell 7 does (Linux/macOS
too). Build paths with `Join-Path` / `[System.IO.Path]` and
`[System.IO.Path]::DirectorySeparatorChar`; never hardcode `\`, and normalize
git's `/`-separated output to backslashes only when
`[System.IO.Path]::DirectorySeparatorChar -eq '\'`.

## Security

Values derived from a repository (branch names, remote-URL segments) must be
validated before being passed as arguments to a command that resolves to a
`.cmd`/`.bat` shim on Windows (`az`, `npm`, `code`, `copilot`, …). Windows
re-parses `cmd.exe` metacharacters when launching batch wrappers
(CVE-2024-1874 / "BatBadBut" class), so allow-list or reject unsafe input rather
than passing it through.

## The bundled predictor (`Shmuelie.Git`)

- C# source is under `modules/Shmuelie.Git/Predictor/`; `Test-Modules.ps1` /
  `Build-Module.ps1` compile it to `bin/WorktreePredictor.dll` (needs the .NET
  SDK). The `.psm1` registers it on import and unregisters it on removal.
- Keep the predictor's subsystem GUID a single source of truth (shared between
  registration and cleanup) and keep the background cache refresh thread-safe.

## Releasing (rare — only when explicitly cutting a release)

1. Set the new `ModuleVersion` in the `.psd1` and the `**Version:**` header in
   the module README (and the version shown in the root README and docs site).
2. Move that module's `[Unreleased]` notes into a dated version section.
3. Commit, tag `<Module>-v<version>`, and publish via `build/Publish-Module.ps1`.
