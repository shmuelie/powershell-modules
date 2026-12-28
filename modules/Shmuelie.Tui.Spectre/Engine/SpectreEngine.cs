using System.Collections;
using System.Globalization;
using System.Management.Automation;
using System.Text.RegularExpressions;
using Spectre.Console;
using Spectre.Console.Rendering;

namespace Shmuelie.Tui.Spectre.Engine;

/// <summary>
/// Isolated <see cref="ISpectreEngine"/> implementation backed by
/// <c>Spectre.Console</c> inside <c>Shmuelie.Tui.Spectre</c>'s private
/// <see cref="System.Runtime.Loader.AssemblyLoadContext"/>.
/// </summary>
public sealed class SpectreEngine : ISpectreEngine
{
    private static readonly Regex AnsiEscapeRegex = new(
        @"\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);

    private readonly object _consoleLock = new();
    private IAnsiConsole? _consoleOverride;

    public void SetConsoleOverride(object? console)
    {
        lock (_consoleLock)
        {
            if (console is null)
            {
                _consoleOverride = null;
                return;
            }

            if (console is not IAnsiConsole ansiConsole)
            {
                throw new ArgumentException(
                    $"Console override must implement Spectre.Console.IAnsiConsole (received '{console.GetType().FullName}').",
                    nameof(console));
            }

            _consoleOverride = ansiConsole;
        }
    }

    private IAnsiConsole ActiveConsole
    {
        get
        {
            lock (_consoleLock)
            {
                return _consoleOverride ?? AnsiConsole.Console;
            }
        }
    }

    public string EscapeMarkup(string text, bool stripAnsi)
    {
        if (string.IsNullOrEmpty(text))
        {
            return string.Empty;
        }

        string sanitized = stripAnsi ? StripUnsafeControlSequences(text) : text;
        return Markup.Escape(sanitized);
    }

    public SpectreCapabilitiesInfo GetCapabilities()
    {
        IAnsiConsole console = ActiveConsole;
        Capabilities caps = console.Profile.Capabilities;
        bool noColor = !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("NO_COLOR"));
        string colorSystem = noColor ? nameof(ColorSystem.NoColors) : caps.ColorSystem.ToString();

        return new SpectreCapabilitiesInfo(
            ansi: caps.Ansi,
            links: caps.Links,
            interactive: caps.Interactive,
            unicode: caps.Unicode,
            colorSystem: colorSystem,
            width: console.Profile.Width,
            height: console.Profile.Height,
            noColor: noColor,
            encoding: console.Profile.Encoding.WebName);
    }

    public void WriteMarkup(string text, string? style, bool escape, bool noNewline)
    {
        IAnsiConsole console = ActiveConsole;
        string markupText = escape ? EscapeMarkup(text, stripAnsi: true) : text;
        if (!string.IsNullOrWhiteSpace(style))
        {
            Style parsedStyle = Style.Parse(style);
            markupText = $"[{parsedStyle.ToMarkup()}]{markupText}[/]";
        }

        if (noNewline)
        {
            console.Markup(markupText);
        }
        else
        {
            console.MarkupLine(markupText);
        }
    }

    public void WriteHost(object? item, bool allowMarkup)
    {
        if (item is null)
        {
            return;
        }

        IAnsiConsole console = ActiveConsole;
        IRenderable renderable = ToRenderable(item, allowMarkup);
        console.Write(renderable);
    }

    public void WriteException(Exception exception, string format)
    {
        ArgumentNullException.ThrowIfNull(exception);
        ExceptionFormats parsed = ParseExceptionFormat(format);
        ActiveConsole.WriteException(exception, parsed);
    }

