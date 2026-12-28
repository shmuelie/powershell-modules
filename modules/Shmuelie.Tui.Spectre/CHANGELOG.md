# Changelog

All notable changes to this module are documented here. Pending changes live
under [Unreleased]; versions change only when a release is cut.

## [Unreleased]

## [0.1.0] - 2026-12-28

### Added
- Initial `Shmuelie.Tui.Spectre` cross-platform PowerShell 7.4+ compiled module
  exposing `Spectre.Console` inside an isolated `AssemblyLoadContext` (`bin/lib/`):
  - Markup & output: `Write-SpectreHost`, `Write-SpectreMarkup`,
    `ConvertTo-SpectreEscapedMarkup`, `Write-SpectreException`,
    `Get-SpectreCapabilities`.
  - Composable `IRenderable` widgets & layouts: `New-SpectreTable`,
    `New-SpectrePanel`, `New-SpectreRule`, `New-SpectreTree`,
    `New-SpectreBarChart`, `New-SpectreBreakdownChart`, `New-SpectreGrid`,
    `New-SpectreColumns`, `New-SpectreRows`, `New-SpectreFigletText`,
    `New-SpectreCalendar`, `New-SpectreTextPath`.
  - Runspace-safe live displays: `Invoke-SpectreStatus`,
    `Invoke-SpectreProgress`, `Invoke-SpectreLive`.
  - Fail-closed interactive prompts: `Read-SpectreText`, `Read-SpectreConfirm`,
    `Read-SpectreSelection`, `Read-SpectreMultiSelection`. (#528)
