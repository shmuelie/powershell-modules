# Shmuelie.Copilot

GitHub Copilot CLI session, plugin, marketplace, and MCP helpers, plus the
`Start-Copilot` launcher. Depends only on the public `copilot` executable.

**Version:** 0.10.0

## Install

```powershell
Install-PSResource Shmuelie.Copilot
Import-Module Shmuelie.Copilot
Start-Copilot
```

## Commands

| Area | Commands |
|---|---|
| Launcher | `Start-Copilot`, `Get-CopilotLaunchPlan` (directory-aware planning with `-ChangeDir` / `-C`; GitHub-origin-gated `-Remote`; sandbox/decision/blind/telemetry/preload/sync-session flags; unconstrained catalog `-AutoTier`; native host choices; optional `-SessionSelector`) |
| Sessions | `Get-CopilotSession` (local store scanning plus `-Remote` via native `copilot sessions list --remote --json`), `Import-CopilotSession`, `Select-CopilotSession` (composable metadata and age filters; native host choices or `-SessionSelector` on selection), `Resume-CopilotSession`, `Rename-CopilotSession`, `Remove-CopilotSession` |
| Session maintenance | `Merge-CopilotSession`, `Compress-CopilotSession`, `Repair-CopilotSessionEvents` |
| Plugins | `Get-CopilotPlugin`, `Install-CopilotPlugin` (marketplace, verified `--from-github`, or deprecated direct sources), `Enable-CopilotPlugin`, `Disable-CopilotPlugin`, `Update-CopilotPlugin` (per-plugin or `-All`), `Uninstall-CopilotPlugin` |
| Marketplaces | `Get-CopilotMarketplace`, `Register-CopilotMarketplace`, `Update-CopilotMarketplace`, `Unregister-CopilotMarketplace`, `Get-CopilotMarketplacePlugin` |
| MCP servers | `Get-CopilotMcpServer` (list or `-Detailed`/`-ShowSecrets` via `mcp get`), `Register-CopilotMcpServer` (`-ShowSecrets`, `-PassThru`), `Enable-CopilotMcpServer`, `Disable-CopilotMcpServer`, `Unregister-CopilotMcpServer` (mutating commands protect symlink-managed configuration; MCP inventory includes enabled state and tool filters) |
| Config | `Get-CopilotConfig`, `Set-CopilotConfig`, `Remove-CopilotConfig` (Global, Repo, and Local scopes) |
| Skills | `Get-CopilotSkill`, `Add-CopilotSkill`, `Remove-CopilotSkill`, `Enable-CopilotSkill`, `Disable-CopilotSkill` |
| Inspection | `Get-CopilotInstruction`, `Get-CopilotLspServer` |

When `bin/CopilotPredictor.dll` is present in the built module artifact, import
registers a bundled PSReadLine command predictor named `Copilot`. It provides
case-insensitive substring suggestions for Copilot session IDs (`-ResumeSession`
and `-Id` command sets), MCP server names, plugin names, marketplace names, and
launcher models in the correct parameter value slot. Suggestions come only from
local `~/.copilot` metadata (`$COPILOT_HOME` respected), never from network or
interactive CLI calls. Mutating session/plugin/marketplace/MCP commands
invalidate the predictor cache after successful changes.

`Get-CopilotPlugin`, `Get-CopilotMarketplace`, and `Get-CopilotMarketplacePlugin`
check the native exit code before parsing output. A failed discovery emits a
PowerShell error containing the exit code and CLI diagnostics, with no objects
from that invocation; use `-ErrorAction Stop` to terminate a pipeline. Missing or
invalid native completion evidence is a failure, not a successful empty list. Successful
empty inventories emit neither objects nor errors. Discovery preserves the
caller's `$LASTEXITCODE` and console encoding. `Install-CopilotPlugin` and
`Register-CopilotMarketplace` terminate if their existing-item discovery fails,
even under `-ErrorAction Continue`, rather than proceeding with a mutation.