    public SpectreRenderable CreateTable(
        string[]? columns,
        IReadOnlyList<object[]> rows,
        string? title,
        string? caption,
        string border,
        bool expand,
        bool hideHeaders,
        bool showRowSeparators,
        bool allowMarkup)
    {
        var table = new Table
        {
            Border = ParseTableBorder(border),
            Expand = expand,
            ShowHeaders = !hideHeaders,
            ShowRowSeparators = showRowSeparators
        };

        if (!string.IsNullOrEmpty(title))
        {
            table.Title = new TableTitle(allowMarkup ? title : EscapeMarkup(title, stripAnsi: true));
        }

        if (!string.IsNullOrEmpty(caption))
        {
            table.Caption = new TableTitle(allowMarkup ? caption : EscapeMarkup(caption, stripAnsi: true));
        }

        if (columns is not null)
        {
            foreach (string col in columns)
            {
                table.AddColumn(new TableColumn(allowMarkup ? col : EscapeMarkup(col, stripAnsi: true)));
            }
        }

        foreach (object[] row in rows)
        {
            IRenderable[] cells = row.Select(cell => ToRenderable(cell, allowMarkup)).ToArray();
            table.AddRow(cells);
        }

        return new SpectreRenderable("Table", table);
    }

    public SpectreRenderable CreatePanel(
        object content,
        string? header,
        string headerAlignment,
        string border,
        string? borderColor,
        int[]? padding,
        bool expand,
        bool allowMarkup)
    {
        var panel = new Panel(ToRenderable(content, allowMarkup))
        {
            Border = ParseBoxBorder(border),
            Expand = expand
        };

        if (!string.IsNullOrEmpty(header))
        {
            panel.Header = new PanelHeader(
                allowMarkup ? header : EscapeMarkup(header, stripAnsi: true),
                ParseJustify(headerAlignment));
        }

        if (!string.IsNullOrWhiteSpace(borderColor))
        {
            panel.BorderStyle = new Style(ParseColor(borderColor));
        }

        if (padding is not null && padding.Length > 0)
        {
            panel.Padding = ParsePadding(padding);
        }

        return new SpectreRenderable("Panel", panel);
    }

    public SpectreRenderable CreateRule(string? title, string alignment, string? style, bool allowMarkup)
    {
        Rule rule = string.IsNullOrEmpty(title)
            ? new Rule()
            : new Rule(allowMarkup ? title : EscapeMarkup(title, stripAnsi: true));
        rule.Justification = ParseJustify(alignment);
        if (!string.IsNullOrWhiteSpace(style))
        {
            rule.Style = Style.Parse(style);
        }

        return new SpectreRenderable("Rule", rule);
    }

    public SpectreRenderable CreateTree(
        object label,
        IReadOnlyList<object>? nodes,
        string guide,
        string? style,
        bool allowMarkup)
    {
        var tree = new Tree(ToRenderable(label, allowMarkup))
        {
            Guide = ParseTreeGuide(guide)
        };

        if (!string.IsNullOrWhiteSpace(style))
        {
            tree.Style = Style.Parse(style);
        }

        if (nodes is not null)
        {
            foreach (object node in nodes)
            {
                AddTreeNode(tree, node, allowMarkup);
            }
        }

        return new SpectreRenderable("Tree", tree);
    }

    public SpectreRenderable CreateBarChart(
        IReadOnlyList<SpectreChartItem> items,
        string? label,
        int? width,
        bool centerLabel,
        bool showValues)
    {
        var chart = new BarChart
        {
            ShowValues = showValues
        };

        if (!string.IsNullOrEmpty(label))
        {
            chart.Label = label;
        }

        if (width.HasValue)
        {
            chart.Width = width.Value;
        }

        if (centerLabel)
        {
            chart.CenterLabel();
        }

        int colorIdx = 0;
        foreach (SpectreChartItem item in items)
        {
            Color color = string.IsNullOrWhiteSpace(item.Color)
                ? DefaultChartPalette[colorIdx++ % DefaultChartPalette.Length]
                : ParseColor(item.Color);
            chart.AddItem(EscapeMarkup(item.Label, stripAnsi: true), item.Value, color);
        }

        return new SpectreRenderable("BarChart", chart);
    }

