using System.Collections;
using System.Management.Automation;

namespace Shmuelie.Tui.Spectre;

internal static class ChartItemExtractor
{
    public static List<SpectreChartItem> Extract(object[] rawItems)
    {
        var result = new List<SpectreChartItem>(rawItems.Length);
        foreach (object raw in rawItems)
        {
            if (raw is PSObject pso && pso.BaseObject is SpectreChartItem direct)
            {
                result.Add(direct);
                continue;
            }

            if (raw is SpectreChartItem directItem)
            {
                result.Add(directItem);
                continue;
            }

            string? label = null;
            double? value = null;
            string? color = null;

            object unwrapped = raw is PSObject p ? p.BaseObject : raw;
            if (unwrapped is IDictionary dict)
            {
                foreach (DictionaryEntry entry in dict)
                {
                    string k = entry.Key?.ToString() ?? string.Empty;
                    if (string.Equals(k, "Label", StringComparison.OrdinalIgnoreCase)) label = entry.Value?.ToString();
                    else if (string.Equals(k, "Value", StringComparison.OrdinalIgnoreCase) && entry.Value is not null) value = Convert.ToDouble(entry.Value);
                    else if (string.Equals(k, "Color", StringComparison.OrdinalIgnoreCase)) color = entry.Value?.ToString();
                }
            }
            else
            {
                PSObject obj = PSObject.AsPSObject(raw);
                label = obj.Properties["Label"]?.Value?.ToString();
                object? valProp = obj.Properties["Value"]?.Value;
                if (valProp is not null) value = Convert.ToDouble(valProp);
                color = obj.Properties["Color"]?.Value?.ToString();
            }

            if (string.IsNullOrEmpty(label) || !value.HasValue)
            {
                throw new ArgumentException("Each chart item must provide 'Label' (string) and 'Value' (numeric) properties or keys.");
            }

            result.Add(new SpectreChartItem(label, value.Value, color));
        }

        return result;
    }
}

