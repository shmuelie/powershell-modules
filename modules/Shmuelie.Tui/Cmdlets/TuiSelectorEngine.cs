using System.Text;

namespace Shmuelie.Tui;

/// <summary>
/// Self-contained VT/ANSI interactive selector engine with responsive preview
/// layout, live filtering, custom actions, keyboard navigation, and guaranteed
/// terminal state restoration.
/// </summary>
public sealed class TuiSelectorEngine
{
    public const int WideBreakpointWidth = 90;
    public const int WideMinHeight = 10;
    public const int MediumMinHeight = 16;

    private readonly ITerminalBackend _terminal;
    private readonly IReadOnlyList<TuiCandidate> _allCandidates;
    private readonly TuiSelectorOptions _options;

    public TuiSelectorEngine(
        ITerminalBackend terminal,
        IReadOnlyList<TuiCandidate> candidates,
        TuiSelectorOptions options)
    {
        _terminal = terminal ?? throw new ArgumentNullException(nameof(terminal));
        _allCandidates = candidates ?? throw new ArgumentNullException(nameof(candidates));
        _options = options ?? throw new ArgumentNullException(nameof(options));
    }

    public static TuiLayoutMode ComputeLayoutMode(int width, int height, bool showPreview)
    {
        if (!showPreview)
        {
            return TuiLayoutMode.Compact;
        }

        if (width >= WideBreakpointWidth && height >= WideMinHeight)
        {
            return TuiLayoutMode.Wide;
        }

        if (height >= MediumMinHeight)
        {
            return TuiLayoutMode.Medium;
        }

        return TuiLayoutMode.Compact;
    }

