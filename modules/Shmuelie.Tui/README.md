# Shmuelie.Tui

Cross-platform, zero-dependency interactive VT/ANSI TUI selector for PowerShell
7.4+ on Windows, Linux, and macOS.

**Version:** 0.1.0

## Commands

| Command | Description |
|---|---|
| `Select-TuiItem` | Interactive filterable list selector with responsive preview pane, custom actions, Unicode/VT safety, and always-typed `TuiSelectionResult` output |

## Key features

- **Zero external dependencies:** Self-contained compiled C# (`net8.0`) VT/ANSI
  engine — no `fzf`, `Terminal.Gui`, or `Spectre.Console` required.
- **Always-typed return contract:** `Select-TuiItem` always returns a
  `Shmuelie.Tui.TuiSelectionResult` with `Kind` (`Item`, `Action`, or
  `Cancelled`), `SelectedItem`, `SelectedItems`, `ActionKey`, `ActionLabel`, and
  `Query`, preserving exact original PowerShell objects.
- **Navigation & live filtering:** `Up`/`Down`, `PageUp`/`PageDown`,
  `Home`/`End`, `Space` (in `-MultiSelect`), incremental substring/fuzzy
  filtering, `Ctrl+U` clear filter, `Ctrl+P` toggle preview, `Alt+Up`/`Alt+Down`
  preview scroll, `F1` full-details overlay, and `Esc`/`Ctrl+C` cancellation
  with no accidental default selection.
- **Responsive preview layouts:** Side-by-side (`Wide`), stacked (`Medium`),
  and list-only (`Compact`), recalculating cleanly on terminal resize.
- **Safety & accessibility:** Sanitizes ANSI/VT escape sequences and control
  characters from untrusted labels/previews, truncates using grapheme-cluster
  and East Asian/emoji display widths, honors `NO_COLOR`, always restores
  terminal state on exit or error, and fails closed on non-interactive hosts.

## Example

```powershell
$result = Get-ChildItem | Select-TuiItem -Title 'Pick a file' -LabelProperty Name -SearchProperty FullName -Action @(
    @{ Key = 'New'; Label = 'Create new file'; Shortcut = 'N' }
)
switch ($result.Kind) {
    'Item'      { $result.SelectedItem }
    'Action'    { "Action chosen: $($result.ActionKey)" }
    'Cancelled' { 'Cancelled' }
}
```