`Get-CopilotPlugin`, `Get-CopilotMarketplace`, and `Get-CopilotMarketplacePlugin`
prefer native `--json` CLI output (`plugin list --json`, `plugin marketplace list --json`,
and `plugin marketplace browse <name> --json`) with schema validation and fall back
to legacy text parsing only when the CLI reports `--json` as unsupported. Plugin
results retain the existing `Name`, `FullName`, `Marketplace`, and `Version`
contract, and also expose `Enabled`, `Source`, `InstalledFrom`, and `Managed`.
Built-in plugins and `--plugin-dir` mounts are discoverable, but mutation pipelines
(`Enable-CopilotPlugin`, `Disable-CopilotPlugin`, `Update-CopilotPlugin`, and
`Uninstall-CopilotPlugin`) treat them as unmanaged so duplicate detection, enable/disable,
uninstall, and update flows do not confuse them with installable marketplace or direct
plugins. Direct non-marketplace installs (`owner/repo`, git URLs, local directories)
are deprecated by the Copilot CLI; prefer `plugin@marketplace` or verified
`Install-CopilotPlugin -FromGitHub <resource@revision> -DescriptorDigest <sha256:...> -BundleDigest <sha256:...>`.

Compression and file-backed event repair require a successful `.bak` backup before
rewriting events, unless `-NoBackup` is explicitly supplied. Backup copies are
staged beside the event file before replacing the prior backup. A failed backup
stops the operation even under `-ErrorAction Continue`, before event rewriting or
compression's snapshot pruning; the original events and prior backup remain.

`Repair-CopilotSessionEvents` removes empty-ID events and tool completions with
`model: unknown` before relocating out-of-order tool events. Rejected completions
do not count as completed requests; the existing missing-completion policy
generates a replacement when a following turn-end event is available. Valid
events retain their raw lines and fields, and a second repair preserves the
generated completion rather than duplicating it. Use `-EventLines` for in-memory
repair without reading or writing session files.

## Start-Copilot

`Start-Copilot` wraps the `copilot` executable and adds:

- **Automatic session resume** for the current repository and branch — a single session resumes
  automatically, multiple sessions show a picker, and a lone named session
  auto-resumes. Control it with `-NoResume`, `-ResumeLatest`, `-ResumeSession`,
  `-NoAutoResume`, and `-IncludeUnnamed`.
