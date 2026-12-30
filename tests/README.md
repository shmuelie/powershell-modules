# Tests

[Pester](https://pester.dev/) v6 unit tests for the modules in this repository.

## Layout

One `*.Tests.ps1` file per module. Each file imports the module directly from
`modules/<Module>/<Module>.psd1` (source, not a built artifact) so tests run
without a full build.

Unpublished AppInstallManager tests and their compiled fakes live separately
under `experimental/Shmuelie.AppInstall.Experimental/tests/`, outside default
discovery. When explicitly authorized, use
`./build/Invoke-Tests.ps1 -Path ./experimental/Shmuelie.AppInstall.Experimental/tests`.
This does not authorize live API calls or publication. Ordinary Windows tests
retain the supported AppInstaller command coverage and check that imports and
packages cannot expose experimental commands, including with stale source assets.

- `Shmuelie.Git.Tests.ps1` — table-driven `Get-GitStatusSummary` coverage against
  real temporary git repositories (non-repo, clean, staged/working/untracked
  changes, and ahead-of-upstream tracking), plus `Format-GitStatusSegment`
  rendering (relation indicators, index/working/conflict counts, untracked
  folding, and `-ShowChangeCounts:$false`) driven by synthetic summaries.
- `Shmuelie.Utilities.Tests.ps1` — pure helpers (`Test-IsElevated`,
  `Get-SessionTitle`, `New-GlobalConstant`, `New-PathVariable`,
  `Import-ModuleSafe`, `Invoke-InLocation`) and `Format-Duration` boundary/
  rounding cases.
- `Shmuelie.PackageManagement.Tests.ps1` - deterministic fake-provider coverage
  for selection, options, lazy dependencies, result preservation, failures,
  fail-fast control, previews, and confirmation, plus mocked canonical DotNet
  provider discovery, options, per-tool updates, and observed-version outcomes.
- `Shmuelie.DotNet.Tests.ps1` - canonical .NET tool parsing, parameter and
  pipeline contracts, scope selection, typed results, failure reporting,
  `ShouldProcess`, isolated import, and publishable module layout.
- `Shmuelie.DevTunnel.Tests.ps1` - deterministic CLI argument/output/error,
  preview/confirmation, access-default, validation, and owned-process lifecycle
  coverage using mocks and fake executables; no live authentication or tunnels.
- `Shmuelie.GitHub.Tests.ps1` - deterministic mocked `gh` CLI coverage for
  argument validation, JSON parsing, multi-account scoped `GH_TOKEN` handling,
  `-WhatIf`/`-Confirm`, and error redaction without live GitHub calls.
- `Shmuelie.MicrosoftStore.Tests.ps1` - deterministic mocked `store.exe`
  `--format jsonl` coverage for discovery and category commands, argument
  validation, error envelopes, and non-Windows / missing-CLI fail-closed paths.
- `Invoke-Tests.Tests.ps1` - stable supported Pester version selection, bounded
  installation fallback, runner configuration, and failure propagation.
  Module discovery, installation, imports, and test execution are mocked.
- `ModulePublication.Tests.ps1` - supported publication catalog and Windows
  artifact boundary, with fail-closed build and publication stubs.

## Running

```powershell
./build/Invoke-Tests.ps1                       # whole suite
./build/Invoke-Tests.ps1 -Path tests/Shmuelie.Git.Tests.ps1   # one file
```

The runner selects the newest installed stable Pester `>=6.2.0` and `<7.0.0`,
installing within that same range if needed. Prereleases and Pester 7 or later
do not take precedence. The selected module is imported by its exact path.
The runner fails on any failing test. CI runs it in
`.github/workflows/ci.yml`, and it gates publishing in
`.github/workflows/publish-module.yml`.

The Copilot test file includes one **live, read-only compatibility smoke test**
for `copilot plugin list --json`. It is **opt-in only** so the default suite
stays hermetic and deterministic. To run it explicitly, set
`SHMUELIE_COPILOT_LIVE_COMPATIBILITY_TEST=1` for the test process before
invoking `./build/Invoke-Tests.ps1`.

Draft pull requests skip automated build/test jobs. Marking a PR ready for review
starts the required checks; do not do so while validation is on hold.

Parameter-filtered mocks must explicitly cover every expected call. Use
fail-closed stubs for external operations and never add a fallback that runs
real package updates, credential operations, or deployments. Dependency
discovery mocks should return allowlisted metadata, not unconditional success.
