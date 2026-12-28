# Shmuelie.Tui.Spectre

Cross-platform PowerShell 7.4+ compiled cmdlets exposing
[`Spectre.Console`](https://spectreconsole.net/) rich terminal markup,
composable layout and data widgets, live/progress/status displays, and
interactive prompts.

**Version:** 0.1.0

## Features

- **Isolated dependencies:** Bundles `Spectre.Console` inside a private
  `AssemblyLoadContext` (`bin/lib/`) so it never conflicts with other PowerShell
  modules or pollutes `AssemblyLoadContext.Default`.
- **Composable renderable pipeline:** `New-Spectre*` cmdlets emit
  `SpectreRenderable` objects that nest cleanly inside panels, grids, columns,
  rows, trees, and live displays, and pipe directly into `Write-SpectreHost`.
- **Safety & accessibility:** `ConvertTo-SpectreEscapedMarkup` escapes markup
  tokens and strips raw VT control sequences; widgets escape untrusted text by
  default (`-AllowMarkup` opts in); honors `NO_COLOR`; prompts fail closed in
  non-interactive hosts without conflating input prompts with `ShouldProcess`.
- **Runspace-safe live updates:** `Invoke-SpectreStatus`,
  `Invoke-SpectreProgress`, and `Invoke-SpectreLive` execute PowerShell
  scriptblocks synchronously on the active pipeline thread, propagate `Ctrl+C`
  (`StopProcessing()`), and restore terminal cursor visibility in `finally`.

## Commands

### Markup & Output

| Command | Description |
|---|---|
| `Write-SpectreHost` | Renders `SpectreRenderable` widgets or text directly to the active Spectre console |
| `Write-SpectreMarkup` | Renders Spectre markup with optional `-Style`, `-Escape`, and `-NoNewline` |
| `ConvertTo-SpectreEscapedMarkup` | Escapes untrusted text for Spectre markup and strips unsafe VT/ANSI sequences by default |
| `Write-SpectreException` | Renders a `.NET` `Exception` or PowerShell `ErrorRecord` with rich Spectre formatting |
| `Get-SpectreCapabilities` | Inspects active terminal capabilities (`Ansi`, `Interactive`, `Unicode`, `ColorSystem`, `NoColor`, dimensions) |

### Composable Widgets & Layouts

| Command | Description |
|---|---|
| `New-SpectreTable` | Builds a `Table` from piped objects or explicit `-Column`/`-Row` inputs |
| `New-SpectrePanel` | Wraps text or nested `SpectreRenderable` widgets inside a bordered `Panel` |
| `New-SpectreRule` | Builds a horizontal divider `Rule` with optional title, alignment, and style |
| `New-SpectreTree` | Builds a hierarchical `Tree` from nested hashtables, arrays, or renderables |
| `New-SpectreBarChart` | Builds a horizontal `BarChart` from `{ Label; Value; Color }` items |
| `New-SpectreBreakdownChart` | Builds a proportional `BreakdownChart` from `{ Label; Value; Color }` items |
| `New-SpectreGrid` | Builds a multi-column `Grid` of composable renderables |
| `New-SpectreColumns` | Arranges items side-by-side in responsive `Columns` |
| `New-SpectreRows` | Stacks items vertically in `Rows` |
| `New-SpectreFigletText` | Builds a large ASCII banner `FigletText` |
| `New-SpectreCalendar` | Builds a monthly `Calendar` with optional highlighted event dates |
| `New-SpectreTextPath` | Builds a colorized filesystem `TextPath` |

### Progress, Status & Live Displays

| Command | Description |
|---|---|
| `Invoke-SpectreStatus` | Runs a scriptblock with an animated status spinner and dynamic status updates |
| `Invoke-SpectreProgress` | Runs a scriptblock with multi-task progress bars (`$ctx.AddTask(...)`) |
| `Invoke-SpectreLive` | Runs a scriptblock with a live-updating renderable region (`$ctx.UpdateTarget(...)`) |

### Interactive Prompts

| Command | Description |
|---|---|
| `Read-SpectreText` | Prompts for text or masked secret input with validation, choices, and defaults |
| `Read-SpectreConfirm` | Prompts for a yes/no boolean confirmation |
| `Read-SpectreSelection` | Single-selection list preserving exact PowerShell object references (supports search & paging) |
| `Read-SpectreMultiSelection` | Multi-selection checkbox list preserving exact PowerShell object references |

## Examples

```powershell
# Compose a table inside a panel and render it
Get-ChildItem | Select-Object Name, Length |
    New-SpectreTable -Title 'Files' -Border Rounded |
    New-SpectrePanel -Header '[bold green]Workspace[/]' -AllowMarkup |
    Write-SpectreHost

# Safely render untrusted text
$safe = ConvertTo-SpectreEscapedMarkup '[red]untrusted[/]'
Write-SpectreMarkup "Value: $safe"

# Multi-task progress display
Invoke-SpectreProgress -ScriptBlock {
    param($ctx)
    $task = $ctx.AddTask('Building packages', 100)
    $task.Increment(100)
}
```