    public SpectreRenderable CreateBreakdownChart(
        IReadOnlyList<SpectreChartItem> items,
        int? width,
        bool fullSize,
        bool showPercentage,
        bool compact)
    {
        var chart = new BreakdownChart
        {
            Compact = compact
        };

        if (width.HasValue)
        {
            chart.Width = width.Value;
        }

        if (fullSize)
        {
            chart.FullSize();
        }

        if (showPercentage)
        {
            chart.ShowPercentage();
        }

        int colorIdx = 0;
        foreach (SpectreChartItem item in items)
        {
            Color color = string.IsNullOrWhiteSpace(item.Color)
                ? DefaultChartPalette[colorIdx++ % DefaultChartPalette.Length]
                : ParseColor(item.Color);
            chart.AddItem(EscapeMarkup(item.Label, stripAnsi: true), item.Value, color);
        }

        return new SpectreRenderable("BreakdownChart", chart);
    }

    public SpectreRenderable CreateGrid(int columnCount, IReadOnlyList<object[]> rows, bool expand, bool allowMarkup)
    {
        var grid = new Grid
        {
            Expand = expand
        };

        for (int i = 0; i < columnCount; i++)
        {
            grid.AddColumn();
        }

        foreach (object[] row in rows)
        {
            IRenderable[] cells = row.Select(cell => ToRenderable(cell, allowMarkup)).ToArray();
            grid.AddRow(cells);
        }

        return new SpectreRenderable("Grid", grid);
    }

    public SpectreRenderable CreateColumns(IReadOnlyList<object> items, bool expand, int[]? padding, bool allowMarkup)
    {
        var columns = new Columns(items.Select(item => ToRenderable(item, allowMarkup)))
        {
            Expand = expand
        };

        if (padding is not null && padding.Length > 0)
        {
            columns.Padding = ParsePadding(padding);
        }

        return new SpectreRenderable("Columns", columns);
    }

    public SpectreRenderable CreateRows(IReadOnlyList<object> items, bool expand, bool allowMarkup)
    {
        var rows = new Rows(items.Select(item => ToRenderable(item, allowMarkup)))
        {
            Expand = expand
        };

        return new SpectreRenderable("Rows", rows);
    }

    public SpectreRenderable CreateFigletText(string text, string? color, string alignment)
    {
        var figlet = new FigletText(text)
        {
            Justification = ParseJustify(alignment)
        };

        if (!string.IsNullOrWhiteSpace(color))
        {
            figlet.Color = ParseColor(color);
        }

        return new SpectreRenderable("FigletText", figlet);
    }

    public SpectreRenderable CreateCalendar(
        int year,
        int month,
        DateTime[]? highlightDates,
        string? highlightStyle,
        string? headerStyle,
        string? culture)
    {
        var calendar = new global::Spectre.Console.Calendar(year, month);
        if (!string.IsNullOrWhiteSpace(culture))
        {
            calendar.Culture(CultureInfo.GetCultureInfo(culture));
        }

        if (!string.IsNullOrWhiteSpace(headerStyle))
        {
            calendar.HeaderStyle(Style.Parse(headerStyle));
        }

        if (!string.IsNullOrWhiteSpace(highlightStyle))
        {
            calendar.HighlightStyle(Style.Parse(highlightStyle));
        }

        if (highlightDates is not null)
        {
            foreach (DateTime dt in highlightDates)
            {
                calendar.AddCalendarEvent(dt.Year, dt.Month, dt.Day);
            }
        }

        return new SpectreRenderable("Calendar", calendar);
    }