- **Worktree moves** retain eligibility: one unambiguous GitHub `origin` supplies
  the case-insensitive `owner/repository` identity; Azure DevOps `origin` URLs
  supply `organization/project/repository`. Supported ADO forms are
  `https://dev.azure.com/{organization}/{project}/_git/{repository}`,
  `git@ssh.dev.azure.com:v3/{organization}/{project}/{repository}` (or
  `ssh://git@ssh.dev.azure.com/v3/...`), and
  `https://{organization}.visualstudio.com/{project}/_git/{repository}`.
  ADO accepts URL-encoded segments, optional `.git`, and `DefaultCollection`
  before the project in applicable HTTPS forms. Both HTTPS hosts also accept a
  username prefix, such as `https://user@dev.azure.com/...`; the username never
  supplies the organization. HTTPS forms may omit a project that has the
  repository's name: `https://dev.azure.com/{organization}/_git/{repository}`
  and `https://{organization}.visualstudio.com/DefaultCollection/_git/{repository}`
  resolve to `organization/repository/repository`. The repository is decoded and
  its optional `.git` suffix removed before supplying the omitted project.
  Collection names are not mistaken for project names. Password-bearing,
  malformed, and ambiguous authorities remain unsupported and are never logged.
  SSH still requires explicit organization, project, and repository segments.
  Identity is paired with the
  exact checked-out branch. Both metadata fields must match, so another
  repository's same-named branch or another worktree's branch cannot take its
  place. Missing fields are first recovered, when possible, from the latest
  applicable `session.start`, `session.resume`, or `session.context_changed`
  journal context. A later lifecycle boundary replaces, rather than merges with,
  earlier context; conflicting known fields are never overwritten. Legacy
  `DefaultCollection/project/repository` and `project/repository` identities
  require independent organization evidence: a validated
  `organization.visualstudio.com` context hostname, canonical lifecycle identity,
  or one recognized, compatible origin at surviving recorded Git paths. The
  current checkout, matching suffixes, and branch/folder names do not supply an
  organization. Recorded paths never supply today's branch as a historical
  branch. Conflicting origins or provider/hostname evidence do not recover identity.
  An unresolved session falls back only when its recorded directory is the current directory
  and any known field agrees; complete but conflicting metadata never falls
  back. A non-Git directory, detached branch, missing or ambiguous origin, or
  unsupported remote uses exact recorded-directory matching instead. The
  launcher prefers complete and positively recovered identity matches over unresolved directory-only
  candidates; multiple matching sessions retain newest-first selection.
  `-ResumeSession` completion uses the same scope, including `-ChangeDir`.
  `Get-CopilotSession` defaults to this scope; `-All` still searches globally,
  explicit `-Cwd` replaces it with the recorded-path wildcard filter, and `-Id`
  remains an exact global lookup. Other filters narrow rather than expand it.
  Listing output and wildcard filters retain the recorded workspace values;
  only scope matching and launch candidates use the effective identity.
  Recovery never rewrites workspace files, journals, databases, remotes, or CLI
  configuration. Complete identities and known out-of-scope identities avoid
  journal reads. Recovery scans the complete journal without size, line-count,
  or processing-time cutoffs. Fixed-size buffers skip conversation contents,
  including large individual lines; only lifecycle records are materialized
  and deserialized. Missing journals/worktrees leave unresolved metadata.
  An incomplete trailing record or a journal modified during the scan leaves
  recovery unavailable, discards partial evidence, and reports through verbose
  output only. Malformed or unreadable recovery
  evidence emits `InvalidCopilotSessionIdentity` and retains the conservative
  recorded fallback. Use `-ErrorAction Stop` to fail closed.
- **Resume discovery performance:** automatic/latest resume, `-ResumeSession`
  completion, and `Get-CopilotSession` delegate session-state enumeration,
  direct-child validation, single-pass `workspace.yaml` parsing, and complete/excluded
  scope filtering to a single-threaded compiled C# scanner (`SessionStoreScanner`),
  and `Get-CopilotSession` counts `events.jsonl` lines in raw UTF-8 byte buffers.
  Lifecycle identity recovery scans `events.jsonl` in a single buffered byte pass.
  Every invocation discovers the current inventory; there is no persistent or
  cross-invocation cache to invalidate after sessions or identity evidence change.
  No session is dropped because of its age, position, or journal size.
  Directory/path validation, identity recovery, canonical preference and
  newest-first ordering are unchanged. Complete and metadata-excluded identities
  still require no lifecycle journal or recorded-path Git reads. Large incomplete
  or legacy inventories may remain dominated by necessary journal recovery.
  This is module-side discovery, not native CLI conversation loading; ordinary
  `Get-CopilotSession` event counting is a separate path.
  See the [fictional-inventory benchmark and measurements](../../tests/benchmarks/README.md)
  for reproducible cold-process/repeated-invocation results and work counts.
- **Effective launch directory** via `-ChangeDir` (alias `-C`) on both
  `Start-Copilot` and `Get-CopilotLaunchPlan`. Session candidates, branch
  preference, selectors, and MCP path policy use that directory, including
  `-PassThru` and `-WhatIf`. Relative paths resolve from the caller's location;
  the target must be an existing filesystem directory (literal paths, including
  spaces and brackets, are supported). Planning restores the caller's location
  before returning, confirmation, or execution, including on errors. Normal
  plans forward one absolute native `-C` path, avoiding a second relative
  directory change. Explicit resume, selection bypasses, and help/update
  passthrough arguments are unchanged.
