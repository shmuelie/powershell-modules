# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/).
Versions change only when a release is cut; unreleased work stays under
`[Unreleased]`.

## [Unreleased]

## [0.11.0] - 2026-12-27

### Added
- Optional lazy `Shmuelie.Tui` auto-detection for interactive session pickers in
  `Select-CopilotSession`, `Get-CopilotLaunchPlan`, and `Start-Copilot` when
  `Shmuelie.Tui` is installed and the host supports interactive VT rendering,
  falling back cleanly to PowerShell's native `$Host.UI.PromptForChoice`
  otherwise. Preserves `-SessionSelector` precedence and `-WhatIf`/preview
  silence, and adds both `-NoTui` and `SHMUELIE_COPILOT_DISABLE_TUI=1` opt-out
  controls. (Closes #494.)
- Wired canonical `HelpUri` and `Get-Help -Online` to published DocFX cmdlet reference pages across all exported commands. (#526)

## [0.10.0] - 2026-12-18

### Added
- `Get-CopilotConfig`, `Set-CopilotConfig`, and `Remove-CopilotConfig` cmdlets
  wrapping `copilot config` across Global, Repo, and Local scopes, with JSON
  list parsing, safe `--` handling for dash-prefixed values, and
  `SupportsShouldProcess`. (Fixes #476.)
- `Get-CopilotSkill`, `Add-CopilotSkill`, `Remove-CopilotSkill`,
  `Enable-CopilotSkill`, and `Disable-CopilotSkill` cmdlets wrapping
  `copilot skill` with JSON discovery, `-Project` support, non-removable
  builtin/plugin guardrails, and `SupportsShouldProcess`. (Fixes #477.)
- `Get-CopilotInstruction` and `Get-CopilotLspServer` inspection cmdlets
  wrapping `copilot instruction list --json` and `copilot lsp list --json` with
  typed output and fail-closed error handling. (Fixes #478.)
- New native CLI launch flags on `Get-CopilotLaunchPlan` and `Start-Copilot`:
  `-Sandbox` (`--sandbox`), `-SyncSession` (`--sync-session=<on|off>`),
  `-TrustFolder` (`--trust-folder`, prompt-mode only), `-Decision`
  (`--decision <boolean|choice>`), `-Choice` (repeatable `--choice`, requires
  `-Prompt` and `-Decision choice` with at least two choices), `-Blind`
  (`--blind`, requires `-Model`), `-DisableClientTelemetry`
  (`--disable-client-telemetry`), and `-ExtensionPreload` (repeatable
  `--extension-preload`). (Fixes #438.)
- `Enable-CopilotMcpServer` and `Disable-CopilotMcpServer` cmdlets wrapping
  `copilot mcp enable`/`disable` with `-Name`, pipeline `-InputObject`,
  symlink-protection checks, `SupportsShouldProcess`, and predictor cache
  invalidation; `-Detailed` / `-ShowSecrets` on `Get-CopilotMcpServer`
  (`copilot mcp get <name> --json [--show-secrets]`); and `-ShowSecrets` /
  `-PassThru` (`--json`) on `Register-CopilotMcpServer`. (Fixes #444.)
- `-Remote` (with optional `-Repository` and `-Limit`) on `Get-CopilotSession`
  backed by `copilot sessions list --remote --json`, plus
  `Import-CopilotSession` wrapping `copilot sessions import` with `-Path`,
  `-Name`, `-WorkingDirectory`, `-DryRun`, `SupportsShouldProcess`, and
  predictor cache invalidation. (Fixes #445.)
- `Enable-CopilotPlugin` and `Disable-CopilotPlugin` cmdlets wrapping
  `copilot plugin enable <name>` and `copilot plugin disable <name>`, supporting
  `-Name`, pipeline `-InputObject` from `Get-CopilotPlugin`, unmanaged plugin
  rejection, `SupportsShouldProcess`, and predictor cache invalidation.
  (Fixes #440.)
- `Update-CopilotMarketplace` cmdlet wrapping
  `copilot plugin marketplace update [name]` to refresh one or all registered
  marketplace catalogs, supporting optional `-Name`, pipeline `-InputObject`,
  `SupportsShouldProcess`, and predictor cache invalidation. (Fixes #441.)
- `-All` parameter set on `Update-CopilotPlugin` wrapping native
  `copilot plugin update --all`, mutually exclusive with `-Name` and
  `-InputObject`, retaining `SupportsShouldProcess` and `EBUSY` retry/diagnostics.
  (Fixes #442.)
- Verified GitHub resource installation (`ByGitHubResource` parameter set with
  `-FromGitHub`, `-DescriptorDigest`, `-BundleDigest`, and optional
  `-SchemaVersion`) on `Install-CopilotPlugin` with strict `sha256:<64 hex>`
  digest validation, plus CLI deprecation guidance for direct non-marketplace
  installs. (Fixes #443.)

### Changed
- Relaxed `-AutoTier` on `Get-CopilotLaunchPlan` and `Start-Copilot` from a
  hardcoded `[ValidateSet]` to an `ArgumentCompleter` + non-empty validation so
  newly advertised catalog routing profile IDs are passed through, and refreshed
  `Get-CopilotModelCompletion` suggestions. (Fixes #438.)
- `Get-CopilotMarketplace` and `Get-CopilotMarketplacePlugin` now prefer native
  `--json` output (`copilot plugin marketplace list --json` and
  `copilot plugin marketplace browse <name> --json`) with schema validation and
  fail-closed error handling, falling back to legacy text parsing only when the
  CLI reports `--json` as unsupported. (Fixes #439.)

## [0.9.0] - 2026-12-16

### Added
- Bundle a compiled PSReadLine command predictor (`CopilotPredictor.dll`) that
  provides case-insensitive substring suggestions for Copilot session IDs
  (`-ResumeSession` and `-Id` command sets), local MCP server names, local
  plugin names, local marketplace names, and launcher models in the correct
  parameter value slot. Suggestions are sourced only from local Copilot
  metadata under `$COPILOT_HOME`/`~/.copilot`.

### Changed
- Register the bundled predictor during module import when present and clean it
  up on module removal.
- Invalidate the predictor cache after successful session, plugin,
  marketplace, and MCP mutation commands so new local metadata is reflected
  without waiting for TTL expiry.

## [0.8.0] - 2026-12-11

### Added
- `Get-CopilotSession` adds `-SkipEventCount` to skip reading `events.jsonl`
  for `EventCount` while still populating `EventSize`.

### Changed
- Replace the dual-reader pass in `SessionIdentityJournal.cs` with a single-pass
  buffered UTF-8 byte scanner (and single-pass UTF-16 fallback), eliminating the
  second full read of `events.jsonl` during identity recovery.
- Move session-state enumeration, direct-child path validation, `workspace.yaml`
  parsing, scope/filter pre-evaluation, and UTF-8 `events.jsonl` newline
  counting into single-threaded compiled C# (`SessionStoreScanner.cs`) for
  `Get-CopilotSession`, `Get-CopilotResumeCandidate`, and
  `Complete-CopilotResumeSession`.
- Improve large-inventory performance across `Get-CopilotSession`,
  `Select-CopilotSession`, `Complete-CopilotResumeSession`, ID tab completion,
  and session maintenance by using single-pass `workspace.yaml` parsing, direct
  directory enumeration, filtering before identity recovery, forwarding filters
  (and `-SkipEventCount` for `-First 1` / `-WhatIf`) from
  `Select-CopilotSession`, per-run recorded Git origin caching in
  `Resolve-CopilotSessionIdentity`, batched event writes in
  `Merge-CopilotSession`, and single-pass JSON retention in
  `Repair-CopilotSessionEvents`.

## [0.7.5] - 2026-10-22

### Changed
- Reduce automatic resume discovery overhead by extracting workspace metadata
  in a single pass instead of scanning it separately for each field, with a
  direct path for ordinary unquoted, comment-free scalar text. Preserve
  identity recovery, moved-worktree matching, candidate ordering, and launcher
  selection policy without a cache or history cutoffs. Add deterministic
  equivalence/work-avoidance regressions and a reproducible fictional-inventory
  benchmark that separates discovery from native conversation loading. (#369)

## [0.7.4] - 2026-10-20

### Fixed
- Recover incomplete session identities from complete journals larger than
  8 MiB or 8192 lines without processing-time cutoffs. Stream conversation
  records through fixed-size buffers, including large individual lines, while
  preserving latest-lifecycle validation and read-only discovery. Incomplete
  trailing writes and concurrent journal changes discard partial recovery
  evidence and report through verbose output only. (#366)

## [0.7.3] - 2026-10-20

### Fixed
- Discover incomplete and legacy Azure DevOps session identities using bounded,
  read-only lifecycle context and verified surviving recorded Git origins.
  Preserve recorded metadata and known conflicts, require independent organization
  evidence and an exact historical branch, and include positively recovered
  sessions in canonical launch candidate preference. Listing, automatic/latest
  resume, selectors, completion, and `-ChangeDir` share the resolution policy;
  explicit ID, `-All`, and recorded-path filtering remain unchanged. (#359)
- Session discovery recognizes username-prefixed modern and legacy Azure DevOps
  HTTPS clone URLs, deriving the organization from the host/path rather than
  the username. Project-omitted HTTPS forms use the normalized repository name
  for the project, including applicable `DefaultCollection` forms. Listing,
  automatic/latest resume, selectors, completion, and `-ChangeDir` share the
  recognition fix while retaining strict single-origin/branch checks and
  GitHub-only remote-control eligibility. (#360)

## [0.7.2] - 2026-10-16

### Fixed
- `Start-Copilot` and `Get-CopilotLaunchPlan` enable requested remote control
  only for a Git worktree with one recognized GitHub `origin`. Ineligible
  requests warn and continue locally with `--no-remote`; explicit disabling
  takes precedence. The same policy covers directory overrides, resumed
  sessions, raw remote switches, plans, and previews without changing
  remote-export or help/update passthrough. `Resume-CopilotSession` applies
  the same policy to raw remote switches. (#356)

## [0.7.1] - 2026-10-09

### Fixed
- Session discovery, automatic resume, `-ResumeLatest`, selector callbacks,
  `-ResumeSession` completion, and `-ChangeDir` now recognize moved Azure
  DevOps worktrees by `organization/project/repository` and exact branch.
  Supported origins include dev.azure.com HTTPS, ssh.dev.azure.com SSH, and
  legacy organization.visualstudio.com HTTPS with optional `.git`, encoded
  segments, and applicable `DefaultCollection` prefixes. Ambiguous or
  malformed origins retain directory-only scoping. (#348)

## [0.7.0] - 2026-09-29

### Added
- `Register-CopilotMcpServer` now supports native MCP tool filters via `-Tools`
  (`'*'`, `''`, or a comma-separated list) and bounded millisecond timeouts via
  `-TimeoutMilliseconds` / `-Timeout`, while retaining `-WhatIf`, `-Confirm`,
  and the symlink-managed configuration refusal. (#328)
- `Start-Copilot` and `Get-CopilotLaunchPlan` map repeatable scoped
  `-McpGitHubAuth` entries to Copilot CLI 1.0.90-3+ without handling tokens.
  Explicit additional MCP configuration and a matching remote origin are
  required; HTTPS is mandatory except literal loopback HTTP. Invalid scopes
  fail before launch, while plans and previews remain nonauthenticating. (#331)
- `Start-Copilot` and `Get-CopilotLaunchPlan` now expose typed mappings for the
  current native fleet, Auto tier, dynamic retrieval, `--no-mouse`, and
  Windows `--no-eager-powershell-resolution` flags. `-DynamicRetrieval`
  documents its persisted-setting side effect and remains preview-safe under
  `Get-CopilotLaunchPlan`, `-PassThru`, and `-WhatIf`, while hidden
  compatibility switches `-Version` (`--prefer-version`) and
  `-EnableReasoningSummaries` (`--enable-reasoning-summaries`) stay supported. (#329)

### Changed
- `Get-CopilotMcpServer` now surfaces each server's native `Enabled` state and
  `Tools` filter from `copilot mcp list --json`, and fails closed on native or
  JSON-shape errors instead of returning partial inventory objects. (#328)

### Fixed
- `Get-CopilotSession` applies metadata and age filters before reading event
  files. Unrelated locked or large event histories no longer block selective
  global queries; matched sessions still report accurate counts and failures.
  (#333)
- A malformed session `created_at` or `updated_at` no longer prevents
  discovery of unrelated healthy sessions. The affected session is skipped
  with a visible error; `-ErrorAction Stop` aborts the listing for safe
  cleanup pipelines. (#332)
- Both launcher commands now suggest native `auto` model routing and use a
  shared, non-exhaustive list for `-Model` completion. Explicit values are
  forwarded unchanged. (#330)
- `Get-CopilotSession` now discovers sessions when the home or session
  directory contains literal wildcard characters, including exact ID lookup.
  Session filesystem paths no longer use wildcard matching; metadata filters
  retain their documented wildcard behavior. (#334)
- `Get-CopilotPlugin` now prefers the Copilot CLI's JSON plugin inventory,
  preserving the existing plugin identity fields while adding enabled/source
  metadata and failing closed on invalid results. Install duplicate checks now
  distinguish managed marketplace/direct installs from built-in and
  `--plugin-dir` plugins instead of treating a mismatched source as already
  installed or silently empty. (#327)
- Resume discovery, selection, `-ResumeSession` completion, and default session
  listing now recognize a moved GitHub worktree by repository and branch
  metadata. Legacy sessions use the recorded directory only when known identity
  fields do not conflict; explicit global and directory filters retain their
  existing behavior. (#326)

## [0.6.0] - 2026-09-24

### Changed
- Native session pickers now put descriptive summaries in the actual choice
  labels, with 22 sessions per page and unique session keys. Next/Previous page
  actions keep every candidate reachable; New session/Cancel remain available
  on every page with no default selection. Names retain the 80-Unicode-text-element
  limit, full identity help, and duplicate-only branch suffixes across pages.
  Literal ampersands cannot claim session or action keys. Selection, callbacks,
  automatic-resume policy, and confirmation/preview behavior are unchanged. (#313)

## [0.5.1] - 2026-09-22

### Fixed
- Workspace field lookup and replacement now skip literal and folded block
  bodies, so field-looking text in a multiline session name or summary cannot
  replace or mask real metadata. Renaming retains the full multiline text,
  existing field indentation, and line-ending style; discovery and filters keep
  the recorded branch, working directory, and timestamps. (#285)
- `Get-CopilotLaunchPlan` and `Start-Copilot` now apply `-ChangeDir` / `-C`
  before session, branch, and MCP path-policy planning. Relative paths resolve
  from the caller's location and normal plans forward an absolute native `-C`
  path. Invalid directories terminate before launch; planning restores the
  caller's location even on errors, without changing selection, confirmation,
  preview, or help/update passthrough contracts. (#283)
- Plugin and marketplace discovery now reports native failures with exit codes
  and CLI diagnostics before parsing, supports `-ErrorAction Stop`, and preserves
  the caller's native exit status and console encoding. Failed discovery emits no
  inventory objects, unlike successful empty responses which remain error-free.
  Missing or invalid native completion evidence also fails closed.
  Install/register existence checks stop on discovery failure instead of mutating
  based on an apparently empty inventory. (#281)

## [0.5.0] - 2026-09-18

### Changed
- Session selection now uses the active PowerShell host's `PromptForChoice`,
  without automatic grid pickers or custom console input loops. The initial host
  message shows numbered names capped at 80 Unicode text elements, with branches
  only for duplicated displayed names. Numeric labels stay unique beyond nine
  choices; help retains full names and context. Names and branches have terminal
  controls sanitized without changing identity; no default is selected. Global
  Cancel and launch New session remain distinct, and host failures or invalid responses
  terminate without launching. Custom selectors, explicit bypasses, and standard
  PowerShell confirmation/preview behavior are unchanged. (#304)

### Fixed
- `Repair-CopilotSessionEvents` now filters malformed events before relocation,
  preventing empty-ID or unknown-model completions from being reinserted and
  suppressing valid replacement completions. Already-valid raw tool events and
  the existing synthesis and backup policies are preserved. (#284)
- `Merge-CopilotSession` now preserves checkpoint bodies alongside the merged
  index, retaining file references while renumbering rows. The generated root
  index is excluded from body collision checks; differing bodies and type
  conflicts still abort. Missing/unsupported references, failed copies, and
  index/body read-back failures terminate before any source is removed.
- `Merge-CopilotSession` now preflights files, research, and rewind backup paths
  and aborts conflicting merges before creating a destination or removing any
  sources. Overlapping files with different contents and file/directory conflicts
  are rejected without renaming; identical regular-file copies remain supported
  after SHA-256 comparison, with read/hash failures terminating the merge.
  Literal-path handling includes hidden artifacts and nested rewind backups;
  artifact links/reparse points are rejected rather than traversed.
- `Compress-CopilotSession` and file-backed `Repair-CopilotSessionEvents` stop
  before rewriting events when a required backup fails, even under `Continue`.
  Backup copies are staged before replacing an existing backup; failed copies
  preserve the prior backup and original events. `-NoBackup` remains explicit. (#280)
- `Merge-CopilotSession` now aborts required source-read and destination
  create/copy/write/repair failures even under `-ErrorAction Continue`, before
  removing any source sessions. Partial-destination cleanup failures are reported
  without replacing the original error or changing the caller's preferences.

## [0.4.0] - 2026-09-10

### Added
- `Start-Copilot`, `Get-CopilotLaunchPlan`, and `Select-CopilotSession` accept
  `-SessionSelector` callbacks over typed session candidates without a UI
  dependency. Selection preserves existing resume heuristics and launch flags;
  null/new-session/cancellation behavior and invalid-result errors are explicit.
- `Get-CopilotSession` supports composable wildcard Repository, Branch, Cwd, and
  Summary filters plus exclusive UpdatedBefore and positive elapsed OlderThan
  filters. Existing local discovery and exact ID lookup remain unchanged;
  explicit Cwd replaces the implicit directory scope, and All searches globally.
  Missing timestamps never qualify for age-based cleanup.

### Changed
- Built-in session pickers report unavailable interactive input or host prompt
  errors instead of retrying indefinitely. The existing numeric launcher picker
  and grid-first `Select-CopilotSession` picker remain the defaults.
- `Select-CopilotSession` reuses shared session matching, adds Cwd, Summary, and
  age filters, and retains global discovery, wildcard IDs, and newest-first
  selection. Discovery help documents timezone, missing metadata, and safe
  cleanup pipeline semantics.

## [0.3.2] - 2026-09-08

### Fixed
- `Register-CopilotMcpServer` and `Unregister-CopilotMcpServer` now refuse native
  mutations of a symbolic-link-managed `~/.copilot/mcp-config.json`, including
  relative, chained, dangling links, and pipeline removals. The actionable error
  directs users to manage the target instead of allowing the CLI to replace the
  link. Regular configurations retain native behavior and validation; `-WhatIf`
  and `-Confirm` remain supported.

## [0.3.1] - 2026-08-27

### Fixed
- `Get-CopilotSession -Id`, `Remove-CopilotSession`, and `Rename-CopilotSession`
  now validate the session ID through one canonical session-state guard that
  rejects path separators, rooted paths, drive qualifiers, and `.`/`..`
  segments, and confirms the resolved directory is a direct child of the
  session-state root. `Remove`/`Rename` re-resolve the target by ID instead of
  trusting a pipeline object's `Path`, so a crafted ID or `InputObject` can no
  longer read, rewrite, or recursively delete directories outside
  `~/.copilot/session-state`.
- `Merge-CopilotSession` now removes the partially written destination session
  when a merge fails part-way through (JSON parse, timestamp, copy, or repair
  errors), instead of leaving a broken session behind. Source sessions are still
  removed only after the destination completes successfully, and a cleanup
  failure is surfaced as a warning without masking the original error.

## [0.3.0] - 2026-08-25

### Added
- `Start-Copilot` / `Get-CopilotLaunchPlan` gained `-AssistedApproval`
  (`--assisted-approval`), `-AllowAllTools` (`--allow-all-tools`, which implies
  not passing `--allow-all`), and `-UsageOutputFile` (`--usage-output-file`).
- `-EnableMcpServer` now also passes the CLI's native `--enable-mcp-server`, so a
  server disabled in the Copilot settings is enabled for the run — in addition
  to overriding the path-based `autoConnect` policy.

## [0.2.0] - 2026-08-21

### Added
- `Select-CopilotSession` resumes a session chosen from all Copilot sessions on
  the machine, with scriptable filters and a picker fallback.

## [0.1.3] - 2026-08-20

### Added
- Pester coverage for destructive Copilot session merge, compact, and repair
  maintenance cmdlets.
- Pester coverage for Copilot session, plugin, marketplace, and MCP lifecycle
  cmdlets that shell out to the Copilot CLI.

### Changed
- Copilot session workspace metadata parsing and rewriting now share one internal
  workspace.yaml helper that handles quoted and block scalar values.

### Fixed
- `Get-CopilotPlugin`, `Get-CopilotMarketplace`, and
  `Get-CopilotMarketplacePlugin` now decode Copilot CLI output as UTF-8 even
  when the host console uses a legacy code page.
- `Merge-CopilotSession` now preserves checkpoint numbers when renumbering
  merged checkpoint indexes.
- `Start-Copilot -WhatIf` now defers session resume while rendering the dry-run
  command line, so it never opens the interactive resume picker.

## [0.1.2] - 2026-08-14

### Fixed
- Copilot session and MCP config lookups now resolve the home directory
  cross-platform instead of using Windows-only `$env:USERPROFILE`.

### Security
- Validate plugin, marketplace, and MCP values before forwarding them to the
  `copilot` CLI shim so cmd.exe metacharacters are rejected instead of invoked.

## [0.1.1] - 2026-08-12

### Fixed
- `Get-CopilotLaunchPlan -SessionId` no longer triggers the automatic
  session-resume picker or emits a conflicting `--resume` alongside
  `--session-id`. Passing an explicit session UUID is now treated as intent for
  that session, so the auto-resume heuristic is skipped. The `-SessionId` help
  now clarifies it maps to `--session-id` (and points to `-ResumeSession` for
  id-based resume), and documents that combining both emits `--resume` (from
  `-ResumeSession`) and `--session-id` (from `-SessionId`).

## [0.1.0] - 2026-08-05

### Added
- Initial `Shmuelie.Copilot`: GitHub Copilot CLI session, plugin, marketplace,
  and MCP helpers, plus the `Start-Copilot` launcher with session resume, safe
  git deny rules, full flag mapping, and terminal recovery.
- `Start-Copilot -PassThru` returns the resolved launch plan (`Exe`, `Args`,
  `Passthrough`) without launching, so other tools can reuse the built arguments
  and the session-resume decision.
- `Get-CopilotLaunchPlan` computes that launch plan directly. It is the shared
  core `Start-Copilot` delegates to, so an overlay can build identical command
  lines by calling it (instead of shadowing and re-invoking `Start-Copilot`).
- `Start-Copilot -DeferResume` skips the automatic session-resume decision (no
  picker, no `--resume`), so a `-PassThru` overlay can own session selection.
- `Start-Copilot -NoDefaultDenyTools` opts out of the built-in destructive-git
  deny rules for workflows that rely on rebase, `git pull`, amend, and similar.

### Fixed
- `Start-Copilot -Remote:$false` no longer emits `--remote`. The launcher tested
  parameter presence instead of the switch value, so explicitly forcing the flag
  off still passed `--remote`.

### Notes
- Depends only on the public `copilot` CLI.
