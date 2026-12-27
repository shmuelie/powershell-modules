namespace Shmuelie.Tui;

/// <summary>
/// Kind of outcome returned by <c>Select-TuiItem</c>.
/// </summary>
public enum TuiSelectionKind
{
    /// <summary>One or more candidate items were selected.</summary>
    Item,
    /// <summary>A caller-defined custom action was selected.</summary>
    Action,
    /// <summary>Selection was explicitly canceled (Esc or Ctrl+C).</summary>
    Cancelled
}

/// <summary>
/// Responsive preview layout mode derived from terminal dimensions.
/// </summary>
public enum TuiLayoutMode
{
    /// <summary>Side-by-side list and preview pane (wide terminals).</summary>
    Wide,
    /// <summary>Stacked list above preview pane (medium terminals).</summary>
    Medium,
    /// <summary>List only; preview pane hidden (compact terminals or user-toggled).</summary>
    Compact
}

/// <summary>
/// Caller-defined custom non-item action displayed in the selector.
/// </summary>
public sealed class TuiAction
{
    public TuiAction(string key, string label, string? description = null, char? shortcut = null)
    {
        if (string.IsNullOrWhiteSpace(key))
        {
            throw new ArgumentException("Action key must not be empty.", nameof(key));
        }

        Key = TerminalSafety.SanitizeSingleLine(key).Trim();
        Label = string.IsNullOrWhiteSpace(label) ? Key : TerminalSafety.SanitizeSingleLine(label).Trim();
        Description = description is null ? null : TerminalSafety.SanitizeSingleLine(description).Trim();
        Shortcut = shortcut;
    }

    public string Key { get; }
    public string Label { get; }
    public string? Description { get; }
    public char? Shortcut { get; }
}

/// <summary>
/// One candidate row preserving its exact original object identity.
/// </summary>
public sealed class TuiCandidate
{
    public TuiCandidate(int originalIndex, object item, string label, string searchText, string previewText)
    {
        OriginalIndex = originalIndex;
        Item = item;
        Label = TerminalSafety.SanitizeSingleLine(label);
        SearchText = TerminalSafety.SanitizeSingleLine(searchText);
        PreviewLines = TerminalSafety.SanitizeLines(previewText);
    }

    public int OriginalIndex { get; }
    public object Item { get; }
    public string Label { get; }
    public string SearchText { get; }
    public IReadOnlyList<string> PreviewLines { get; }
}

/// <summary>
/// Always-typed result returned by <c>Select-TuiItem</c>.
/// </summary>
public sealed class TuiSelectionResult
{
    public TuiSelectionResult(
        TuiSelectionKind kind,
        IReadOnlyList<object> selectedItems,
        string? actionKey,
        string? actionLabel,
        string query)
    {
        Kind = kind;
        SelectedItems = selectedItems;
        SelectedItem = selectedItems.Count > 0 ? selectedItems[0] : null;
        ActionKey = actionKey;
        ActionLabel = actionLabel;
        Query = query;
    }

    public TuiSelectionKind Kind { get; }
    public object? SelectedItem { get; }
    public IReadOnlyList<object> SelectedItems { get; }
    public string? ActionKey { get; }
    public string? ActionLabel { get; }
    public string Query { get; }

    public static TuiSelectionResult FromItems(IReadOnlyList<object> items, string query) =>
        new(TuiSelectionKind.Item, items, null, null, query);

    public static TuiSelectionResult FromAction(TuiAction action, string query) =>
        new(TuiSelectionKind.Action, Array.Empty<object>(), action.Key, action.Label, query);

    public static TuiSelectionResult Cancelled(string query) =>
        new(TuiSelectionKind.Cancelled, Array.Empty<object>(), null, null, query);
}

/// <summary>
/// Configuration passed to <see cref="TuiSelectorEngine"/>.
/// </summary>
public sealed class TuiSelectorOptions
{
    public string Title { get; init; } = "Select an item";
    public string Prompt { get; init; } = "Filter: ";
    public bool MultiSelect { get; init; }
    public bool ShowPreview { get; init; } = true;
    public IReadOnlyList<TuiAction> Actions { get; init; } = Array.Empty<TuiAction>();
}