- **Sensible defaults** (`--allow-all --experimental`), each disablable with
  `-NoAllowAll` / `-NoExperimental`. Use `-AllowAllTools` for a middle ground
  that auto-approves tools while keeping file-path and URL verification.
- **Current routing and retrieval flags** — typed mappings now cover native
  `--fleet`, `--auto-tier`, repeated `--dynamic-retrieval`, `--no-mouse`, and
  Windows `--no-eager-powershell-resolution`. `-Fleet` requires `-Prompt` or
  `-Interactive`; if you also pass `-Model` with `-AutoTier`, it must be
  `auto`. `-DynamicRetrieval` persists Copilot's saved retrieval setting only
  when the CLI actually launches; `Get-CopilotLaunchPlan`,
  `Start-Copilot -PassThru`, and `-WhatIf` are safe previews that do not start
  a session or write settings.
- **Compatibility switches kept** — `-Version` still forwards hidden native
  `--prefer-version`, and `-EnableReasoningSummaries` still forwards hidden
  `--enable-reasoning-summaries`, even though the current `copilot --help`
  output omits them.
- **More permission & scripting flags** — `-AssistedApproval`
  (`--assisted-approval` safety judge), `-UsageOutputFile` (write usage JSON to
  a file), and `-EnableMcpServer` (also re-enables a settings-disabled MCP
  server for the run).
- **Scoped GitHub MCP authentication** via repeatable `-McpGitHubAuth
  'server=https://host[:port]'` with an explicit `-AdditionalMcpConfig`. Requires
  Copilot CLI **1.0.90-3+**. Only the named remote server at the matching
  HTTPS origin may receive the signed-in GitHub account credential; literal
  `127.0.0.1` or `[::1]` HTTP is also permitted. A missing server, mismatched
  origin, or non-remote server fails before launch. Never pass a token in the
  auth option. Plans retain explicit inline MCP configuration verbatim (do not
  embed secrets there or expose plans publicly); `-WhatIf` redacts inline MCP
  configuration in its displayed command. Neither `-PassThru` nor `-WhatIf`
  retrieves or sends account credentials.
- **Default deny rules** for destructive git operations (force push, hard reset,
  rebase, amend, `git pull`, and similar).
- **Full flag mapping** — model, reasoning effort, MCP enable/disable, plan mode,
  attachments, remote control, and the rest of the Copilot CLI surface.
- **Remote control eligibility** — `-Remote` (or raw `--remote` in
  `-RemainingArgs`) requires a Git worktree with exactly one recognized GitHub
  `origin`: HTTPS, `git@github.com:owner/repository`, or
  `ssh://git@github.com/owner/repository`, with optional `.git`. Detection is
  local, honors Git URL rewrites, and requires neither a tracking branch nor a
  checked-out branch. The effective launch directory, including `-ChangeDir`,
  determines eligibility for new and resumed sessions, not stale recorded
  session metadata. Missing, ambiguous, non-GitHub, or unreadable origins warn
  and emit `--no-remote`, keeping the session local. `-NoRemote` (or raw
  `--no-remote`) wins over a simultaneous enable request. Eligible repositories
  do not opt in automatically. Plans, `-PassThru`, `-WhatIf`, and launches use
  the same policy; help/update passthrough and remote-export flags are unchanged.
  `Resume-CopilotSession` applies this policy to raw remote switches too;
  `Select-CopilotSession` first enters the recorded directory unless
  `-StayInDirectory` is supplied. Tokens after a raw `--` separator remain
  positional arguments, not remote switches.
- **Model completion** suggests `auto` (native model routing) and common model
  names from one shared fallback list. The CLI does not expose a documented
  non-interactive model inventory; these suggestions are not exhaustive, and
  explicit `-Model` values pass through unchanged.
- **PSReadLine command prediction** (when `CopilotPredictor.dll` is available)
  provides fuzzy local suggestions for session IDs, MCP servers, plugins,
  marketplaces, and models in supported parameter slots.