[Cmdlet(VerbsCommon.New, "SpectreTable", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreTable.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreTableCommand : PSCmdlet
{
    private readonly List<PSObject> _pipedObjects = new();

    [Parameter(ValueFromPipeline = true)]
    public PSObject? InputObject { get; set; }

    [Parameter]
    public string[]? Column { get; set; }

    [Parameter]
    public object[]? Row { get; set; }

    [Parameter]
    public string? Title { get; set; }

    [Parameter]
    public string? Caption { get; set; }

    [Parameter]
    [ValidateSet("Rounded", "Square", "Heavy", "Double", "Minimal", "Simple", "Ascii", "Markdown", "None")]
    public string Border { get; set; } = "Rounded";

    [Parameter]
    public SwitchParameter Expand { get; set; }

    [Parameter]
    public SwitchParameter HideHeaders { get; set; }

    [Parameter]
    public SwitchParameter ShowRowSeparators { get; set; }

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void ProcessRecord()
    {
        if (InputObject is not null)
        {
            _pipedObjects.Add(InputObject);
        }
    }

    protected override void EndProcessing()
    {
        try
        {
            string[]? columns = Column;
            var rows = new List<object[]>();

            if (_pipedObjects.Count > 0)
            {
                if (columns is null || columns.Length == 0)
                {
                    PSObject first = _pipedObjects[0];
                    if (first.BaseObject is IDictionary firstDict)
                    {
                        columns = firstDict.Keys.Cast<object>().Select(k => k.ToString() ?? string.Empty).ToArray();
                    }
                    else
                    {
                        columns = first.Properties.Select(p => p.Name).ToArray();
                    }
                }

                foreach (PSObject obj in _pipedObjects)
                {
                    var rowCells = new object[columns.Length];
                    if (obj.BaseObject is IDictionary dict)
                    {
                        for (int i = 0; i < columns.Length; i++)
                        {
                            rowCells[i] = dict.Contains(columns[i]) ? dict[columns[i]] ?? string.Empty : string.Empty;
                        }
                    }
                    else
                    {
                        for (int i = 0; i < columns.Length; i++)
                        {
                            rowCells[i] = obj.Properties[columns[i]]?.Value ?? string.Empty;
                        }
                    }

                    rows.Add(rowCells);
                }
            }

            if (Row is not null)
            {
                foreach (object r in Row)
                {
                    object unwrapped = r is PSObject p ? p.BaseObject : r;
                    if (unwrapped is IEnumerable seq && unwrapped is not string)
                    {
                        rows.Add(seq.Cast<object>().ToArray());
                    }
                    else
                    {
                        rows.Add([unwrapped]);
                    }
                }
            }

            SpectreRenderable table = SpectreModuleInitializer.EnsureEngine().CreateTable(
                columns,
                rows,
                Title,
                Caption,
                Border,
                Expand.IsPresent,
                HideHeaders.IsPresent,
                ShowRowSeparators.IsPresent,
                AllowMarkup.IsPresent);
            WriteObject(table);
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewTableFailed", ErrorCategory.InvalidArgument, null));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectrePanel", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectrePanel.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectrePanelCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [ValidateNotNull]
    public object Content { get; set; } = null!;

    [Parameter]
    public string? Header { get; set; }

    [Parameter]
    [ValidateSet("Left", "Center", "Right")]
    public string HeaderAlignment { get; set; } = "Left";

    [Parameter]
    [ValidateSet("Rounded", "Square", "Heavy", "Double", "Ascii", "None")]
    public string Border { get; set; } = "Rounded";

    [Parameter]
    public string? BorderColor { get; set; }

    [Parameter]
    public int[]? Padding { get; set; }

    [Parameter]
    public SwitchParameter Expand { get; set; }

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void ProcessRecord()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreatePanel(
                Content, Header, HeaderAlignment, Border, BorderColor, Padding, Expand.IsPresent, AllowMarkup.IsPresent));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewPanelFailed", ErrorCategory.InvalidArgument, Content));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreRule", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreRule.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreRuleCommand : PSCmdlet
{
    [Parameter(Position = 0)]
    public string? Title { get; set; }

    [Parameter]
    [ValidateSet("Left", "Center", "Right")]
    public string Alignment { get; set; } = "Center";

    [Parameter]
    public string? Style { get; set; }

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void EndProcessing()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateRule(Title, Alignment, Style, AllowMarkup.IsPresent));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewRuleFailed", ErrorCategory.InvalidArgument, Title));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreTree", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreTree.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreTreeCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNull]
    public object Label { get; set; } = null!;

    [Parameter(Position = 1)]
    public object[]? Nodes { get; set; }

    [Parameter]
    [ValidateSet("Ascii", "Line", "DoubleLine", "BoldLine")]
    public string Guide { get; set; } = "Line";

    [Parameter]
    public string? Style { get; set; }

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void EndProcessing()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateTree(Label, Nodes, Guide, Style, AllowMarkup.IsPresent));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewTreeFailed", ErrorCategory.InvalidArgument, Label));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreBarChart", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreBarChart.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreBarChartCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNullOrEmpty]
    public object[] Items { get; set; } = Array.Empty<object>();

    [Parameter]
    public string? Label { get; set; }

    [Parameter]
    [ValidateRange(1, 1000)]
    public int? Width { get; set; }

    [Parameter]
    public SwitchParameter CenterLabel { get; set; }

    [Parameter]
    public SwitchParameter HideValues { get; set; }

    protected override void EndProcessing()
    {
        try
        {
            List<SpectreChartItem> items = ChartItemExtractor.Extract(Items);
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateBarChart(
                items, Label, Width, CenterLabel.IsPresent, showValues: !HideValues.IsPresent));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewBarChartFailed", ErrorCategory.InvalidArgument, Items));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreBreakdownChart", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreBreakdownChart.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreBreakdownChartCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNullOrEmpty]
    public object[] Items { get; set; } = Array.Empty<object>();

    [Parameter]
    [ValidateRange(1, 1000)]
    public int? Width { get; set; }

    [Parameter]
    public SwitchParameter FullSize { get; set; }

    [Parameter]
    public SwitchParameter ShowPercentage { get; set; }

    [Parameter]
    public SwitchParameter Compact { get; set; }

    protected override void EndProcessing()
    {
        try
        {
            List<SpectreChartItem> items = ChartItemExtractor.Extract(Items);
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateBreakdownChart(
                items, Width, FullSize.IsPresent, ShowPercentage.IsPresent, Compact.IsPresent));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewBreakdownChartFailed", ErrorCategory.InvalidArgument, Items));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreGrid", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreGrid.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreGridCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateRange(1, 128)]
    public int Columns { get; set; }

    [Parameter(Position = 1)]
    public object[]? Rows { get; set; }

    [Parameter]
    public SwitchParameter Expand { get; set; }

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void EndProcessing()
    {
        try
        {
            var rowList = new List<object[]>();
            if (Rows is not null)
            {
                foreach (object r in Rows)
                {
                    object unwrapped = r is PSObject p ? p.BaseObject : r;
                    if (unwrapped is IEnumerable seq && unwrapped is not string)
                    {
                        rowList.Add(seq.Cast<object>().ToArray());
                    }
                    else
                    {
                        rowList.Add([unwrapped]);
                    }
                }
            }

            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateGrid(Columns, rowList, Expand.IsPresent, AllowMarkup.IsPresent));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewGridFailed", ErrorCategory.InvalidArgument, Rows));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreColumns", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreColumns.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreColumnsCommand : PSCmdlet
{
    private readonly List<object> _items = new();

    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [ValidateNotNull]
    public object[] Items { get; set; } = Array.Empty<object>();

    [Parameter]
    public SwitchParameter Expand { get; set; }

    [Parameter]
    public int[]? Padding { get; set; }

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void ProcessRecord()
    {
        _items.AddRange(Items);
    }

    protected override void EndProcessing()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateColumns(_items, Expand.IsPresent, Padding, AllowMarkup.IsPresent));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewColumnsFailed", ErrorCategory.InvalidArgument, null));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreRows", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreRows.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreRowsCommand : PSCmdlet
{
    private readonly List<object> _items = new();

    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [ValidateNotNull]
    public object[] Items { get; set; } = Array.Empty<object>();

    [Parameter]
    public SwitchParameter Expand { get; set; }

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void ProcessRecord()
    {
        _items.AddRange(Items);
    }

    protected override void EndProcessing()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateRows(_items, Expand.IsPresent, AllowMarkup.IsPresent));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewRowsFailed", ErrorCategory.InvalidArgument, null));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreFigletText", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreFigletText.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreFigletTextCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNullOrEmpty]
    public string Text { get; set; } = string.Empty;

    [Parameter]
    public string? Color { get; set; }

    [Parameter]
    [ValidateSet("Left", "Center", "Right")]
    public string Alignment { get; set; } = "Left";

    protected override void EndProcessing()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateFigletText(Text, Color, Alignment));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewFigletTextFailed", ErrorCategory.InvalidArgument, Text));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreCalendar", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreCalendar.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreCalendarCommand : PSCmdlet
{
    [Parameter(Position = 0)]
    [ValidateRange(1, 9999)]
    public int Year { get; set; } = DateTime.Today.Year;

    [Parameter(Position = 1)]
    [ValidateRange(1, 12)]
    public int Month { get; set; } = DateTime.Today.Month;

    [Parameter]
    public DateTime[]? HighlightDate { get; set; }

    [Parameter]
    public string? HighlightStyle { get; set; }

    [Parameter]
    public string? HeaderStyle { get; set; }

    [Parameter]
    public string? Culture { get; set; }

    protected override void EndProcessing()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateCalendar(
                Year, Month, HighlightDate, HighlightStyle, HeaderStyle, Culture));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewCalendarFailed", ErrorCategory.InvalidArgument, null));
        }
    }
}

[Cmdlet(VerbsCommon.New, "SpectreTextPath", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/New-SpectreTextPath.html")]
[OutputType(typeof(SpectreRenderable))]
public sealed class NewSpectreTextPathCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [ValidateNotNullOrEmpty]
    public string Path { get; set; } = string.Empty;

    [Parameter]
    public string? RootColor { get; set; }

    [Parameter]
    public string? SeparatorColor { get; set; }

    [Parameter]
    public string? StemColor { get; set; }

    [Parameter]
    public string? LeafColor { get; set; }

    [Parameter]
    [ValidateSet("Left", "Center", "Right")]
    public string Alignment { get; set; } = "Left";

    protected override void ProcessRecord()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().CreateTextPath(
                Path, RootColor, SeparatorColor, StemColor, LeafColor, Alignment));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreNewTextPathFailed", ErrorCategory.InvalidArgument, Path));
        }
    }
}