    public SpectreRenderable CreateTextPath(
        string path,
        string? rootColor,
        string? separatorColor,
        string? stemColor,
        string? leafColor,
        string alignment)
    {
        var textPath = new TextPath(path)
        {
            Justification = ParseJustify(alignment)
        };

        if (!string.IsNullOrWhiteSpace(rootColor))
        {
            textPath.RootColor(ParseColor(rootColor));
        }

        if (!string.IsNullOrWhiteSpace(separatorColor))
        {
            textPath.SeparatorColor(ParseColor(separatorColor));
        }

        if (!string.IsNullOrWhiteSpace(stemColor))
        {
            textPath.StemColor(ParseColor(stemColor));
        }

        if (!string.IsNullOrWhiteSpace(leafColor))
        {
            textPath.LeafColor(ParseColor(leafColor));
        }

        return new SpectreRenderable("TextPath", textPath);
    }

    public void RunStatus(
        string status,
        string spinner,
        string? spinnerStyle,
        bool autoRefresh,
        CancellationToken cancellationToken,
        Action<SpectreStatusContext> body)
    {
        IAnsiConsole console = ActiveConsole;
        Status display = console.Status()
            .AutoRefresh(autoRefresh)
            .Spinner(ParseSpinner(spinner));

        if (!string.IsNullOrWhiteSpace(spinnerStyle))
        {
            display.SpinnerStyle(Style.Parse(spinnerStyle));
        }

        try
        {
            display.Start(status, ctx =>
            {
                var wrapper = new SpectreStatusContext(
                    setStatus: text => ctx.Status(text),
                    setSpinner: name => ctx.Spinner(ParseSpinner(name)),
                    setSpinnerStyle: st => ctx.SpinnerStyle(string.IsNullOrWhiteSpace(st) ? Style.Plain : Style.Parse(st)),
                    cancellationToken: cancellationToken);
                body(wrapper);
            });
        }
        finally
        {
            RestoreTerminalState(console);
        }
    }

    public void RunProgress(
        bool autoClear,
        bool hideCompleted,
        string[]? columns,
        CancellationToken cancellationToken,
        Action<SpectreProgressContext> body)
    {
        IAnsiConsole console = ActiveConsole;
        Progress progress = console.Progress()
            .AutoClear(autoClear)
            .HideCompleted(hideCompleted);

        if (columns is not null && columns.Length > 0)
        {
            progress.Columns(columns.Select(ParseProgressColumn).ToArray());
        }

        try
        {
            progress.Start(ctx =>
            {
                var wrapper = new SpectreProgressContext(
                    addTask: (description, maxValue, autoStart) =>
                    {
                        ProgressTask task = ctx.AddTask(description, autoStart, maxValue);
                        return new SpectreProgressTask(
                            getDescription: () => task.Description,
                            setDescription: d => task.Description = d,
                            getValue: () => task.Value,
                            setValue: v => task.Value = v,
                            getMaxValue: () => task.MaxValue,
                            setMaxValue: mv => task.MaxValue = mv,
                            getIndeterminate: () => task.IsIndeterminate,
                            setIndeterminate: ind => task.IsIndeterminate = ind,
                            increment: delta => task.Increment(delta),
                            start: () => task.StartTask(),
                            stop: () => task.StopTask(),
                            isFinished: () => task.IsFinished);
                    },
                    refresh: () => ctx.Refresh(),
                    cancellationToken: cancellationToken);

                body(wrapper);
            });
        }
        finally
        {
            RestoreTerminalState(console);
        }
    }

    public void RunLive(
        object? initialTarget,
        bool autoClear,
        string overflow,
        bool allowMarkup,
        CancellationToken cancellationToken,
        Action<SpectreLiveContext> body)
    {
        IAnsiConsole console = ActiveConsole;
        IRenderable target = initialTarget is null
            ? new Text(string.Empty)
            : ToRenderable(initialTarget, allowMarkup);

        LiveDisplay live = console.Live(target)
            .AutoClear(autoClear)
            .Overflow(ParseVerticalOverflow(overflow));

        try
        {
            live.Start(ctx =>
            {
                var wrapper = new SpectreLiveContext(
                    updateTarget: (next, markup) => ctx.UpdateTarget(ToRenderable(next, markup)),
                    refresh: () => ctx.Refresh(),
                    cancellationToken: cancellationToken);
                body(wrapper);
            });
        }
        finally
        {
            RestoreTerminalState(console);
        }
    }