- **Autopilot mode** when a prompt is provided; interactive otherwise.
- **`-PassThru`** returns the resolved launch plan (`Exe`, `Args`,
  `Passthrough`) without launching, so other tools can reuse the built arguments
  and session-resume decision. Add **`-DeferResume`** to skip the resume picker
  and emit no `--resume`, letting an overlay own session selection.
  `Get-CopilotLaunchPlan` exposes the same plan directly — it is the shared core
  `Start-Copilot` delegates to, so an overlay can build identical command lines
  without re-invoking `Start-Copilot`. `-WhatIf` also defers resume while
  rendering the command line, so previews never open the session picker.
- **Terminal recovery** after a non-zero exit (via `Reset-TerminalModes` when
  available).
- **`update` / `help` passthrough** straight to the executable.

```powershell
Start-Copilot "Add unit tests for the auth module"
Start-Copilot -Prompt "Triage these failures" -Fleet
Start-Copilot -Model auto -AutoTier intelligence
Start-Copilot -Model claude-opus-4.7 -ReasoningEffort high
Start-Copilot -PassThru -DynamicRetrieval 'skills=off'   # preview only; does not persist
Start-Copilot -ResumeLatest
Start-Copilot -C ..\another-repo -ResumeLatest
Start-Copilot -NoResume -WhatIf   # preview the command line without launching
$config = '{"mcpServers":{"my-server":{"type":"http","url":"https://mcp.example.org/mcp"}}}'
Start-Copilot -AdditionalMcpConfig $config -McpGitHubAuth 'my-server=https://mcp.example.org'
```

## Custom session selection

Pass `-SessionSelector` to `Start-Copilot`, `Get-CopilotLaunchPlan`, or
`Select-CopilotSession` to replace only the selection UI. No UI package or
terminal-specific adapter is required:

```powershell
$selector = {
    param([object[]]$Sessions)
    $Sessions | Sort-Object UpdatedAt -Descending | Select-Object -First 1
}
$plan = Start-Copilot -PassThru -NoAutoResume -SessionSelector $selector `
    -Model gpt-5.4 -EnableMcpServer my-server
