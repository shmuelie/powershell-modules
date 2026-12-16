using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Text.Json;

namespace WindowsTerminalPredictor;

public sealed class WindowsTerminalCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("7c57f8e0-a8c0-4b89-b9e3-1d3d4d1f319f");

    private static readonly string[] SettingsPackages =
    [
        "Microsoft.WindowsTerminal_8wekyb3d8bbwe",
        "Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe"
    ];

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);
    private static readonly JsonDocumentOptions JsonOptions = new()
    {
        AllowTrailingCommas = true,
        CommentHandling = JsonCommentHandling.Skip
    };

    private readonly CacheEntry _settingsOnlyCache = new();
    private readonly CacheEntry _withFragmentsCache = new();

    internal static WindowsTerminalCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "WindowsTerminal";
    public string Description => "Suggests Get-WindowsTerminalProfile -Name values from local Windows Terminal settings.";

    public static void InvalidateCache()
    {
        if (Instance is not null)
        {
            Instance.InvalidateCacheCore();
        }
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        if (!OperatingSystem.IsWindows())
        {
            return default;
        }

        if (!TryGetNameSlot(context.InputAst, out var slot, out var includeFragments))
        {
            return default;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            RefreshCache(includeFragments);
        }

        var cache = GetCache(includeFragments);
        var profileNames = cache.ProfileNames;
        if (profileNames is null || profileNames.Length == 0)
        {
            return default;
        }

        var suggestions = new List<PredictiveSuggestion>();
        foreach (var profileName in profileNames)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (slot.TypedValue.Length == 0 || profileName.Contains(slot.TypedValue, StringComparison.OrdinalIgnoreCase))
            {
                var suggestion = slot.Apply(context.InputAst.Extent.Text, FormatLiteralArgument(profileName));
                suggestions.Add(new PredictiveSuggestion(suggestion));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }

    internal static string[] FetchProfileNames(bool includeFragments)
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var settingsPath = TryGetSettingsPath();
        if (settingsPath is null)
        {
            return [];
        }

        try
        {
            var profileNames = new List<string>();
            profileNames.AddRange(ReadSettingsProfileNames(settingsPath));

            if (includeFragments)
            {
                foreach (var fragmentDirectory in GetFragmentDirectories())
                {
                    if (!Directory.Exists(fragmentDirectory))
                    {
                        continue;
                    }

                    foreach (var fragmentFile in EnumerateFragmentFiles(fragmentDirectory))
                    {
                        profileNames.AddRange(ReadFragmentProfileNames(fragmentFile));
                    }
                }
            }

            return DistinctProfileNames(profileNames);
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"WindowsTerminalPredictor profile fetch failed: {ex}");
            return [];
        }
    }

    private void InvalidateCacheCore()
    {
        foreach (var cache in new[] { _settingsOnlyCache, _withFragmentsCache })
        {
            Interlocked.Exchange(ref cache.CacheTimeTicks, DateTime.MinValue.Ticks);
        }
    }

    private void RefreshCache(bool includeFragments)
    {
        var cache = GetCache(includeFragments);
        if (!IsRefreshNeeded(cache))
        {
            return;
        }

        if (Interlocked.CompareExchange(ref cache.Refreshing, 1, 0) != 0)
        {
            return;
        }

        try
        {
            _ = Task.Run(() =>
            {
                try
                {
                    cache.ProfileNames = FetchProfileNames(includeFragments);
                    Interlocked.Exchange(ref cache.CacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"WindowsTerminalPredictor cache refresh failed: {ex}");
                    cache.ProfileNames = [];
                    Interlocked.Exchange(ref cache.CacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                finally
                {
                    Interlocked.Exchange(ref cache.Refreshing, 0);
                }
            });
        }
        catch
        {
            Interlocked.Exchange(ref cache.Refreshing, 0);
            throw;
        }
    }

    private CacheEntry GetCache(bool includeFragments) => includeFragments ? _withFragmentsCache : _settingsOnlyCache;

    private static bool IsRefreshNeeded(CacheEntry cache)
    {
        if (cache.ProfileNames is null)
        {
            return true;
        }

        var timestamp = new DateTime(Interlocked.Read(ref cache.CacheTimeTicks), DateTimeKind.Utc);
        return DateTime.UtcNow - timestamp > CacheDuration;
    }

    private static string? TryGetSettingsPath()
    {
        var localAppData = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (string.IsNullOrWhiteSpace(localAppData))
        {
            return null;
        }

        foreach (var package in SettingsPackages)
        {
            var candidate = Path.Combine(localAppData, "Packages", package, "LocalState", "settings.json");
            if (File.Exists(candidate))
            {
                return candidate;
            }
        }

        return null;
    }

    private static IEnumerable<string> GetFragmentDirectories()
    {
        var localAppData = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (!string.IsNullOrWhiteSpace(localAppData))
        {
            yield return Path.Combine(localAppData, "Microsoft", "Windows Terminal", "Fragments");
        }

        var programData = Environment.GetEnvironmentVariable("ProgramData");
        if (!string.IsNullOrWhiteSpace(programData))
        {
            yield return Path.Combine(programData, "Microsoft", "Windows Terminal", "Fragments");
        }
    }

    private static IEnumerable<string> EnumerateFragmentFiles(string directoryPath)
    {
        IEnumerable<string> files;
        try
        {
            files = Directory.EnumerateFiles(directoryPath, "*.json", SearchOption.AllDirectories);
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"WindowsTerminalPredictor fragment enumeration failed for '{directoryPath}': {ex}");
            yield break;
        }

        foreach (var file in files)
        {
            yield return file;
        }
    }

    private static IReadOnlyCollection<string> ReadSettingsProfileNames(string settingsPath)
    {
        using var settingsDocument = ParseJsonFile(settingsPath);
        if (settingsDocument is null ||
            !settingsDocument.RootElement.TryGetProperty("profiles", out var profiles) ||
            profiles.ValueKind != JsonValueKind.Object ||
            !profiles.TryGetProperty("list", out var profileList) ||
            profileList.ValueKind != JsonValueKind.Array)
        {
            return [];
        }

        return ReadProfileNames(profileList);
    }

    private static IReadOnlyCollection<string> ReadFragmentProfileNames(string fragmentPath)
    {
        using var fragmentDocument = ParseJsonFile(fragmentPath);
        if (fragmentDocument is null ||
            !fragmentDocument.RootElement.TryGetProperty("profiles", out var profiles) ||
            profiles.ValueKind != JsonValueKind.Array)
        {
            return [];
        }

        return ReadProfileNames(profiles);
    }

    private static JsonDocument? ParseJsonFile(string path)
    {
        try
        {
            using var stream = File.OpenRead(path);
            return JsonDocument.Parse(stream, JsonOptions);
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"WindowsTerminalPredictor JSON parse failed for '{path}': {ex}");
            return null;
        }
    }

    private static IReadOnlyCollection<string> ReadProfileNames(JsonElement profilesElement)
    {
        var names = new List<string>();
        foreach (var profile in profilesElement.EnumerateArray())
        {
            if (profile.ValueKind != JsonValueKind.Object ||
                !profile.TryGetProperty("name", out var nameElement) ||
                nameElement.ValueKind != JsonValueKind.String)
            {
                continue;
            }

            var name = nameElement.GetString();
            if (!string.IsNullOrWhiteSpace(name))
            {
                names.Add(name);
            }
        }

        return names;
    }

    private static string[] DistinctProfileNames(IEnumerable<string> profileNames)
    {
        var results = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var profileName in profileNames)
        {
            if (seen.Add(profileName))
            {
                results.Add(profileName);
            }
        }

        return results.ToArray();
    }

    private static bool TryGetNameSlot(Ast inputAst, out NameSlot slot, out bool includeFragments)
    {
        slot = default;
        includeFragments = false;

        if (inputAst is not ScriptBlockAst { EndBlock.Statements.Count: 1 } scriptBlock ||
            scriptBlock.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipeline ||
            pipeline.PipelineElements[0] is not CommandAst commandAst ||
            commandAst.Redirections.Count != 0)
        {
            return false;
        }

        var commandName = commandAst.GetCommandName();
        if (!string.Equals(commandName, "Get-WindowsTerminalProfile", StringComparison.OrdinalIgnoreCase))
        {
            return false;
        }

        var commandElements = commandAst.CommandElements;
        string? pendingParameter = null;
        for (var index = 1; index < commandElements.Count; index++)
        {
            var element = commandElements[index];
            if (pendingParameter is not null)
            {
                if (!TryGetLiteralValue(element, out var pendingValue))
                {
                    return false;
                }

                if (string.Equals(pendingParameter, "Name", StringComparison.OrdinalIgnoreCase))
                {
                    if (index != commandElements.Count - 1)
                    {
                        return false;
                    }

                    slot = NameSlot.FromElement(element, pendingValue);
                    return true;
                }

                if (string.Equals(pendingParameter, "IncludeFragments", StringComparison.OrdinalIgnoreCase))
                {
                    if (!TryParseBooleanLiteral(pendingValue, out var parsedIncludeFragments))
                    {
                        return false;
                    }

                    includeFragments = parsedIncludeFragments;
                    pendingParameter = null;
                    continue;
                }

                return false;
            }

            if (element is CommandParameterAst parameterAst)
            {
                if (string.Equals(parameterAst.ParameterName, "Name", StringComparison.OrdinalIgnoreCase))
                {
                    if (parameterAst.Argument is not null)
                    {
                        if (!TryGetLiteralValue(parameterAst.Argument, out var argumentValue))
                        {
                            return false;
                        }

                        if (index != commandElements.Count - 1)
                        {
                            return false;
                        }

                        slot = NameSlot.FromElement(parameterAst.Argument, argumentValue);
                        return true;
                    }

                    pendingParameter = "Name";
                    continue;
                }

                if (string.Equals(parameterAst.ParameterName, "IncludeFragments", StringComparison.OrdinalIgnoreCase))
                {
                    if (parameterAst.Argument is null)
                    {
                        includeFragments = true;
                        continue;
                    }

                    if (!TryGetLiteralValue(parameterAst.Argument, out var includeValue) ||
                        !TryParseBooleanLiteral(includeValue, out var parsedIncludeFragments))
                    {
                        return false;
                    }

                    includeFragments = parsedIncludeFragments;
                    continue;
                }

                return false;
            }

            if (!TryGetLiteralValue(element, out var positionalValue))
            {
                return false;
            }

            if (index != commandElements.Count - 1)
            {
                return false;
            }

            slot = NameSlot.FromElement(element, positionalValue);
            return true;
        }

        if (pendingParameter is not null)
        {
            if (!string.Equals(pendingParameter, "Name", StringComparison.OrdinalIgnoreCase))
            {
                return false;
            }

            slot = NameSlot.FromPendingSlot(inputAst.Extent.Text, inputAst.Extent.EndOffset);
            return true;
        }

        slot = NameSlot.FromPendingSlot(inputAst.Extent.Text, inputAst.Extent.EndOffset);
        return true;
    }

    private static bool TryGetLiteralValue(Ast ast, out string value)
    {
        if (ast is StringConstantExpressionAst stringLiteral)
        {
            value = stringLiteral.Value;
            return true;
        }

        value = string.Empty;
        return false;
    }

    private static bool TryParseBooleanLiteral(string value, out bool booleanValue)
    {
        switch (value.ToLowerInvariant())
        {
            case "true":
            case "$true":
                booleanValue = true;
                return true;
            case "false":
            case "$false":
                booleanValue = false;
                return true;
            default:
                booleanValue = false;
                return false;
        }
    }

    internal static string FormatLiteralArgument(string value)
    {
        var ast = Parser.ParseInput($"_ {value}", out _, out var errors);
        if (errors.Length == 0 &&
            ast.EndBlock.Statements.Count == 1 &&
            ast.EndBlock.Statements[0] is PipelineAst { PipelineElements.Count: 1 } pipeline &&
            pipeline.PipelineElements[0] is CommandAst { CommandElements.Count: 2, Redirections.Count: 0 } command &&
            command.CommandElements[1] is StringConstantExpressionAst { StringConstantType: StringConstantType.BareWord } literal &&
            string.Equals(literal.Value, value, StringComparison.Ordinal))
        {
            return value;
        }

        return $"'{CodeGeneration.EscapeSingleQuotedStringContent(value)}'";
    }

    private sealed class CacheEntry
    {
        public volatile string[]? ProfileNames;
        public int Refreshing;
        public long CacheTimeTicks = DateTime.MinValue.Ticks;
    }

    private readonly record struct NameSlot(int StartOffset, int EndOffset, string TypedValue, bool AppendLeadingSpace)
    {
        public static NameSlot FromElement(Ast element, string typedValue) =>
            new(element.Extent.StartOffset, element.Extent.EndOffset, typedValue, false);

        public static NameSlot FromPendingSlot(string input, int offset)
        {
            var appendLeadingSpace = input.Length > 0 && !char.IsWhiteSpace(input[^1]);
            return new NameSlot(offset, offset, string.Empty, appendLeadingSpace);
        }

        public string Apply(string input, string replacement)
        {
            var prefix = input[..StartOffset];
            if (AppendLeadingSpace)
            {
                prefix += " ";
            }

            var suffix = input[EndOffset..];
            return $"{prefix}{replacement}{suffix}";
        }
    }
}

public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new WindowsTerminalCommandPredictor();
        WindowsTerminalCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        WindowsTerminalCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, WindowsTerminalCommandPredictor.PredictorId);
    }
}