    public string ReadText(
        string prompt,
        string? defaultValue,
        bool secret,
        char? mask,
        bool allowEmpty,
        string[]? choices,
        Func<string, bool>? validator,
        string validationErrorMessage)
    {
        IAnsiConsole console = EnsureInteractiveConsole();
        var textPrompt = new TextPrompt<string>(prompt);

        if (defaultValue is not null)
        {
            textPrompt.DefaultValue(defaultValue);
        }

        if (secret)
        {
            textPrompt.Secret(mask);
        }

        if (allowEmpty)
        {
            textPrompt.AllowEmpty();
        }

        if (choices is not null && choices.Length > 0)
        {
            textPrompt.AddChoices(choices);
        }

        if (validator is not null)
        {
            textPrompt.Validate(value =>
                validator(value)
                    ? ValidationResult.Success()
                    : ValidationResult.Error(validationErrorMessage));
        }

        return console.Prompt(textPrompt);
    }

    public bool ReadConfirm(string prompt, bool defaultValue)
    {
        IAnsiConsole console = EnsureInteractiveConsole();
        var confirm = new ConfirmationPrompt(prompt)
        {
            DefaultValue = defaultValue
        };

        return console.Prompt(confirm);
    }

    public T ReadSelection<T>(
        string title,
        IReadOnlyList<T> choices,
        Func<T, string> converter,
        int pageSize,
        bool enableSearch,
        string? searchPlaceholder,
        string? moreChoicesText,
        bool wrapAround) where T : notnull
    {
        IAnsiConsole console = EnsureInteractiveConsole();
        var prompt = new SelectionPrompt<T>()
            .Title(title)
            .PageSize(pageSize)
            .WrapAround(wrapAround)
            .UseConverter(item => EscapeMarkup(converter(item), stripAnsi: true))
            .AddChoices(choices);

        if (enableSearch)
        {
            prompt.EnableSearch();
            if (!string.IsNullOrEmpty(searchPlaceholder))
            {
                prompt.SearchPlaceholderText(searchPlaceholder);
            }
        }

        if (!string.IsNullOrEmpty(moreChoicesText))
        {
            prompt.MoreChoicesText(moreChoicesText);
        }

        return console.Prompt(prompt);
    }

    public IReadOnlyList<T> ReadMultiSelection<T>(
        string title,
        IReadOnlyList<T> choices,
        Func<T, string> converter,
        int pageSize,
        bool required,
        string? instructionsText,
        string? moreChoicesText,
        bool wrapAround) where T : notnull
    {
        IAnsiConsole console = EnsureInteractiveConsole();
        var prompt = new MultiSelectionPrompt<T>()
            .Title(title)
            .PageSize(pageSize)
            .Required(required)
            .WrapAround(wrapAround)
            .UseConverter(item => EscapeMarkup(converter(item), stripAnsi: true))
            .AddChoices(choices);

        if (!string.IsNullOrEmpty(instructionsText))
        {
            prompt.InstructionsText(instructionsText);
        }

        if (!string.IsNullOrEmpty(moreChoicesText))
        {
            prompt.MoreChoicesText(moreChoicesText);
        }

        return console.Prompt(prompt);
    }

    private IAnsiConsole EnsureInteractiveConsole()
    {
        IAnsiConsole console = ActiveConsole;
        if (!console.Profile.Capabilities.Interactive)
        {
            throw new InvalidOperationException(
                "Spectre interactive prompts require an interactive terminal host. " +
                "Refusing to prompt in a non-interactive or redirected session.");
        }

        return console;
    }

    private static void RestoreTerminalState(IAnsiConsole console)
    {
        try
        {
            console.Cursor.Show();
        }
        catch
        {
            // Best-effort cursor restoration on cancellation or failure.
        }
    }