```

The callback receives **one array argument**, ordered newest first, of
`CopilotSession` objects (PowerShell `PSTypeName`) with `Id`, `Name`, `Summary`,
`Branch`, `UpdatedAt`, and `Cwd`. `UpdatedAt` is a `DateTimeOffset`, or may be
null for sessions discovered by `Select-CopilotSession`. `Get-CopilotSession`
remains available for discovery without rendering or launching; the launcher's
existing eligibility, maintenance-session, and branch-preference policy is separate
from its renderer and does not change the general discovery command's results.

Return exactly one typed candidate, or a typed copy with the **same exact ID**.
IDs are matched against the original candidate list and resolved under the
session-state root; returned `Path`, `Cwd`, and other metadata changes are ignored.
Candidates are copied before invoking caller code. Like any supplied scriptblock,
the callback is trusted code, not a sandbox, and should not change process state.
Use `Write-Host` or `Write-Verbose` for UI and diagnostics, not the success stream.

| Outcome | `Start-Copilot` / `Get-CopilotLaunchPlan` | `Select-CopilotSession` |
|---|---|---|
| One valid candidate | Add only `--resume <ID>` to the existing plan | Resume from the original candidate's Cwd, unless `-StayInDirectory` |
| `$null` or no output | Start a new session (apply `-Name` if supplied) | Cancel without launching |
| Zero candidates | Start new without invoking the callback | Existing no-matches error; callback not invoked |
| Exception, unsuppressed error, multiple objects, invalid/noncandidate result, or disappeared selected session | Terminate; no launch or fallback picker | Terminate; no launch or fallback picker |

Automatic single-session resume, lone-named-session preference, and unnamed-stub
filtering remain unchanged. `-IncludeUnnamed` controls only the picker list;
`-NoAutoResume` forces selection even for one candidate. `-ResumeLatest`,
`-ResumeSession`, `-NoResume`, `-SessionId`, `-DeferResume`, and `help`/`update`
passthrough bypass the callback. `Select-CopilotSession` retains its global
discovery and single-match shortcut, without adopting the launcher's heuristics.
`-WhatIf` never invokes the callback.

The selected ID changes only the resume decision: model, MCP configuration,
deny-tool rules, passthrough arguments, and all other launch flags remain intact.
Returning null is **not** a request to abort a new launch; throw an exception if
your launch selector must cancel the entire operation.

Without a custom callback, both pickers use the active PowerShell host's
`PSHostUserInterface.PromptForChoice`, without grid dependencies or console input
loops. The host renders and handles the choices, including in hosts without a
conventional console. Actual choice labels contain a selection key and the
existing normalized `Summary` (name, legacy summary, or unnamed placeholder),
without a separate duplicate list in the prompt message. Each displayed name is
capped at **80 Unicode text elements**, including `...` when truncated;
surrogate pairs and combining sequences remain
intact. Keys and branch suffixes are outside the cap. Branches appear only
beside duplicated displayed names, including truncation/sanitization collisions,
and only when available. Duplicates are detected across all pages, so branch
suffixes do not change when navigating.

Each page contains **up to 22 sessions**, with unique keys
`A B D E F G H I J K L O Q R S T U V W X Y Z`. ConsoleHost displays choices such as
`[A] A - Fix Git completion quoting`; enter `A` to select that session.
`M` selects **Next page**, and `P` selects **Previous page**, when available.
The message gives the current page and session range. Every candidate remains
reachable; keys are reused only on another page, and always map to the exact
original session rather than its displayed name. Identical names and branches
therefore remain unambiguous.

`C` is reserved for global **Cancel** and `N` for launcher **New session**;
the appropriate action appears on every page. Navigation and action keys are
never assigned to sessions. Session labels put the assigned accelerator before
the name, so literal ampersands in names/branches cannot become ConsoleHost
hotkeys and remain visible as data. Choice help (`?` in ConsoleHost) contains
the full, untruncated normalized name, exact ID, repository, branch, working
directory, update timestamp, and event count when available. Terminal control
characters and Unicode line/paragraph separators in names and branches are
replaced with spaces in labels and help; ordinary Unicode is preserved.

There is **no default choice** (`defaultChoice = -1`); blank input is not an
implicit resume or new-session request. `Select-CopilotSession` offers **Cancel**
to return without launching; the launcher offers **New session** to continue
without resuming. Unsupported/unavailable prompting, host exceptions (including
noninteractive input errors), and out-of-range responses terminate without a
fallback UI or launch. Supply `-SessionSelector` or an explicit selection/bypass
parameter when prompting is unavailable. Callbacks own any UI they use and still
work without console access.

Selection is separate from confirmation: `-Confirm`, `$ConfirmPreference`, and
`-WhatIf` retain PowerShell's standard `ShouldProcess` behavior. Previews do not
open either the native picker or a custom selector.

## Session discovery and cleanup

`Get-CopilotSession` without arguments still returns sessions for the current
directory. `-Repository`, `-Branch`, and `-Summary` narrow that scope; use `-All`
to search globally. Explicit `-Cwd` replaces the implicit current-directory
restriction, with or without `-All`.

The four string filters accept case-insensitive PowerShell wildcard patterns
and combine with **AND**. They match recorded strings, not resolved filesystem
paths: separators and trailing separators are not normalized, and wildcard
characters in literal paths must be escaped with a PowerShell backtick.
Missing or empty Repository, Branch, or Cwd does not match even `'*'`.
Summary matches the displayed value: `name`, then legacy `summary`, then
`'(no summary)'` for unnamed sessions.

Workspace metadata readers and writers share block boundaries: field-looking
text inside a literal (`|`, `|-`) or folded (`>`, `>-`) scalar remains text,
not session metadata. Renaming preserves the full multiline name and summary
in `workspace.yaml`, without changing the recorded branch, working directory,
or timestamps; discovery retains its existing first-line display-name behavior.
Rewrites target only the actual field, retaining its indentation and the file's
line-ending style. These helpers handle the CLI's simple flat workspace shape,
not general YAML: existing `+` headers and header comments are recognized, but
explicit indentation indicators, nested mappings, and full YAML
folding/chomping semantics are not supported.

| Date filter | Meaning |
|---|---|
| `-UpdatedBefore <DateTimeOffset>` | `UpdatedAt` is strictly before the given instant. Prefer ISO 8601 with `Z` or an explicit offset. Offset-less input means local time; date-only input means local midnight, not the end of the day. |
| `-OlderThan <TimeSpan>` | `UpdatedAt` is strictly more than the positive elapsed duration ago. The UTC clock is sampled once for the invocation. Use `New-TimeSpan -Days 30`, not a bare number; days are 24-hour periods, not calendar days. |

Both date filters can be combined; the earlier cutoff wins. Sessions with missing
UpdatedAt are excluded when either is supplied, without falling back to CreatedAt
or filesystem timestamps. Sessions without workspace metadata are still skipped.
Output remains sorted by UpdatedAt descending.
Metadata and date filters are applied before identity recovery and before
counting `events.jsonl` lines: unrelated locked or large event files do not
block selective listings. Returned sessions still include `EventCount` and
`EventSize`, and unreadable events for a matching session still produce an error.
Pass `-SkipEventCount` to skip reading `events.jsonl` for line counts while
still populating `EventSize`.
Malformed `created_at` or `updated_at` skips only that session and writes an
error identifying its ID and field; no timestamp is invented and no files are
changed. Use `-ErrorAction Stop` when feeding a listing into cleanup so any
malformed session aborts the operation rather than producing a partial inventory.

`-Id` remains an exact, directory-independent lookup, cannot be combined with
filters or `-All`, and retains the session-root guard. `Select-CopilotSession`
uses the same matching logic but still searches **all** directories by default,
supports wildcard IDs, and applies `-First` after filtering and sorting.
Discovery treats home, session directory, and session file paths literally,
including paths with brackets; only recorded metadata filters use wildcards.

```powershell
Get-CopilotSession -All -Repository 'owner/*' -Branch 'feature/*' -Summary '*cleanup*'
Get-CopilotSession -Cwd (Join-Path $HOME 'projects' '*')
Select-CopilotSession -Repository 'owner/repo' -Summary '*investigate*' -First 1

