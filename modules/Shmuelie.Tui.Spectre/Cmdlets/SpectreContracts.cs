using System.Collections;

namespace Shmuelie.Tui.Spectre;

/// <summary>
/// Wraps a composable Spectre.Console <c>IRenderable</c> instance across the
/// isolated module <see cref="System.Runtime.Loader.AssemblyLoadContext"/>
/// boundary without leaking <c>Spectre.Console</c> types into the default ALC.
/// </summary>
public sealed class SpectreRenderable
{
    public SpectreRenderable(string kind, object inner)
    {
        Kind = kind ?? throw new ArgumentNullException(nameof(kind));
        Inner = inner ?? throw new ArgumentNullException(nameof(inner));
    }

    /// <summary>Logical widget kind (for example, Table, Panel, Tree, Rule).</summary>
    public string Kind { get; }

    /// <summary>Underlying isolated Spectre.Console renderable object.</summary>
    public object Inner { get; }

    public override string ToString() => $"SpectreRenderable({Kind})";
}

/// <summary>
/// Describes the detected capabilities of the active Spectre terminal console.
/// </summary>
public sealed class SpectreCapabilitiesInfo
{
    public SpectreCapabilitiesInfo(
        bool ansi,
        bool links,
        bool interactive,
        bool unicode,
        string colorSystem,
        int width,
        int height,
        bool noColor,
        string encoding)
    {
        Ansi = ansi;
        Links = links;
        Interactive = interactive;
        Unicode = unicode;
        ColorSystem = colorSystem;
        Width = width;
        Height = height;
        NoColor = noColor;
        Encoding = encoding;
    }

    public bool Ansi { get; }
    public bool Links { get; }
    public bool Interactive { get; }
    public bool Unicode { get; }
    public string ColorSystem { get; }
    public int Width { get; }
    public int Height { get; }
    public bool NoColor { get; }
    public string Encoding { get; }
}

/// <summary>
/// Context passed to <c>Invoke-SpectreStatus -ScriptBlock</c>.
/// </summary>
public sealed class SpectreStatusContext
{
    private readonly Action<string> _setStatus;
    private readonly Action<string> _setSpinner;
    private readonly Action<string?> _setSpinnerStyle;

    public SpectreStatusContext(
        Action<string> setStatus,
        Action<string> setSpinner,
        Action<string?> setSpinnerStyle,
        CancellationToken cancellationToken)
    {
        _setStatus = setStatus;
        _setSpinner = setSpinner;
        _setSpinnerStyle = setSpinnerStyle;
        CancellationToken = cancellationToken;
    }

    public CancellationToken CancellationToken { get; }

    public void SetStatus(string status) => _setStatus(status);
    public void SetSpinner(string spinnerName) => _setSpinner(spinnerName);
    public void SetSpinnerStyle(string? style) => _setSpinnerStyle(style);
}

/// <summary>
/// Represents a single progress task inside <c>Invoke-SpectreProgress</c>.
/// </summary>
public sealed class SpectreProgressTask
{
    private readonly Func<string> _getDescription;
    private readonly Action<string> _setDescription;
    private readonly Func<double> _getValue;
    private readonly Action<double> _setValue;
    private readonly Func<double> _getMaxValue;
    private readonly Action<double> _setMaxValue;
    private readonly Func<bool> _getIndeterminate;
    private readonly Action<bool> _setIndeterminate;
    private readonly Action<double> _increment;
    private readonly Action _start;
    private readonly Action _stop;
    private readonly Func<bool> _isFinished;

    public SpectreProgressTask(
        Func<string> getDescription,
        Action<string> setDescription,
        Func<double> getValue,
        Action<double> setValue,
        Func<double> getMaxValue,
        Action<double> setMaxValue,
        Func<bool> getIndeterminate,
        Action<bool> setIndeterminate,
        Action<double> increment,
        Action start,
        Action stop,
        Func<bool> isFinished)
    {
        _getDescription = getDescription;
        _setDescription = setDescription;
        _getValue = getValue;
        _setValue = setValue;
        _getMaxValue = getMaxValue;
        _setMaxValue = setMaxValue;
        _getIndeterminate = getIndeterminate;
        _setIndeterminate = setIndeterminate;
        _increment = increment;
        _start = start;
        _stop = stop;
        _isFinished = isFinished;
    }

    public string Description { get => _getDescription(); set => _setDescription(value); }
    public double Value { get => _getValue(); set => _setValue(value); }
    public double MaxValue { get => _getMaxValue(); set => _setMaxValue(value); }
    public bool IsIndeterminate { get => _getIndeterminate(); set => _setIndeterminate(value); }
    public bool IsFinished => _isFinished();

    public void Increment(double value) => _increment(value);
    public void StartTask() => _start();
    public void StopTask() => _stop();
}

/// <summary>
/// Context passed to <c>Invoke-SpectreProgress -ScriptBlock</c>.
/// </summary>
public sealed class SpectreProgressContext
{
    private readonly Func<string, double, bool, SpectreProgressTask> _addTask;
    private readonly Action _refresh;