    private static string StripUnsafeControlSequences(string value)
    {
        string withoutAnsi = AnsiEscapeRegex.Replace(value, string.Empty);
        var chars = new char[withoutAnsi.Length];
        int length = 0;
        foreach (char c in withoutAnsi)
        {
            if (c == '\r' || c == '\n' || c == '\t' || !char.IsControl(c))
            {
                chars[length++] = c;
            }
        }

        return new string(chars, 0, length);
    }

    private IRenderable ToRenderable(object? value, bool allowMarkup)
    {
        if (value is PSObject psObject)
        {
            value = psObject.BaseObject;
        }

        if (value is null)
        {
            return new Text(string.Empty);
        }

        if (value is SpectreRenderable wrapped && wrapped.Inner is IRenderable innerRenderable)
        {
            return innerRenderable;
        }

        if (value is IRenderable direct)
        {
            return direct;
        }

        string text = value.ToString() ?? string.Empty;
        return allowMarkup
            ? new Markup(text)
            : new Text(StripUnsafeControlSequences(text));
    }

    private void AddTreeNode(IHasTreeNodes parent, object? rawNode, bool allowMarkup)
    {
        if (rawNode is PSObject psObj)
        {
            rawNode = psObj.BaseObject;
        }

        if (rawNode is null)
        {
            return;
        }

        if (rawNode is IDictionary dict)
        {
            object? labelVal = null;
            object? childrenVal = null;
            foreach (DictionaryEntry entry in dict)
            {
                string key = entry.Key?.ToString() ?? string.Empty;
                if (string.Equals(key, "Label", StringComparison.OrdinalIgnoreCase))
                {
                    labelVal = entry.Value;
                }
                else if (string.Equals(key, "Nodes", StringComparison.OrdinalIgnoreCase) ||
                         string.Equals(key, "Children", StringComparison.OrdinalIgnoreCase))
                {
                    childrenVal = entry.Value;
                }
            }

            if (labelVal is not null)
            {
                TreeNode added = parent.AddNode(ToRenderable(labelVal, allowMarkup));
                if (childrenVal is IEnumerable childSeq && childrenVal is not string)
                {
                    foreach (object? child in childSeq)
                    {
                        AddTreeNode(added, child, allowMarkup);
                    }
                }
                return;
            }

            // Map-style tree: each key is a node label and its value holds nested children.
            foreach (DictionaryEntry entry in dict)
            {
                TreeNode added = parent.AddNode(ToRenderable(entry.Key, allowMarkup));
                if (entry.Value is IDictionary nestedDict)
                {
                    AddTreeNode(added, nestedDict, allowMarkup);
                }
                else if (entry.Value is IEnumerable childSeq && entry.Value is not string)
                {
                    foreach (object? child in childSeq)
                    {
                        AddTreeNode(added, child, allowMarkup);
                    }
                }
                else if (entry.Value is not null)
                {
                    added.AddNode(ToRenderable(entry.Value, allowMarkup));
                }
            }
            return;
        }

        parent.AddNode(ToRenderable(rawNode, allowMarkup));
    }

    private static readonly Color[] DefaultChartPalette =
    [
        Color.Green, Color.Blue, Color.Yellow, Color.Cyan1, Color.Magenta1, Color.Red, Color.Orange1
    ];

    private static Color ParseColor(string value)
    {
        Style parsed = Style.Parse(value);
        return parsed.Foreground;
    }

    private static Justify ParseJustify(string value) => value.ToLowerInvariant() switch
    {
        "left" => Justify.Left,
        "center" => Justify.Center,
        "right" => Justify.Right,
        _ => throw new ArgumentException($"Unsupported alignment '{value}'. Valid values: Left, Center, Right.", nameof(value))
    };

    private static TableBorder ParseTableBorder(string value) => value.ToLowerInvariant() switch
    {
        "rounded" => TableBorder.Rounded,
        "square" => TableBorder.Square,
        "heavy" => TableBorder.Heavy,
        "double" => TableBorder.Double,
        "minimal" => TableBorder.Minimal,
        "simple" => TableBorder.Simple,
        "ascii" => TableBorder.Ascii,
        "markdown" => TableBorder.Markdown,
        "none" => TableBorder.None,
        _ => throw new ArgumentException($"Unsupported table border '{value}'.", nameof(value))
    };

