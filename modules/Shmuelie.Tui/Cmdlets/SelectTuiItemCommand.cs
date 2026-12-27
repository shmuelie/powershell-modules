using System.Collections;
using System.Management.Automation;

namespace Shmuelie.Tui;

/// <summary>
/// Interactive filterable VT/ANSI list selector with responsive preview pane,
/// custom actions, Unicode/terminal sanitization, and always-typed selection results.
/// </summary>
[Cmdlet(VerbsCommon.Select, "TuiItem", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui/Select-TuiItem.html")]
[OutputType(typeof(TuiSelectionResult))]
public sealed class SelectTuiItemCommand : PSCmdlet
{
    /// <summary>
    /// Test seam allowing deterministic no-TTY testing of rendering, input,
    /// resize, NO_COLOR, and fail-closed host behavior.
    /// </summary>
    internal static Func<ITerminalBackend>? TerminalBackendFactory;

    private readonly List<object> _collected = new();

    /// <summary>
    /// Candidate items to select from (pipeline or parameter). Exact original
    /// objects are preserved in the returned <see cref="TuiSelectionResult"/>.
    /// </summary>
    [Parameter(Position = 0, ValueFromPipeline = true)]
    public object[]? InputObject { get; set; }

    /// <summary>
    /// Property name used to project each candidate's display label.
    /// </summary>
    [Parameter]
    [ValidateNotNullOrEmpty]
    public string? LabelProperty { get; set; }

    /// <summary>
    /// Scriptblock used to project each candidate's display label (receives item as <c>$args[0]</c>).
    /// </summary>
    [Parameter]
    public ScriptBlock? LabelScript { get; set; }

    /// <summary>
    /// Property name used to project each candidate's preview pane text.
    /// </summary>
    [Parameter]
    [ValidateNotNullOrEmpty]
    public string? PreviewProperty { get; set; }

    /// <summary>
    /// Scriptblock used to project each candidate's preview pane text (receives item as <c>$args[0]</c>).
    /// </summary>
    [Parameter]
    public ScriptBlock? PreviewScript { get; set; }

    /// <summary>
    /// Property name(s) searched during live filtering in addition to the display label.
    /// </summary>
    [Parameter]
    public string[]? SearchProperty { get; set; }

    /// <summary>
    /// Scriptblock used to project additional searchable text for each candidate.
    /// </summary>
    [Parameter]
    public ScriptBlock? SearchScript { get; set; }

    /// <summary>
    /// Property name used to disambiguate duplicate display labels across the candidate set.
    /// </summary>
    [Parameter]
    [ValidateNotNullOrEmpty]
    public string? DisambiguateProperty { get; set; }

    /// <summary>
    /// Caller-defined custom actions (<see cref="TuiAction"/> objects or hashtables with
    /// <c>Key</c>, <c>Label</c>, optional <c>Description</c>, and optional <c>Shortcut</c>).
    /// </summary>
    [Parameter]
    public object[]? Action { get; set; }

    /// <summary>
    /// Header title rendered at the top of the selector.
    /// </summary>
    [Parameter]
    [ValidateNotNullOrEmpty]
    public string Title { get; set; } = "Select an item";

    /// <summary>
    /// Prompt prefix rendered before the live filter input.
    /// </summary>
    [Parameter]
    [ValidateNotNull]
    public string Prompt { get; set; } = "Filter: ";

    /// <summary>
    /// Enables multi-select toggling with Space and returns all marked items on Enter.
    /// </summary>
    [Parameter]
    public SwitchParameter MultiSelect { get; set; }

    /// <summary>
    /// Starts with the preview pane hidden (can still be toggled with Ctrl+P or F1).
    /// </summary>
    [Parameter]
    public SwitchParameter NoPreview { get; set; }

    /// <inheritdoc/>
    protected override void ProcessRecord()
    {
        if (InputObject is null)
        {
            return;
        }

        foreach (object? item in InputObject)
        {
            if (item is not null)
            {
                _collected.Add(item);
            }
        }
    }

    /// <inheritdoc/>
    protected override void EndProcessing()
    {
        IReadOnlyList<TuiAction> parsedActions = ParseActions(Action);
        IReadOnlyList<TuiCandidate> candidates = BuildCandidates(_collected);

        ITerminalBackend backend = TerminalBackendFactory is not null
            ? TerminalBackendFactory()
            : new ConsoleTerminalBackend();

        if (!backend.IsInteractiveSupported)
        {
            ThrowTerminatingError(new ErrorRecord(
                new InvalidOperationException(backend.UnsupportedReason),
                "TuiNonInteractiveHost",
                ErrorCategory.InvalidOperation,
                targetObject: null));
        }

        var options = new TuiSelectorOptions
        {
            Title = Title,
            Prompt = Prompt,
            MultiSelect = MultiSelect.IsPresent,
            ShowPreview = !NoPreview.IsPresent,
            Actions = parsedActions
        };

        var engine = new TuiSelectorEngine(backend, candidates, options);
        TuiSelectionResult result = engine.Run();
        WriteObject(result);
    }

    private IReadOnlyList<TuiCandidate> BuildCandidates(IReadOnlyList<object> items)
    {
        var rawLabels = new string[items.Count];
        var labelCounts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);

        for (int i = 0; i < items.Count; i++)
        {
            string label = TerminalSafety.SanitizeSingleLine(ProjectLabel(items[i]));
            rawLabels[i] = label;
            labelCounts.TryGetValue(label, out int count);
            labelCounts[label] = count + 1;
        }

        var result = new List<TuiCandidate>(items.Count);
        for (int i = 0; i < items.Count; i++)
        {
            object item = items[i];
            string label = rawLabels[i];
            if (!string.IsNullOrEmpty(DisambiguateProperty) && labelCounts[label] > 1)
            {
                string extra = TerminalSafety.SanitizeSingleLine(ReadPropertyAsString(item, DisambiguateProperty));
                if (!string.IsNullOrEmpty(extra))
                {
                    label = $"{label} ({extra})";
                }
            }

            string search = ProjectSearch(item, label);
            string preview = ProjectPreview(item);
            result.Add(new TuiCandidate(i, item, label, search, preview));
        }

        return result;
    }

    private string ProjectLabel(object item)
    {
        if (LabelScript is not null)
        {
            return InvokeProjectionScript(LabelScript, item);
        }

        if (!string.IsNullOrEmpty(LabelProperty))
        {
            return ReadPropertyAsString(item, LabelProperty);
        }

        return item.ToString() ?? string.Empty;
    }

    private string ProjectPreview(object item)
    {
        if (PreviewScript is not null)
        {
            return InvokeProjectionScript(PreviewScript, item);
        }

        if (!string.IsNullOrEmpty(PreviewProperty))
        {
            return ReadPropertyAsString(item, PreviewProperty);
        }

        // Default preview: enumerate public PSObject properties for rich inspection.
        PSObject psObj = PSObject.AsPSObject(item);
        if (psObj.BaseObject is string s)
        {
            return s;
        }

        var lines = new List<string>();
        foreach (PSPropertyInfo prop in psObj.Properties)
        {
            if (prop.MemberType is not (PSMemberTypes.Property or PSMemberTypes.NoteProperty))
            {
                continue;
            }

            object? val;
            try { val = prop.Value; }
            catch { continue; }
            if (val is null)
            {
                continue;
            }

            lines.Add($"{prop.Name}: {val}");
        }

        return lines.Count > 0 ? string.Join('\n', lines) : (item.ToString() ?? string.Empty);
    }

    private string ProjectSearch(object item, string label)
    {
        var parts = new List<string> { label };
        if (SearchScript is not null)
        {
            string extra = InvokeProjectionScript(SearchScript, item);
            if (!string.IsNullOrEmpty(extra))
            {
                parts.Add(extra);
            }
        }

        if (SearchProperty is not null)
        {
            foreach (string propName in SearchProperty)
            {
                if (string.IsNullOrWhiteSpace(propName))
                {
                    continue;
                }

                string val = ReadPropertyAsString(item, propName);
                if (!string.IsNullOrEmpty(val))
                {
                    parts.Add(val);
                }
            }
        }

        return string.Join(' ', parts);
    }

    private static string InvokeProjectionScript(ScriptBlock script, object item)
    {
        object? output = script.InvokeReturnAsIs(item);
        return output?.ToString() ?? string.Empty;
    }

    private static string ReadPropertyAsString(object item, string propertyName)
    {
        PSObject psObj = PSObject.AsPSObject(item);
        PSPropertyInfo? prop = psObj.Properties[propertyName];
        if (prop is null)
        {
            return string.Empty;
        }

        try
        {
            return prop.Value?.ToString() ?? string.Empty;
        }
        catch
        {
            return string.Empty;
        }
    }

    private static IReadOnlyList<TuiAction> ParseActions(object[]? rawActions)
    {
        if (rawActions is null || rawActions.Length == 0)
        {
            return Array.Empty<TuiAction>();
        }

        var result = new List<TuiAction>(rawActions.Length);
        var seenKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (object? entry in rawActions)
        {
            if (entry is null)
            {
                continue;
            }

            object unwrapped = entry is PSObject pso ? pso.BaseObject : entry;
            TuiAction action;
            if (unwrapped is TuiAction existing)
            {
                action = existing;
            }
            else if (unwrapped is IDictionary dict)
            {
                string key = GetDictionaryString(dict, "Key") ?? string.Empty;
                string label = GetDictionaryString(dict, "Label") ?? key;
                string? desc = GetDictionaryString(dict, "Description");
                string? shortcutStr = GetDictionaryString(dict, "Shortcut");
                char? shortcut = !string.IsNullOrEmpty(shortcutStr) ? shortcutStr[0] : null;
                action = new TuiAction(key, label, desc, shortcut);
            }
            else
            {
                throw new ArgumentException(
                    $"Action entry of type '{unwrapped.GetType().FullName}' must be a Shmuelie.Tui.TuiAction or hashtable with a Key.",
                    nameof(Action));
            }

            if (!seenKeys.Add(action.Key))
            {
                throw new ArgumentException($"Duplicate custom action key '{action.Key}'.", nameof(Action));
            }

            result.Add(action);
        }

        return result;
    }

    private static string? GetDictionaryString(IDictionary dict, string key)
    {
        foreach (DictionaryEntry entry in dict)
        {
            if (entry.Key is string k && string.Equals(k, key, StringComparison.OrdinalIgnoreCase))
            {
                return entry.Value?.ToString();
            }
        }

        return null;
    }
}