# Capture and inspect the exact batch before deletion.
$stale = Get-CopilotSession -All -Repository 'owner/repo' `
    -UpdatedBefore '2026-08-01T00:00:00Z' -OlderThan (New-TimeSpan -Days 30)
$stale | Remove-CopilotSession -WhatIf
$stale | Remove-CopilotSession -Confirm
```

Cleanup remains an explicit pipeline into `Remove-CopilotSession`: discovery
never deletes anything, and removal re-resolves each ID rather than trusting
the pipeline object's Path.

## Session merge failure handling

`Merge-CopilotSession` checks artifact paths in `files`, `research`, and
`rewind-snapshots/backups` before creating the destination. Differing-content
files and file/directory conflicts terminate the merge and leave all sources
unchanged.
Paths are compared case-insensitively. Overlapping regular files are allowed when
their SHA-256 hashes match, preserving harmless identical-content copies at the
same relative path. Differing contents, read/hash failures, and invalid hash
results abort the merge. It does not rename artifacts or rewrite references.

Shared directories may merge when their descendants do not conflict. Names are
handled literally, including wildcard characters; hidden artifacts and nested
rewind backup directories are included. Symbolic links and other reparse points
are rejected rather than followed. Optional artifact directories may be absent.
`-WhatIf` previews the merge without performing artifact inspection or copying.