    public TuiSelectionResult Run()
    {
        if (!_terminal.IsInteractiveSupported)
        {
            throw new InvalidOperationException(_terminal.UnsupportedReason);
        }

        string query = string.Empty;
        bool previewEnabled = _options.ShowPreview;
        bool helpOverlay = false;
        int cursor = -1; // No accidental default selection until user navigates or explicitly picks.
        int scrollOffset = 0;
        int previewScroll = 0;
        var multiSelected = new HashSet<int>();

        IReadOnlyList<TuiCandidate> filtered = _allCandidates;
        IReadOnlyList<TuiAction> actions = _options.Actions;

        _terminal.EnterAlternateScreen();
        try
        {
            while (true)
            {
                int totalRows = filtered.Count + actions.Count;
                if (totalRows == 0)
                {
                    cursor = -1;
                    scrollOffset = 0;
                }
                else if (cursor >= totalRows)
                {
                    cursor = totalRows - 1;
                }

                int width = Math.Max(20, _terminal.WindowWidth);
                int height = Math.Max(6, _terminal.WindowHeight);
                TuiLayoutMode layout = ComputeLayoutMode(width, height, previewEnabled);
                int listHeight = ComputeListHeight(height, layout);

                if (cursor >= 0)
                {
                    if (cursor < scrollOffset)
                    {
                        scrollOffset = cursor;
                    }
                    else if (cursor >= scrollOffset + listHeight)
                    {
                        scrollOffset = cursor - listHeight + 1;
                    }
                }
                else
                {
                    scrollOffset = 0;
                }

                string frame = RenderFrame(
                    width,
                    height,
                    layout,
                    query,
                    filtered,
                    actions,
                    cursor,
                    scrollOffset,
                    previewScroll,
                    multiSelected,
                    helpOverlay,
                    _terminal.NoColor);
                _terminal.WriteFrame(frame);

                TuiKeyEvent key = _terminal.ReadKey();

                if (key.IsCtrlC || key.Key == ConsoleKey.Escape)
                {
                    if (helpOverlay)
                    {
                        helpOverlay = false;
                        continue;
                    }

                    return TuiSelectionResult.Cancelled(query);
                }

                if (key.Key == ConsoleKey.F1)
                {
                    helpOverlay = !helpOverlay;
                    continue;
                }

                if (helpOverlay)
                {
                    // Any other navigation/exit key closes the help overlay cleanly.
                    if (key.Key == ConsoleKey.Enter || key.Key == ConsoleKey.Spacebar)
                    {
                        helpOverlay = false;
                    }

                    continue;
                }

                // Toggle preview pane with Ctrl+P.
                if (key.IsCtrl && key.Key == ConsoleKey.P)
                {
                    previewEnabled = !previewEnabled;
                    previewScroll = 0;
                    continue;
                }

                // Clear filter query with Ctrl+U.
                if (key.IsCtrl && key.Key == ConsoleKey.U)
                {
                    if (query.Length > 0)
                    {
                        query = string.Empty;
                        filtered = TuiFilterEngine.Filter(_allCandidates, query);
                        cursor = filtered.Count > 0 ? 0 : (actions.Count > 0 ? 0 : -1);
                        scrollOffset = 0;
                        previewScroll = 0;
                    }

                    continue;
                }

                // Custom action Ctrl+<Shortcut> hotkeys (never collide with filter typing).
                if (key.IsCtrl && key.Key is >= ConsoleKey.A and <= ConsoleKey.Z)
                {
                    char ctrlLetter = (char)('A' + (key.Key - ConsoleKey.A));
                    TuiAction? matchedAction = actions.FirstOrDefault(a =>
                        a.Shortcut.HasValue && char.ToUpperInvariant(a.Shortcut.Value) == ctrlLetter);
                    if (matchedAction is not null)
                    {
                        return TuiSelectionResult.FromAction(matchedAction, query);
                    }
                }

                // Preview scrolling with Alt+Up / Alt+Down.
                if (key.IsAlt && key.Key == ConsoleKey.UpArrow)
                {
                    previewScroll = Math.Max(0, previewScroll - 1);
                    continue;
                }

                if (key.IsAlt && key.Key == ConsoleKey.DownArrow)
                {
                    previewScroll++;
                    continue;
                }

                switch (key.Key)
                {
                    case ConsoleKey.DownArrow:
                        if (totalRows > 0)
                        {
                            cursor = cursor < 0 ? 0 : Math.Min(totalRows - 1, cursor + 1);
                            previewScroll = 0;
                        }

                        continue;

                    case ConsoleKey.UpArrow:
                        if (totalRows > 0)
                        {
                            cursor = cursor < 0 ? totalRows - 1 : Math.Max(0, cursor - 1);
                            previewScroll = 0;
                        }

                        continue;

                    case ConsoleKey.PageDown:
                        if (totalRows > 0)
                        {
                            cursor = cursor < 0 ? 0 : Math.Min(totalRows - 1, cursor + Math.Max(1, listHeight));
                            previewScroll = 0;
                        }

                        continue;

                    case ConsoleKey.PageUp:
                        if (totalRows > 0)
                        {
                            cursor = cursor < 0 ? 0 : Math.Max(0, cursor - Math.Max(1, listHeight));
                            previewScroll = 0;
                        }

                        continue;

                    case ConsoleKey.Home:
                        if (totalRows > 0)
                        {
                            cursor = 0;
                            previewScroll = 0;
                        }

                        continue;

                    case ConsoleKey.End:
                        if (totalRows > 0)
                        {
                            cursor = totalRows - 1;
                            previewScroll = 0;
                        }

                        continue;

                    case ConsoleKey.Spacebar when _options.MultiSelect && !key.IsCtrl && !key.IsAlt:
                        if (cursor >= 0 && cursor < filtered.Count)
                        {
                            int origIndex = filtered[cursor].OriginalIndex;
                            if (!multiSelected.Add(origIndex))
                            {
                                multiSelected.Remove(origIndex);
                            }

                            continue;
                        }

                        break;

                    case ConsoleKey.Enter:
                        if (cursor < 0)
                        {
                            // Explicit no-default rule: Enter does not pick an unhighlighted item unless multi-selected.
                            if (_options.MultiSelect && multiSelected.Count > 0)
                            {
                                return BuildMultiSelectResult(multiSelected, query);
                            }

                            continue;
                        }

                        if (cursor < filtered.Count)
                        {
                            if (_options.MultiSelect && multiSelected.Count > 0)
                            {
                                return BuildMultiSelectResult(multiSelected, query);
                            }

                            return TuiSelectionResult.FromItems(new[] { filtered[cursor].Item }, query);
                        }

                        int actionIndex = cursor - filtered.Count;
                        if (actionIndex >= 0 && actionIndex < actions.Count)
                        {
                            return TuiSelectionResult.FromAction(actions[actionIndex], query);
                        }

                        continue;

                    case ConsoleKey.Backspace:
                        if (query.Length > 0)
                        {
                            query = RemoveLastGrapheme(query);
                            filtered = TuiFilterEngine.Filter(_allCandidates, query);
                            cursor = filtered.Count > 0 ? 0 : (actions.Count > 0 ? 0 : -1);
                            scrollOffset = 0;
                            previewScroll = 0;
                        }

                        continue;
                }

                // Printable character input appends to live filter query.
                if (!key.IsCtrl && !key.IsAlt && key.KeyChar >= ' ' && !char.IsControl(key.KeyChar))
                {
                    query += key.KeyChar;
                    filtered = TuiFilterEngine.Filter(_allCandidates, query);
                    cursor = filtered.Count > 0 ? 0 : (actions.Count > 0 ? 0 : -1);
                    scrollOffset = 0;
                    previewScroll = 0;
                }
            }
        }
        finally
        {
            _terminal.ExitAlternateScreen();
        }
    }

