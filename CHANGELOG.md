# Changelog

This repository contains independently versioned modules; detailed changes live
in each module's `CHANGELOG.md`. Versions change only when a release is cut, so
between releases this file tracks catalog-level changes under `[Unreleased]`.

## [Unreleased]

### Added
- Detailed DocFX reference documentation and automated coverage enforcement for
  non-cmdlet module capabilities: build-time generated class-based DSC v3
  resource pages (`docs/modules/<Module>/DscResources/<Resource>.md`), authored
  PSReadLine command predictor reference pages (`<Module>-predictors.md`) for
  all 10 predictors across 8 modules, authored native CLI and parameter
  argument completer reference pages (`<Module>-completers.md`) with cmdlet
  parameter cross-links, and enforcement checks in `build/Test-Modules.ps1`,
  `tests/Build.Tests.ps1`, and `.github/workflows/pages.yml` while keeping
  `Private/` helpers excluded. (Closes #539.)
- Build-time DocFX cmdlet reference generator (`build/Build-CmdletDocs.ps1`)
  producing module-scoped online documentation pages for all exported functions
  and compiled cmdlets across all catalog modules, wired `HelpUri` and
  `Get-Help -Online` across every exported command, added MAML XML help for
  `Shmuelie.Windows.Cmdlets.dll` and `Get-AppInstallerApp`, and enforced
  coverage in `build/Test-Modules.ps1`, `tests/Build.Tests.ps1`, and
  `.github/workflows/pages.yml`. (Closes #526.)

### Changed
- Prevented hitting the 10 GB GitHub Actions cache limit by switching pull
  request and release-tag cache steps in `.github/workflows/ci.yml`,
  `.github/workflows/pages.yml`, and `.github/workflows/publish-module.yml` to
  read-only `actions/cache/restore` (saving caches only on `main`), and adding
  `.github/workflows/cleanup-pr-caches.yml` to delete caches scoped to closed
  PR refs. (Closes #556.)
- Aligned the DocFX documentation site with the shared `docfx-sites` style
  guide: added brand/favicon/social-preview assets under `assets/` staged to
  `images/`, added the `docs/template/` overlay (`conceptual.extension.js`,
  `layout/_master.tmpl`, `public/main.css`, `public/main.js` icon links,
  `public/share.js`), enabled landing layout and per-page `description:`
  frontmatter across `docs/`, added DocFX `sitemap` and `docs/robots.txt`, and
  hardened `.github/workflows/pages.yml` into least-privilege SHA-pinned
  `build-pr`/`build`/`deploy` jobs with post-build HTML/asset verification.
  (Fixes #488.)
- Split the documentation site's monolithic `docs/modules.md` page into
  dedicated per-module pages under `docs/modules/<Module>.md` with an overview
  at `docs/modules/index.md` and an alphabetical sidebar TOC in
  `docs/modules/toc.yml`. Updated site/README links, contributor docs, and
  `build/Test-Modules.ps1` to validate per-module pages, TOC entries, and
  recursive `docs/` links.
- Switched the GitHub Pages documentation site under `docs/` from Jekyll
  (`docs/_config.yml`, `actions/jekyll-build-pages`) to DocFX (`docs/docfx.json`,
  `docs/toc.yml`, `modern` template with search and GitHub source links) pinned
  in `.config/dotnet-tools.json`. Updated `.github/workflows/pages.yml` to
  validate DocFX builds with `--warningsAsErrors` on pull requests and deploy
  `docs/_site` on pushes to `main`, and updated `build/Test-Modules.ps1` and
  contributor docs accordingly. (Fixes #473.)
- Improved CI validation speed in `.github/workflows/ci.yml` and
  `.github/workflows/publish-module.yml` by caching NuGet packages and Pester
  6.x, building modules in parallel in `build/Test-Modules.ps1` and
  `validate-portable`, adding `-ExcludePath` and deterministic balanced
  `-ShardIndex`/`-ShardCount` test sharding to `build/Invoke-Tests.ps1`, and
  fanning out Windows build and test suites across parallel jobs behind the
  required `validate` aggregator check. (Fixes #465.)
- Standardized every catalog module onto a one-file-per-command layout
  (`Public/<Verb-Noun>.ps1` for exported functions, `Private/<Topic>.ps1` for
  internal helpers, `DscResources/<Resource>.ps1` for `Shmuelie.Dsc` class-based
  resources, and thin `<Module>.psm1` loaders with no inline definitions).
  `build/Build-Module.ps1` stages `Private/` and `Public/` and assembles
  `DscResources/*.ps1` directly into the staged `Shmuelie.Dsc.psm1` so
  `using module` and DSC v3 discovery work without keeping a monolithic source
  `.psm1`, and `build/Test-Modules.ps1` enforces the layout across the catalog.
  Updated `docs/contributing.md` and `.github/copilot-instructions.md` to
  document the convention. (Fixes #429.)

### Fixed
- Harden Windows CI validation against transient file locks and generated build
  artifacts: `build/Test-Modules.ps1` ignores `.nuget`, `bin`, and `obj`
  subdirectories during Markdown link checks, `build/Build-Module.ps1` removes
  previously unset `PSMOD_VALIDATE_MANIFEST` entries instead of leaving empty
  strings and retries temporary predictor-build cleanup, and
  `tests/Shmuelie.Git.Tests.ps1` retries transient Windows file-lock errors
  during `TestDrive` repository teardown. (Fixes #454.)
- DevTunnel's synthetic capture-timeout test separates owned-child readiness
  failures from timeout assertions, removes JSON-module startup from PID
  publication, and covers delayed startup with exact-PID cleanup. (Fixes #371.)
- Literal build-path fixtures derive the stage version from the copied module
  manifest, preserving path and neighbor checks across module releases.
- `Build-Module.ps1` treats source, output, copy, lookup, and cleanup paths
  literally and validates the owned output directory before replacing it.
  Bracketed repository/output paths no longer select or delete sibling
  artifacts. Isolated temporary views retain framework manifest validation for
  affected paths; child-process import/removal still checks the actual staged
  module. (Fixes #257.)
- `Invoke-Tests.ps1` bounds framework selection and fallback installation to
  the supported major version, keeping local, CI, and publication policy
  consistent even when newer major versions are installed. (Fixes #221.)
- `Build-Module.ps1` now calls `GC.Collect` + `WaitForPendingFinalizers` after
  `Remove-Module` and wraps the stage-directory deletion in a targeted retry
  (catching only IO/access-denied errors), so calling it twice for
  `Shmuelie.Git` or `Shmuelie.Windows` in the same process no longer fails with
  a locked-DLL access-denied error on the stage directory. (Fixes #154.)
- Replaced all hard-coded Windows path separators (`'bin\foo.dll'`,
  `'modules\Module'`, `"docs\$file"`, etc.) in build scripts, module loaders,
  and test files with multi-segment `Join-Path` calls, so portable modules
  build and import correctly on Linux and macOS. (Fixes #155.)

### Added
- Extend `build/Publish-Module.ps1` and `.github/workflows/publish-module.yml`
  to publish released modules to the GitHub Packages NuGet v3 feed
  (`https://nuget.pkg.github.com/<owner>/index.json`) in addition to the
  PowerShell Gallery, injecting `<repository type="git" url="..." />` metadata
  into the packed `.nuspec` so `GITHUB_TOKEN` (`packages: write`) authenticates
  without extra long-lived secrets. (Fixes #457.)
- Add the independently versioned `Shmuelie.DevTunnel` module to build,
  validation, portable CI, publication, and documentation catalogs.
- Existing portable CI selects the two owned DSC symbolic-link filesystem
  regressions and requires actual case-sensitive coverage without skipped cases.
- Build, validation, publishing, portable CI, and documentation catalogs include
  the independently versioned `Shmuelie.PackageManagement` foundation module.
- Add `Shmuelie.DotNet` to the module catalog, build/publish selectors, and
  Windows/Ubuntu validation. Its initial version is 0.1.0; Utilities retains
  lazy compatibility wrappers until Utilities 1.0.
- Contributor and Copilot instructions now document **bash port parity**:
  changes that also apply to [`shmuelie/bash-scripts`](https://github.com/shmuelie/bash-scripts)
  should be tracked with an `upstream-parity` issue filed in that repo
  (`.github/copilot-instructions.md`, `docs/contributing.md`).
- CI job `validate-portable` on `ubuntu-latest` builds and imports the five
  portable modules (Git, Copilot, Node, Utilities, Dsc) and runs the new
  `Build.Tests.ps1` repeat-build suite, providing cross-platform separator and
  GC-release coverage.
- `tests/Build.Tests.ps1`: Pester tests validating that `Build-Module.ps1` can
  be called twice consecutively in the same process for `Shmuelie.Git` (and
  `Shmuelie.Windows` on Windows) without DLL-lock failures.

### Changed
- Separate AppInstallManager development into an unpublished experimental module
  with explicit build/fake-test entry points. Supported Windows packaging and
  default validation no longer depend on the experimental project. Share
  publication policy between scripts and workflows, rejecting experimental
  modules and experimental content in Windows artifacts.
- Skip automated build/test jobs for draft PRs and start them when ready for
  review, allowing code-only work while validation is explicitly paused.
- The test suite and shared runner target stable Pester 6.2+ within major version
  6, superseding the temporary 5.x compatibility pin. Selection and installation
  exclude prereleases and newer majors, and imports use the selected module's
  exact path. Copilot selector and portable package-provider tests explicitly
  model dependency discovery instead of relying on unmatched filtered mocks to
  invoke the original command.
- `Build-Module.ps1` now compiles the `Shmuelie.Windows` binary cmdlet project
  (`Shmuelie.Windows.Cmdlets.csproj`) into the staged `bin` folder, mirroring the
  existing `Shmuelie.Git` predictor build. This establishes the reusable
  C#-binary-cmdlet build/load/test pattern for the module.
- Document expected module import startup costs in the generated documentation
  site.
- `Build-Module.ps1` now stages optional module `Classes` folders for shared
  PowerShell class definitions.
- Flattened module script layout by moving `Public/*.ps1` files into each module
  root. Module loaders and `Build-Module.ps1` now discover/stage root-level
  scripts; the build still fails fast when a module declares functions but has
  no script files.

### Added
- New `Shmuelie.VisualStudio` module: Visual Studio version discovery and nested
  developer shell launch helpers, wired into build, publish workflow, tests, and
  documentation.
- New `Shmuelie.Windows` module for six Windows-only cmdlets moved out of `Shmuelie.Utilities`; `Shmuelie.Utilities` is bumped to 0.3.0 for the breaking catalog change.
- New `Shmuelie.Dsc` module: class-based DSC v3 resources (`SavePSResource`,
  `SymbolicLink`, `CopilotPlugin`, `CopilotMarketplace`, `UvTool`), wired into
  the build, publish workflow, and documentation site.
- GitHub Pages documentation workflow now redeploys automatically when docs or its workflow change.
- Pester v5 unit test suite under `tests/`, a `build/Invoke-Tests.ps1` runner,
  and CI wiring (`ci.yml` plus a gate in `publish-module.yml`) so behavioral
  tests of exported functions run alongside `Test-Modules.ps1`. Coverage
  includes `Get-GitStatusSummary`, `Format-GitStatusSegment`, `Format-Duration`,
  `Get-CopilotLaunchPlan`, `Find-StaleBranch`, and the pure `Shmuelie.Utilities`
  helpers.

## [0.1.0] - 2026-08-05

### Added
- New `Shmuelie.Windows` module for six Windows-only cmdlets moved out of `Shmuelie.Utilities`; `Shmuelie.Utilities` is bumped to 0.3.0 for the breaking catalog change.
- Initial `Shmuelie.Git`, `Shmuelie.Copilot`, `Shmuelie.Node`, and
  `Shmuelie.Utilities` modules, all published at 0.1.0.
- Independent build, validation, publishing, and documentation infrastructure,
  including a public-content scan, per-module `CHANGELOG.md` and version checks,
  and a Markdown documentation site with a Jekyll build.

### Notes
- Public modules export no command aliases (they are added downstream by a
  profile or overlay); the build enforces this.
- The publish workflow now runs the module validation (`Test-Modules.ps1`)
  before publishing, so the publish path is gated by the same checks as CI.