`Merge-CopilotSession` stops on required source-read or destination
create/copy/write/repair failures, even with `-ErrorAction Continue`. A failure
during destination construction leaves all source sessions intact and triggers
cleanup of only the partial destination. If cleanup also fails, a warning
identifies the remaining destination without replacing the original error.

`-RemoveSource` remains opt-in and starts only after destination construction,
repair, and read-back complete without errors. `-WhatIf` creates or removes
nothing. Merge failure handling does not change the caller's error-action
preference.

### Checkpoint bodies

Checkpoint files are copied with their existing relative paths, including nested
and unindexed files. The root `checkpoints/index.md` is generated from the source
indexes rather than copied, so it is excluded from body collisions; checkpoint
bodies still use the same differing-content/type conflict policy.

The supported index is the existing `# | Title | File` Markdown table, with a
plain relative file path in each numbered row's File column. Only row numbers are
renumbered; titles and file references are preserved. Markdown-link file syntax,
rooted/parent-traversal/drive-qualified paths, components ending in dots or spaces,
references to the generated index, missing bodies, non-file bodies, and links are
rejected. Unsupported table rows or index formats also fail explicitly.

Before source removal, the generated index is read back, each retained reference
must resolve to a regular destination file, and all checkpoint entries (including
unindexed files) must be present. Copied content is checked against the sources
using the shared SHA-256 collision validation.

## MCP configuration management

`Register-CopilotMcpServer` and `Unregister-CopilotMcpServer` delegate to the
native CLI for ordinary `~/.copilot/mcp-config.json` files, preserving native
arguments and validation. Registration also exposes the native `--tools` and
`--timeout <ms>` options as `-Tools` and `-TimeoutMilliseconds` (`-Timeout`).
`-Tools` preserves the CLI's three distinct meanings: `'*'` enables all tools,
`''` enables none, and a comma-separated list limits the server to specific
tools. `Get-CopilotMcpServer` exposes the native `Enabled` state and `Tools`
filter from `copilot mcp list --json`, alongside the existing Name, Source,
Type, Command/Args, and Url properties; native failures or invalid JSON now
raise a PowerShell error instead of emitting partial results.

If `~/.copilot/mcp-config.json` is a symbolic link, both mutation commands fail
before invoking the native mutation, which would otherwise replace the link.
This also applies to pipeline removal and to relative, chained, or dangling
links; neither the link nor its target is modified.

For symlink-managed configuration, edit the target file directly or use the
tool that manages it. The error identifies the link and its target; relative
targets are relative to the link's containing directory. `-WhatIf` still
previews the operation without invoking the native command, and `-Confirm`
still controls whether an operation proceeds.

## MCP autoConnect policy

`Start-Copilot` reads the `autoConnect` field on each server in your Copilot CLI
MCP configuration and decides which servers to disable at startup (passing
`--disable-mcp-server` for the ones that should stay off). This is an extension
`Start-Copilot` layers on top of the base CLI — the `[path globs]` form below is
interpreted by `Start-Copilot`, not by `copilot` itself.

| `autoConnect` value | Behavior |
|---|---|
| `true` or omitted | Server is always enabled. |
| `false` | Left to the CLI's native lazy/dormant handling (not force-disabled). |
| `["glob", ...]` | Enabled **only** when the effective launch directory (`-ChangeDir` / `-C`, or the current directory when omitted) matches one of the path globs; otherwise disabled for this launch. |

The path-glob form is useful for MCP servers that are only relevant in certain
repositories. For example, a server configured with
`"autoConnect": ["D:\\work\\*"]` connects only when you launch from under
`D:\work`. Use `-EnableMcpServer <name>` to force a server on regardless of its
`autoConnect` policy — this also passes the CLI's native `--enable-mcp-server`,
so a server disabled in your Copilot settings is enabled for the run — or
`-DisableMcpServer <name>` to force one off.

## Requirements

- PowerShell 7.4 or later.
- GitHub Copilot CLI (`copilot`) on `PATH`.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
