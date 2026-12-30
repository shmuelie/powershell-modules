using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Text.Json;

namespace MicrosoftStorePredictor;

public sealed class MicrosoftStoreCommandPredictor : ICommandPredictor
{
    private enum SlotKind
    {
        None,
        NativeSubcommand,
        NativeOption,
        AppListingType,
        GameListingType,
        AppCategory,
        GameCategory,
        InstalledApp
    }

    private readonly record struct SuggestionSlot(SlotKind Kind, string Prefix, string Partial, string ContextKey = "");

    private sealed record CachedMetadata(string[] InstalledApps, string[] AppCategories, string[] GameCategories);

    internal static readonly Guid PredictorId = new("c3e7a914-6d28-4f1b-9a52-8e4c1b70d3f9");

    private static readonly string[] PublicSubcommands =
    [
        "addons", "app-categories", "browse-apps", "browse-games", "extension",
        "game-categories", "install", "installed", "protocol", "publisher",
        "search", "show", "similar", "update", "updates"
    ];

    private static readonly string[] AppListingTypes =
    [
        "top-free", "top-paid", "new-and-trending", "most-popular", "top-grossing"
    ];

    private static readonly string[] GameListingTypes =
    [
        "top-free", "top-paid", "top-grossing"
    ];

    private static readonly string[] DefaultAppCategories =
    [
        "Business", "Developer tools", "Education", "Entertainment",
        "Health & fitness", "Lifestyle", "Music", "News & weather",
        "Personalization", "Photo & video", "Productivity", "Security",
        "Shopping", "Social", "Travel", "Utilities & tools"
    ];

    private static readonly string[] DefaultGameCategories =
    [
        "Action & adventure", "Card & board", "Classics", "Family & kids",
        "Fighting", "Multi-player online battle arena", "Platformer",
        "Puzzle & trivia", "Racing & flying", "Role playing", "Shooter",
        "Simulation", "Sports", "Strategy"
    ];