    private static BoxBorder ParseBoxBorder(string value) => value.ToLowerInvariant() switch
    {
        "rounded" => BoxBorder.Rounded,
        "square" => BoxBorder.Square,
        "heavy" => BoxBorder.Heavy,
        "double" => BoxBorder.Double,
        "ascii" => BoxBorder.Ascii,
        "none" => BoxBorder.None,
        _ => throw new ArgumentException($"Unsupported panel border '{value}'.", nameof(value))
    };

    private static TreeGuide ParseTreeGuide(string value) => value.ToLowerInvariant() switch
    {
        "ascii" => TreeGuide.Ascii,
        "line" => TreeGuide.Line,
        "doubleline" => TreeGuide.DoubleLine,
        "boldline" => TreeGuide.BoldLine,
        _ => throw new ArgumentException($"Unsupported tree guide '{value}'.", nameof(value))
    };

    private static Padding ParsePadding(int[] values) => values.Length switch
    {
        1 => new Padding(values[0]),
        2 => new Padding(values[0], values[1]),
        4 => new Padding(values[0], values[1], values[2], values[3]),
        _ => throw new ArgumentException("Padding requires 1 (all), 2 (horizontal, vertical), or 4 (left, top, right, bottom) integers.", nameof(values))
    };

    private static ExceptionFormats ParseExceptionFormat(string value) => value.ToLowerInvariant() switch
    {
        "default" => ExceptionFormats.Default,
        "shortenpaths" => ExceptionFormats.ShortenPaths,
        "shortentypes" => ExceptionFormats.ShortenTypes,
        "shortenmethods" => ExceptionFormats.ShortenMethods,
        "shorteneverything" => ExceptionFormats.ShortenEverything,
        "showlinks" => ExceptionFormats.ShowLinks,
        _ => throw new ArgumentException($"Unsupported exception format '{value}'.", nameof(value))
    };

    private static Spinner ParseSpinner(string value) => value.ToLowerInvariant() switch
    {
        "default" => Spinner.Known.Default,
        "dots" => Spinner.Known.Dots,
        "dots2" => Spinner.Known.Dots2,
        "line" => Spinner.Known.Line,
        "arc" => Spinner.Known.Arc,
        "star" => Spinner.Known.Star,
        "bouncingbar" => Spinner.Known.BouncingBar,
        "clock" => Spinner.Known.Clock,
        "ascii" => Spinner.Known.Ascii,
        _ => throw new ArgumentException($"Unsupported spinner '{value}'. Valid values: Default, Dots, Dots2, Line, Arc, Star, BouncingBar, Clock, Ascii.", nameof(value))
    };

    private static ProgressColumn ParseProgressColumn(string value) => value.ToLowerInvariant() switch
    {
        "taskdescription" => new TaskDescriptionColumn(),
        "progressbar" => new ProgressBarColumn(),
        "percentage" => new PercentageColumn(),
        "remainingtime" => new RemainingTimeColumn(),
        "elapsedtime" => new ElapsedTimeColumn(),
        "spinner" => new SpinnerColumn(),
        "downloaded" => new DownloadedColumn(),
        "transferspeed" => new TransferSpeedColumn(),
        _ => throw new ArgumentException($"Unsupported progress column '{value}'.", nameof(value))
    };

    private static VerticalOverflow ParseVerticalOverflow(string value) => value.ToLowerInvariant() switch
    {
        "ellipsis" => VerticalOverflow.Ellipsis,
        "crop" => VerticalOverflow.Crop,
        "visible" => VerticalOverflow.Visible,
        _ => throw new ArgumentException($"Unsupported live overflow mode '{value}'. Valid values: Ellipsis, Crop, Visible.", nameof(value))
    };
}
