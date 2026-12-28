# Changelog

All notable changes to this module are documented here. Pending changes live
under [Unreleased]; versions change only when a release is cut.

## [Unreleased]

## [0.1.0] - 2026-12-27

### Added
- Initial `Shmuelie.Tui` cross-platform PowerShell 7.4+ compiled C# VT/ANSI
  selector module exporting `Select-TuiItem` with always-typed
  `TuiSelectionResult` output (`Item`, `Action`, `Cancelled`), live
  substring/fuzzy filtering, responsive Wide/Medium/Compact preview layouts,
  custom actions with non-conflicting `Ctrl+<Key>` shortcuts, grapheme/CJK
  display-width truncation, ANSI/control-character sanitization, `NO_COLOR`
  support, guaranteed terminal restoration, and fail-closed non-interactive
  host gating.