    private static readonly IReadOnlyDictionary<string, string[]> SubcommandOptions =
        new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase)
        {
            ["search"] = ["--type", "--market", "--language", "--format"],
            ["show"] = ["--market", "--language", "--format"],
            ["similar"] = ["--market", "--language", "--format"],
            ["browse-apps"] = ["--category", "--subcategory", "--page", "--only-sale", "--market", "--language", "--format"],
            ["browse-games"] = ["--category", "--page", "--only-sale", "--only-game-pass", "--number-of-players", "--market", "--language", "--format"],
            ["addons"] = ["--market", "--language", "--format"],
            ["extension"] = ["--market", "--language", "--format"],
            ["protocol"] = ["--market", "--language", "--format"],
            ["publisher"] = ["--market", "--language", "--format"],
            ["app-categories"] = ["--market", "--language", "--format"],
            ["game-categories"] = ["--market", "--language", "--format"],
            ["installed"] = ["--filter", "--sort", "--reverse", "--format"],
            ["install"] = ["--format"],
            ["update"] = ["--apply", "--format"],
            ["updates"] = ["--filter", "--sort", "--reverse", "--format"]
        };

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(60);
    private static readonly TimeSpan CommandTimeout = TimeSpan.FromSeconds(4);

    private volatile CachedMetadata _cache = new([], DefaultAppCategories, DefaultGameCategories);
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static MicrosoftStoreCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "MicrosoftStore";
    public string Description => "Suggests public store.exe subcommands, categories, listing types, and locally installed Microsoft Store apps.";

    public static void InvalidateCache()
    {
        if (Instance is { } instance)
        {
            Interlocked.Exchange(ref instance._cacheTimeTicks, DateTime.MinValue.Ticks);
        }
    }

    public void SetCachedMetadataForTesting(string[]? installedApps, string[]? appCategories, string[]? gameCategories)
    {
        _cache = new CachedMetadata(
            installedApps ?? [],
            appCategories ?? DefaultAppCategories,
            gameCategories ?? DefaultGameCategories);
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        var input = context.InputAst?.Extent.Text;
        if (string.IsNullOrWhiteSpace(input))
        {
            return default;
        }

        if (!TryGetSuggestionSlot(context.InputAst, input, out var slot))
        {
            return default;
        }

        if (slot.Kind != SlotKind.NativeOption && slot.Partial.StartsWith("-", StringComparison.Ordinal))
        {
            return default;
        }

        if (slot.Kind == SlotKind.InstalledApp && !cancellationToken.IsCancellationRequested)
        {
            QueueInstalledAppsRefreshIfExpired();
        }

        var candidates = GetCandidatesForSlot(slot);
        if (candidates.Length == 0)
        {
            return default;
        }

        var suggestions = new List<PredictiveSuggestion>();
        foreach (var candidate in candidates)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (slot.Partial.Length == 0 || candidate.Contains(slot.Partial, StringComparison.OrdinalIgnoreCase))
            {
                var formatted = slot.Kind is SlotKind.NativeSubcommand or SlotKind.NativeOption or SlotKind.AppListingType or SlotKind.GameListingType
                    ? candidate
                    : FormatLiteralArgument(candidate);
                suggestions.Add(new PredictiveSuggestion($"{slot.Prefix}{formatted}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private string[] GetCandidatesForSlot(SuggestionSlot slot)
    {
        var snapshot = _cache;
        return slot.Kind switch
        {
            SlotKind.NativeSubcommand => PublicSubcommands,
            SlotKind.NativeOption => SubcommandOptions.TryGetValue(slot.ContextKey, out var options) ? options : [],
            SlotKind.AppListingType => AppListingTypes,
            SlotKind.GameListingType => GameListingTypes,
            SlotKind.AppCategory => snapshot.AppCategories,
            SlotKind.GameCategory => snapshot.GameCategories,
            SlotKind.InstalledApp => snapshot.InstalledApps,
            _ => []
        };
    }

    private void QueueInstalledAppsRefreshIfExpired()
    {
        if (!OperatingSystem.IsWindows())
        {
            return;
        }

        var cacheTime = new DateTime(Interlocked.Read(ref _cacheTimeTicks), DateTimeKind.Utc);
        if (DateTime.UtcNow - cacheTime <= CacheDuration)
        {
            return;
        }

        if (Interlocked.CompareExchange(ref _refreshing, 1, 0) != 0)
        {
            return;
        }

        _ = Task.Run(() =>
        {
            try
            {
                var installed = FetchInstalledApps();
                var current = _cache;
                _cache = new CachedMetadata(installed, current.AppCategories, current.GameCategories);
                Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
            }
            catch
            {
                // Fail closed on missing store.exe or parse errors.
            }
            finally
            {
                Interlocked.Exchange(ref _refreshing, 0);
            }
        });
    }

    internal static string[] ParseInstalledAppsJsonLines(string? jsonLines)
    {
        if (string.IsNullOrWhiteSpace(jsonLines))
        {
            return [];
        }

        var results = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        using var reader = new StringReader(jsonLines);
        while (reader.ReadLine() is { } rawLine)
        {
            var line = rawLine.Trim();
            if (line.Length == 0)
            {
                continue;
            }

            try
            {
                using var doc = JsonDocument.Parse(line);
                var root = doc.RootElement;
                if (root.ValueKind != JsonValueKind.Object)
                {
                    continue;
                }

                if (root.TryGetProperty("type", out var typeEl) &&
                    typeEl.ValueKind == JsonValueKind.String &&
                    !string.Equals(typeEl.GetString(), "item", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                var dataElement = root.TryGetProperty("data", out var dataProp) && dataProp.ValueKind == JsonValueKind.Object
                    ? dataProp
                    : root;

                foreach (var propName in new[] { "name", "title", "productId" })
                {
                    if (TryGetPropertyIgnoreCase(dataElement, propName, out var valEl) &&
                        valEl.ValueKind == JsonValueKind.String)
                    {
                        var val = valEl.GetString()?.Trim();
                        if (!string.IsNullOrWhiteSpace(val) && seen.Add(val))
                        {
                            results.Add(val);
                            break;
                        }
                    }
                }
            }
            catch
            {
                // Ignore malformed lines and continue fail-closed.
            }
        }

        return results.ToArray();
    }

    private static bool TryGetPropertyIgnoreCase(JsonElement element, string propertyName, out JsonElement value)
    {
        foreach (var property in element.EnumerateObject())
        {
            if (string.Equals(property.Name, propertyName, StringComparison.OrdinalIgnoreCase))
            {
                value = property.Value;
                return true;
            }
        }

        value = default;
        return false;
    }

    private static string[] FetchInstalledApps()
    {
        var storePath = TryResolveStoreExe();
        if (storePath is null)
        {
            return [];
        }

        try
        {
            var startInfo = new ProcessStartInfo(storePath)
            {
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                RedirectStandardInput = true,
                CreateNoWindow = true
            };
            startInfo.ArgumentList.Add("installed");
            startInfo.ArgumentList.Add("--format");
            startInfo.ArgumentList.Add("jsonl");

            using var process = Process.Start(startInfo);
            if (process is null)
            {
                return [];
            }

            process.StandardInput.Close();
            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();

            if (!process.WaitForExit((int)CommandTimeout.TotalMilliseconds))
            {
                try
                {
                    process.Kill(entireProcessTree: true);
                }
                catch
                {
                }

                _ = Task.WaitAll([stdoutTask, stderrTask], (int)CommandTimeout.TotalMilliseconds);
                return [];
            }

            if (!Task.WaitAll([stdoutTask, stderrTask], (int)CommandTimeout.TotalMilliseconds))
            {
                return [];
            }

            return process.ExitCode == 0
                ? ParseInstalledAppsJsonLines(stdoutTask.Result)
                : [];
        }
        catch
        {
            return [];
        }
    }

    private static string? TryResolveStoreExe()
    {
        if (!OperatingSystem.IsWindows())
        {
            return null;
        }

        var path = Environment.GetEnvironmentVariable("PATH");
        if (string.IsNullOrWhiteSpace(path))
        {
            return null;
        }

        foreach (var rawSegment in path.Split(Path.PathSeparator))
        {
            var segment = rawSegment.Trim().Trim('"');
            if (segment.Length == 0)
            {
                continue;
            }

            var candidate = Path.Combine(segment, "store.exe");
            if (File.Exists(candidate))
            {
                return candidate;
            }
        }

        return null;
    }

    private static bool TryGetSuggestionSlot(Ast? inputAst, string input, out SuggestionSlot slot)
    {
        slot = default;
        if (inputAst is not ScriptBlockAst { EndBlock.Statements.Count: 1 } scriptBlockAst)
        {
            return false;
        }

        if (scriptBlockAst.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipelineAst)
        {
            return false;
        }

        if (pipelineAst.PipelineElements[0] is not CommandAst commandAst ||
            commandAst.Redirections.Count != 0 ||
            commandAst.CommandElements.Count == 0)
        {
            return false;
        }

        if (commandAst.CommandElements[0] is not StringConstantExpressionAst commandNameAst)
        {
            return false;
        }

        var commandName = commandNameAst.Value;
        if (string.Equals(commandName, "store", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(commandName, "store.exe", StringComparison.OrdinalIgnoreCase))
        {
            return TryResolveNativeSlot(commandAst, input, out slot);
        }

        return TryResolveCmdletSlot(commandName, commandAst, input, out slot);
    }

    private static bool TryResolveNativeSlot(CommandAst commandAst, string input, out SuggestionSlot slot)
    {
        slot = default;
        var elements = commandAst.CommandElements;
        if (elements.Count == 1)
        {
            slot = InputEndsWithWhitespace(input)
                ? new SuggestionSlot(SlotKind.NativeSubcommand, input, string.Empty)
                : new SuggestionSlot(SlotKind.NativeSubcommand, $"{input} ", string.Empty);
            return true;
        }

        if (elements[1] is not StringConstantExpressionAst subAst)
        {
            return false;
        }

        var subcommand = subAst.Value;
        if (elements.Count == 2 && !InputEndsWithWhitespace(input))
        {
            return TryCreateSlotForLiteral(subAst, input, SlotKind.NativeSubcommand, out slot);
        }

        var lastIndex = elements.Count - 1;
        var lastEl = elements[lastIndex];
        var lastText = lastEl.Extent.Text;

        // Option name completion (e.g., `store browse-apps --c`)
        if (lastText.StartsWith("-", StringComparison.Ordinal) && !InputEndsWithWhitespace(input) &&
            SubcommandOptions.ContainsKey(subcommand))
        {
            var startOffset = lastEl.Extent.StartOffset;
            if (startOffset >= 0 && startOffset <= input.Length)
            {
                slot = new SuggestionSlot(SlotKind.NativeOption, input[..startOffset], lastText, subcommand);
                return true;
            }
        }

        // Option value completion (e.g., `store browse-apps --category `, `store installed --filter `)
        if (string.Equals(lastText, "--category", StringComparison.OrdinalIgnoreCase))
        {
            var catKind = string.Equals(subcommand, "browse-games", StringComparison.OrdinalIgnoreCase)
                ? SlotKind.GameCategory
                : SlotKind.AppCategory;
            slot = InputEndsWithWhitespace(input)
                ? new SuggestionSlot(catKind, input, string.Empty)
                : new SuggestionSlot(catKind, $"{input} ", string.Empty);
            return true;
        }

        if (string.Equals(lastText, "--filter", StringComparison.OrdinalIgnoreCase) &&
            (string.Equals(subcommand, "installed", StringComparison.OrdinalIgnoreCase) ||
             string.Equals(subcommand, "updates", StringComparison.OrdinalIgnoreCase)))
        {
            slot = InputEndsWithWhitespace(input)
                ? new SuggestionSlot(SlotKind.InstalledApp, input, string.Empty)
                : new SuggestionSlot(SlotKind.InstalledApp, $"{input} ", string.Empty);
            return true;
        }

        if (lastIndex >= 2 && lastEl is StringConstantExpressionAst valueLiteral && !InputEndsWithWhitespace(input))
        {
            var prevText = elements[lastIndex - 1].Extent.Text;
            if (string.Equals(prevText, "--category", StringComparison.OrdinalIgnoreCase))
            {
                var catKind = string.Equals(subcommand, "browse-games", StringComparison.OrdinalIgnoreCase)
                    ? SlotKind.GameCategory
                    : SlotKind.AppCategory;
                return TryCreateSlotForLiteral(valueLiteral, input, catKind, out slot);
            }

            if (string.Equals(prevText, "--filter", StringComparison.OrdinalIgnoreCase) &&
                (string.Equals(subcommand, "installed", StringComparison.OrdinalIgnoreCase) ||
                 string.Equals(subcommand, "updates", StringComparison.OrdinalIgnoreCase)))
            {
                return TryCreateSlotForLiteral(valueLiteral, input, SlotKind.InstalledApp, out slot);
            }
        }

        // Positional slots right after subcommand
        if (elements.Count == 2 && InputEndsWithWhitespace(input))
        {
            if (string.Equals(subcommand, "browse-apps", StringComparison.OrdinalIgnoreCase))
            {
                slot = new SuggestionSlot(SlotKind.AppListingType, input, string.Empty);
                return true;
            }

            if (string.Equals(subcommand, "browse-games", StringComparison.OrdinalIgnoreCase))
            {
                slot = new SuggestionSlot(SlotKind.GameListingType, input, string.Empty);
                return true;
            }

            if (string.Equals(subcommand, "update", StringComparison.OrdinalIgnoreCase))
            {
                slot = new SuggestionSlot(SlotKind.InstalledApp, input, string.Empty);
                return true;
            }
        }

        if (elements.Count == 3 && elements[2] is StringConstantExpressionAst posAst && !InputEndsWithWhitespace(input))
        {
            if (string.Equals(subcommand, "browse-apps", StringComparison.OrdinalIgnoreCase))
            {
                return TryCreateSlotForLiteral(posAst, input, SlotKind.AppListingType, out slot);
            }

            if (string.Equals(subcommand, "browse-games", StringComparison.OrdinalIgnoreCase))
            {
                return TryCreateSlotForLiteral(posAst, input, SlotKind.GameListingType, out slot);
            }

            if (string.Equals(subcommand, "update", StringComparison.OrdinalIgnoreCase))
            {
                return TryCreateSlotForLiteral(posAst, input, SlotKind.InstalledApp, out slot);
            }
        }

        return false;
    }

    private static bool TryResolveCmdletSlot(string commandName, CommandAst commandAst, string input, out SuggestionSlot slot)
    {
        slot = default;
        var elements = commandAst.CommandElements;

        var isBrowseApp = string.Equals(commandName, "Get-MicrosoftStoreApp", StringComparison.OrdinalIgnoreCase);
        var isBrowseGame = string.Equals(commandName, "Get-MicrosoftStoreGame", StringComparison.OrdinalIgnoreCase);
        var isUpdateApp = string.Equals(commandName, "Update-MicrosoftStoreApp", StringComparison.OrdinalIgnoreCase);
        var isInstalledOrUpdates =
            string.Equals(commandName, "Get-MicrosoftStoreInstalledApp", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(commandName, "Get-MicrosoftStoreUpdate", StringComparison.OrdinalIgnoreCase);

        if (!isBrowseApp && !isBrowseGame && !isUpdateApp && !isInstalledOrUpdates)
        {
            return false;
        }

        if (elements.Count == 1)
        {
            var positionalKind = isBrowseApp ? SlotKind.AppListingType
                : isBrowseGame ? SlotKind.GameListingType
                : isUpdateApp ? SlotKind.InstalledApp
                : SlotKind.None;
            if (positionalKind == SlotKind.None)
            {
                return false;
            }

            slot = InputEndsWithWhitespace(input)
                ? new SuggestionSlot(positionalKind, input, string.Empty)
                : new SuggestionSlot(positionalKind, $"{input} ", string.Empty);
            return true;
        }

        var lastIndex = elements.Count - 1;
        var last = elements[lastIndex];

        if (last is CommandParameterAst lastParam)
        {
            var kind = MapCmdletParameter(lastParam.ParameterName, isBrowseApp, isBrowseGame, isUpdateApp, isInstalledOrUpdates);
            if (kind == SlotKind.None)
            {
                return false;
            }

            if (lastParam.Argument is not null)
            {
                return lastParam.Argument is StringConstantExpressionAst inlineLit &&
                    TryCreateSlotForLiteral(inlineLit, input, kind, out slot);
            }

            slot = InputEndsWithWhitespace(input) || HasOnlyTrailingWhitespace(input, lastParam.Extent.EndOffset)
                ? new SuggestionSlot(kind, input, string.Empty)
                : new SuggestionSlot(kind, $"{input} ", string.Empty);
            return true;
        }

        if (last is StringConstantExpressionAst valueLiteral && !InputEndsWithWhitespace(input))
        {
            if (lastIndex >= 2 &&
                elements[lastIndex - 1] is CommandParameterAst prevParam &&
                prevParam.Argument is null)
            {
                var kind = MapCmdletParameter(prevParam.ParameterName, isBrowseApp, isBrowseGame, isUpdateApp, isInstalledOrUpdates);
                if (kind != SlotKind.None)
                {
                    return TryCreateSlotForLiteral(valueLiteral, input, kind, out slot);
                }

                return false;
            }

            if (elements.Count == 2)
            {
                var positionalKind = isBrowseApp ? SlotKind.AppListingType
                    : isBrowseGame ? SlotKind.GameListingType
                    : isUpdateApp ? SlotKind.InstalledApp
                    : SlotKind.None;
                if (positionalKind != SlotKind.None)
                {
                    return TryCreateSlotForLiteral(valueLiteral, input, positionalKind, out slot);
                }
            }
        }

        return false;
    }

    private static SlotKind MapCmdletParameter(
        string parameterName,
        bool isBrowseApp,
        bool isBrowseGame,
        bool isUpdateApp,
        bool isInstalledOrUpdates)
    {
        if (isBrowseApp)
        {
            if (string.Equals(parameterName, "Category", StringComparison.OrdinalIgnoreCase))
            {
                return SlotKind.AppCategory;
            }

            if (string.Equals(parameterName, "ListingType", StringComparison.OrdinalIgnoreCase))
            {
                return SlotKind.AppListingType;
            }
        }

        if (isBrowseGame)
        {
            if (string.Equals(parameterName, "Category", StringComparison.OrdinalIgnoreCase))
            {
                return SlotKind.GameCategory;
            }

            if (string.Equals(parameterName, "ListingType", StringComparison.OrdinalIgnoreCase))
            {
                return SlotKind.GameListingType;
            }
        }

        if (isUpdateApp &&
            (string.Equals(parameterName, "Product", StringComparison.OrdinalIgnoreCase) ||
             string.Equals(parameterName, "Name", StringComparison.OrdinalIgnoreCase) ||
             string.Equals(parameterName, "ProductId", StringComparison.OrdinalIgnoreCase) ||
             string.Equals(parameterName, "UpdateId", StringComparison.OrdinalIgnoreCase) ||
             string.Equals(parameterName, "Id", StringComparison.OrdinalIgnoreCase)))
        {
            return SlotKind.InstalledApp;
        }

        if (isInstalledOrUpdates &&
            string.Equals(parameterName, "Filter", StringComparison.OrdinalIgnoreCase))
        {
            return SlotKind.InstalledApp;
        }

        return SlotKind.None;
    }

    private static bool TryCreateSlotForLiteral(
        StringConstantExpressionAst literal,
        string input,
        SlotKind kind,
        out SuggestionSlot slot,
        string contextKey = "")
    {
        slot = default;
        var startOffset = literal.Extent.StartOffset;
        var endOffset = literal.Extent.EndOffset;
        if (startOffset < 0 || endOffset < startOffset || endOffset > input.Length)
        {
            return false;
        }

        slot = new SuggestionSlot(kind, input[..startOffset], literal.Value, contextKey);
        return true;
    }

    private static bool InputEndsWithWhitespace(string value) =>
        value.Length > 0 && char.IsWhiteSpace(value[^1]);

    private static bool HasOnlyTrailingWhitespace(string value, int offset)
    {
        if (offset >= value.Length)
        {
            return false;
        }

        for (var index = offset; index < value.Length; index++)
        {
            if (!char.IsWhiteSpace(value[index]))
            {
                return false;
            }
        }

        return true;
    }

    public static string FormatLiteralArgument(string argument)
    {
        var ast = Parser.ParseInput($"_ {argument}", out _, out var errors);
        if (errors.Length == 0 &&
            ast.EndBlock.Statements.Count == 1 &&
            ast.EndBlock.Statements[0] is PipelineAst { PipelineElements.Count: 1 } pipeline &&
            pipeline.PipelineElements[0] is CommandAst { CommandElements.Count: 2, Redirections.Count: 0 } command &&
            command.CommandElements[1] is StringConstantExpressionAst { StringConstantType: StringConstantType.BareWord } literal &&
            string.Equals(literal.Value, argument, StringComparison.Ordinal))
        {
            return argument;
        }

        return $"'{CodeGeneration.EscapeSingleQuotedStringContent(argument)}'";
    }

    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }
}

public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new MicrosoftStoreCommandPredictor();
        MicrosoftStoreCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        MicrosoftStoreCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, MicrosoftStoreCommandPredictor.PredictorId);
    }
}