    public SpectreProgressContext(
        Func<string, double, bool, SpectreProgressTask> addTask,
        Action refresh,
        CancellationToken cancellationToken)
    {
        _addTask = addTask;
        _refresh = refresh;
        CancellationToken = cancellationToken;
    }

    public CancellationToken CancellationToken { get; }

    public SpectreProgressTask AddTask(string description, double maxValue = 100.0, bool autoStart = true)
        => _addTask(description, maxValue, autoStart);

    public void Refresh() => _refresh();
}

/// <summary>
/// Context passed to <c>Invoke-SpectreLive -ScriptBlock</c>.
/// </summary>
public sealed class SpectreLiveContext
{
    private readonly Action<object, bool> _updateTarget;
    private readonly Action _refresh;

    public SpectreLiveContext(
        Action<object, bool> updateTarget,
        Action refresh,
        CancellationToken cancellationToken)
    {
        _updateTarget = updateTarget;
        _refresh = refresh;
        CancellationToken = cancellationToken;
    }

    public CancellationToken CancellationToken { get; }

    public void UpdateTarget(object target, bool allowMarkup = false) => _updateTarget(target, allowMarkup);
    public void Refresh() => _refresh();
}

/// <summary>
/// Chart data point passed to <c>New-SpectreBarChart</c> and <c>New-SpectreBreakdownChart</c>.
/// </summary>
public sealed record SpectreChartItem(string Label, double Value, string? Color);

/// <summary>
/// Internal engine contract implemented in <c>Shmuelie.Tui.Spectre.Engine</c>
/// inside the isolated module <see cref="System.Runtime.Loader.AssemblyLoadContext"/>.
/// </summary>
public interface ISpectreEngine
{
    string EscapeMarkup(string text, bool stripAnsi);
    SpectreCapabilitiesInfo GetCapabilities();
    void WriteMarkup(string text, string? style, bool escape, bool noNewline);
    void WriteHost(object? item, bool allowMarkup);
    void WriteException(Exception exception, string format);

    SpectreRenderable CreateTable(
        string[]? columns,
        IReadOnlyList<object[]> rows,
        string? title,
        string? caption,
        string border,
        bool expand,
        bool hideHeaders,
        bool showRowSeparators,
        bool allowMarkup);

    SpectreRenderable CreatePanel(
        object content,
        string? header,
        string headerAlignment,
        string border,
        string? borderColor,
        int[]? padding,
        bool expand,
        bool allowMarkup);

    SpectreRenderable CreateRule(string? title, string alignment, string? style, bool allowMarkup);
    SpectreRenderable CreateTree(object label, IReadOnlyList<object>? nodes, string guide, string? style, bool allowMarkup);
    SpectreRenderable CreateBarChart(IReadOnlyList<SpectreChartItem> items, string? label, int? width, bool centerLabel, bool showValues);
    SpectreRenderable CreateBreakdownChart(IReadOnlyList<SpectreChartItem> items, int? width, bool fullSize, bool showPercentage, bool compact);
    SpectreRenderable CreateGrid(int columnCount, IReadOnlyList<object[]> rows, bool expand, bool allowMarkup);
    SpectreRenderable CreateColumns(IReadOnlyList<object> items, bool expand, int[]? padding, bool allowMarkup);
    SpectreRenderable CreateRows(IReadOnlyList<object> items, bool expand, bool allowMarkup);
    SpectreRenderable CreateFigletText(string text, string? color, string alignment);
    SpectreRenderable CreateCalendar(int year, int month, DateTime[]? highlightDates, string? highlightStyle, string? headerStyle, string? culture);
    SpectreRenderable CreateTextPath(string path, string? rootColor, string? separatorColor, string? stemColor, string? leafColor, string alignment);

    void RunStatus(string status, string spinner, string? spinnerStyle, bool autoRefresh, CancellationToken cancellationToken, Action<SpectreStatusContext> body);
    void RunProgress(bool autoClear, bool hideCompleted, string[]? columns, CancellationToken cancellationToken, Action<SpectreProgressContext> body);
    void RunLive(object? initialTarget, bool autoClear, string overflow, bool allowMarkup, CancellationToken cancellationToken, Action<SpectreLiveContext> body);

    string ReadText(string prompt, string? defaultValue, bool secret, char? mask, bool allowEmpty, string[]? choices, Func<string, bool>? validator, string validationErrorMessage);
    bool ReadConfirm(string prompt, bool defaultValue);
    T ReadSelection<T>(string title, IReadOnlyList<T> choices, Func<T, string> converter, int pageSize, bool enableSearch, string? searchPlaceholder, string? moreChoicesText, bool wrapAround) where T : notnull;
    IReadOnlyList<T> ReadMultiSelection<T>(string title, IReadOnlyList<T> choices, Func<T, string> converter, int pageSize, bool required, string? instructionsText, string? moreChoicesText, bool wrapAround) where T : notnull;

    /// <summary>
    /// Overrides the active <c>IAnsiConsole</c> (for deterministic testing with
    /// <c>Spectre.Console.Testing.TestConsole</c>). Pass <c>null</c> to restore
    /// the live terminal console.
    /// </summary>
    void SetConsoleOverride(object? console);
}