    private TuiSelectionResult BuildMultiSelectResult(HashSet<int> selectedIndices, string query)
    {
        var items = new List<object>(selectedIndices.Count);
        foreach (TuiCandidate candidate in _allCandidates)
        {
            if (selectedIndices.Contains(candidate.OriginalIndex))
            {
                items.Add(candidate.Item);
            }
        }

        return TuiSelectionResult.FromItems(items, query);
    }

    private static int ComputeListHeight(int height, TuiLayoutMode layout)
    {
        // Header (1) + Filter (1) + Footer (1) = 3 chrome rows.
        int bodyHeight = Math.Max(1, height - 3);
        if (layout == TuiLayoutMode.Medium)
        {
            int previewHeight = Math.Max(4, bodyHeight / 3);
            return Math.Max(1, bodyHeight - previewHeight - 1);
        }

        return bodyHeight;
    }

    internal string RenderFrame(
        int width,
        int height,
        TuiLayoutMode layout,
        string query,
        IReadOnlyList<TuiCandidate> filtered,
        IReadOnlyList<TuiAction> actions,
        int cursor,
        int scrollOffset,
        int previewScroll,
        HashSet<int> multiSelected,
        bool helpOverlay,
        bool noColor)
    {
        var sb = new StringBuilder(width * height + 256);
        sb.Append("\x1B[H\x1B[2J");

        string headerStyle = noColor ? "\x1B[1m" : "\x1B[1;36m";
        string highlightStyle = "\x1B[7m"; // Reverse video works cleanly in both color and NO_COLOR terminals.
        string dimStyle = noColor ? string.Empty : "\x1B[2m";
        string reset = "\x1B[0m";

        // Line 1: Title + match counter + layout indicator
        string countBadge = $"[{filtered.Count}/{_allCandidates.Count}] ({layout})";
        string titleLine = $"{TerminalSafety.SanitizeSingleLine(_options.Title)}  {countBadge}";
        sb.Append(headerStyle).Append(TerminalSafety.FitToWidth(titleLine, width)).Append(reset).Append('\n');

        // Line 2: Live filter input
        string filterLine = $"{TerminalSafety.SanitizeSingleLine(_options.Prompt)}{TerminalSafety.SanitizeSingleLine(query)}";
        sb.Append(TerminalSafety.FitToWidth(filterLine, width)).Append('\n');

        int bodyHeight = Math.Max(1, height - 3);

        if (helpOverlay)
        {
            IReadOnlyList<string> helpLines = BuildHelpOverlayLines(filtered, actions, cursor);
            for (int row = 0; row < bodyHeight; row++)
            {
                string line = row < helpLines.Count ? helpLines[row] : string.Empty;
                sb.Append(TerminalSafety.FitToWidth(line, width)).Append('\n');
            }
        }
        else if (layout == TuiLayoutMode.Wide)
        {
            int leftWidth = Math.Max(20, (width * 45) / 100);
            int rightWidth = Math.Max(10, width - leftWidth - 3);
            IReadOnlyList<string> previewLines = BuildPreviewLines(filtered, actions, cursor, previewScroll);

            for (int row = 0; row < bodyHeight; row++)
            {
                int itemRow = scrollOffset + row;
                (string leftText, bool isSelected) = FormatListRow(itemRow, filtered, actions, cursor, multiSelected, leftWidth);
                string rightText = row < previewLines.Count ? previewLines[row] : string.Empty;

                if (isSelected)
                {
                    sb.Append(highlightStyle).Append(leftText).Append(reset);
                }
                else
                {
                    sb.Append(leftText);
                }

                sb.Append(dimStyle).Append(" | ").Append(reset);
                sb.Append(TerminalSafety.FitToWidth(rightText, rightWidth)).Append('\n');
            }
        }
        else if (layout == TuiLayoutMode.Medium)
        {
            int listHeight = ComputeListHeight(height, layout);
            int previewHeight = Math.Max(1, bodyHeight - listHeight - 1);
            IReadOnlyList<string> previewLines = BuildPreviewLines(filtered, actions, cursor, previewScroll);

            for (int row = 0; row < listHeight; row++)
            {
                int itemRow = scrollOffset + row;
                (string rowText, bool isSelected) = FormatListRow(itemRow, filtered, actions, cursor, multiSelected, width);
                if (isSelected)
                {
                    sb.Append(highlightStyle).Append(rowText).Append(reset).Append('\n');
                }
                else
                {
                    sb.Append(rowText).Append('\n');
                }
            }

            sb.Append(dimStyle).Append(new string('-', width)).Append(reset).Append('\n');

            for (int row = 0; row < previewHeight; row++)
            {
                string line = row < previewLines.Count ? previewLines[row] : string.Empty;
                sb.Append(TerminalSafety.FitToWidth(line, width)).Append('\n');
            }
        }
        else
        {
            for (int row = 0; row < bodyHeight; row++)
            {
                int itemRow = scrollOffset + row;
                (string rowText, bool isSelected) = FormatListRow(itemRow, filtered, actions, cursor, multiSelected, width);
                if (isSelected)
                {
                    sb.Append(highlightStyle).Append(rowText).Append(reset).Append('\n');
                }
                else
                {
                    sb.Append(rowText).Append('\n');
                }
            }
        }

        // Footer bar
        string footer = helpOverlay
            ? "Esc/F1: Close details"
            : (_options.MultiSelect
                ? "Up/Down: Move | Space: Mark | Enter: Confirm | Ctrl+P: Preview | F1: Details | Esc: Cancel"
                : "Up/Down: Move | Enter: Select | Ctrl+P: Preview | F1: Details | Esc: Cancel");
        sb.Append(dimStyle).Append(TerminalSafety.FitToWidth(footer, width)).Append(reset);
        return sb.ToString();
    }

