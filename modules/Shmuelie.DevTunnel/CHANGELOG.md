# Changelog

All notable changes to this module are documented here.

## [Unreleased]

## [0.2.1] - 2026-12-27

### Added
- Wired canonical `HelpUri` and `Get-Help -Online` to published DocFX cmdlet reference pages across all exported commands. (#526)

## [0.2.0] - 2026-12-16

### Added
- Bundled `DevTunnelPredictor.dll` command predictor for fuzzy tunnel-ID
  suggestions on tunnel lifecycle, port, access, and token commands, with lazy
  background refresh and fail-closed behavior.

### Changed
- Invalidates the predictor tunnel-ID cache after successful `New-DevTunnel`
  and `Remove-DevTunnel` mutations.

## [0.1.0] - 2026-10-14

### Added
- Initial DevTunnel CLI wrappers for accounts, tunnel lifecycle, hosting,
  connections, ports, access rules/tokens, default selection, and diagnostics.
- PowerShell confirmation, native argument boundaries, version validation,
  JSON-derived output, and owned foreground process cleanup. Implements #353.