    private (string Text, bool IsFocused) FormatListRow(
        int rowIndex,
        IReadOnlyList<TuiCandidate> filtered,
        IReadOnlyList<TuiAction> actions,
        int cursor,
        HashSet<int> multiSelected,
        int width)
    {
        bool isFocused = rowIndex == cursor;
        string pointer = isFocused ? "> " : "  ";

        if (rowIndex < filtered.Count)
        {
            TuiCandidate candidate = filtered[rowIndex];
            string marker = _options.MultiSelect
                ? (multiSelected.Contains(candidate.OriginalIndex) ? "[x] " : "[ ] ")
                : string.Empty;
            return (TerminalSafety.FitToWidth(pointer + marker + candidate.Label, width), isFocused);
        }

        int actionIdx = rowIndex - filtered.Count;
        if (actionIdx >= 0 && actionIdx < actions.Count)
        {
            TuiAction action = actions[actionIdx];
            string shortcutHint = action.Shortcut.HasValue ? $" (Ctrl+{char.ToUpperInvariant(action.Shortcut.Value)})" : string.Empty;
            return (TerminalSafety.FitToWidth($"{pointer}[Action] {action.Label}{shortcutHint}", width), isFocused);
        }

        if (rowIndex == 0 && filtered.Count == 0 && actions.Count == 0)
        {
            return (TerminalSafety.FitToWidth("  (no matching items)", width), false);
        }

        return (new string(' ', width), false);
    }

    private static IReadOnlyList<string> BuildPreviewLines(
        IReadOnlyList<TuiCandidate> filtered,
        IReadOnlyList<TuiAction> actions,
        int cursor,
        int previewScroll)
    {
        if (cursor < 0)
        {
            return new[] { "Preview", string.Empty, "Use Up/Down to highlight an item, or type to filter." };
        }

        if (cursor < filtered.Count)
        {
            TuiCandidate candidate = filtered[cursor];
            var lines = new List<string>(candidate.PreviewLines.Count + 2)
            {
                candidate.Label,
                string.Empty
            };
            if (candidate.PreviewLines.Count == 0)
            {
                lines.Add("(no preview available)");
            }
            else
            {
                int start = Math.Clamp(previewScroll, 0, Math.Max(0, candidate.PreviewLines.Count - 1));
                for (int i = start; i < candidate.PreviewLines.Count; i++)
                {
                    lines.Add(candidate.PreviewLines[i]);
                }
            }

            return lines;
        }

        int actionIdx = cursor - filtered.Count;
        if (actionIdx >= 0 && actionIdx < actions.Count)
        {
            TuiAction action = actions[actionIdx];
            return new[]
            {
                $"Action: {action.Label}",
                string.Empty,
                action.Description ?? $"Invoke custom action '{action.Key}'."
            };
        }

        return Array.Empty<string>();
    }

    private static IReadOnlyList<string> BuildHelpOverlayLines(
        IReadOnlyList<TuiCandidate> filtered,
        IReadOnlyList<TuiAction> actions,
        int cursor)
    {
        var lines = new List<string>
        {
            "Full Details & Keyboard Shortcuts",
            "---------------------------------",
            "Type text          : Live incremental/fuzzy filter",
            "Up / Down          : Move highlight",
            "PageUp / PageDown  : Jump one page",
            "Home / End         : Jump to first / last row",
            "Alt+Up / Alt+Down  : Scroll preview pane",
            "Ctrl+P             : Toggle preview pane",
            "Ctrl+U             : Clear filter query",
            "F1                 : Toggle this details view",
            "Enter              : Confirm highlighted item or action",
            "Esc / Ctrl+C       : Cancel selection",
            string.Empty
        };

        if (cursor >= 0 && cursor < filtered.Count)
        {
            lines.Add($"Highlighted item: {filtered[cursor].Label}");
            lines.AddRange(filtered[cursor].PreviewLines);
        }
        else if (cursor >= filtered.Count && cursor - filtered.Count < actions.Count)
        {
            TuiAction action = actions[cursor - filtered.Count];
            lines.Add($"Highlighted action: {action.Label} ({action.Key})");
            if (!string.IsNullOrEmpty(action.Description))
            {
                lines.Add(action.Description);
            }
        }

        return lines;
    }

    private static string RemoveLastGrapheme(string value)
    {
        var enumerator = System.Globalization.StringInfo.GetTextElementEnumerator(value);
        int lastStart = 0;
        while (enumerator.MoveNext())
        {
            lastStart = enumerator.ElementIndex;
        }

        return value[..lastStart];
    }
}
