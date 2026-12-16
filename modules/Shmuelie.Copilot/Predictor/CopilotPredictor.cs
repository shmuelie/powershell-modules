using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace CopilotPredictor;

public sealed class CopilotCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("8e8d0d5f-3f5b-4ee7-8fa4-b3bc65857f52");

    private static readonly string[] KnownModels =
    [
        "auto",
        "claude-sonnet-4.6", "claude-sonnet-4.5", "claude-haiku-4.5",
        "claude-opus-4.7", "claude-opus-4.7-1m", "claude-opus-4.6", "claude-opus-4.5", "claude-sonnet-4",
        "gpt-5.5", "gpt-5.4", "gpt-5.3-codex", "gpt-5.2-codex", "gpt-5.2",
        "gpt-5.4-mini", "gpt-5-mini", "gpt-4.1"
    ];

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);
    private static readonly string[] SessionIdCommands =
    [
        "Get-CopilotSession", "Select-CopilotSession", "Resume-CopilotSession", "Remove-CopilotSession",
        "Rename-CopilotSession", "Merge-CopilotSession", "Compress-CopilotSession", "Repair-CopilotSessionEvents"
    ];

    private static readonly string[] SessionResumeCommands = ["Start-Copilot", "Get-CopilotLaunchPlan"];
    private static readonly string[] PluginNameCommands = ["Update-CopilotPlugin", "Uninstall-CopilotPlugin"];
    private static readonly string[] MarketplaceNameCommands = ["Unregister-CopilotMarketplace", "Get-CopilotMarketplacePlugin"];

    private volatile MetadataSnapshot _cache = MetadataSnapshot.Empty;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static CopilotCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "Copilot";
    public string Description => "Suggests Copilot sessions, MCP servers, plugins, marketplaces, and models.";

    public static void InvalidateCache()
    {
        if (Instance is { } instance)
        {
            Interlocked.Exchange(ref instance._cacheTimeTicks, DateTime.MinValue.Ticks);
        }
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        var command = GetCommandAst(context.InputAst);
        if (command is null)
        {
            return default;
        }

        var commandName = command.GetCommandName();
        if (string.IsNullOrWhiteSpace(commandName))
        {
            return default;
        }

        var cursorOffset = context.CursorPosition.Offset;
        var slot = GetParameterSlot(command, commandName, cursorOffset);
        if (slot is null)
        {
            return default;
        }
        var parameterSlot = slot.Value;

        if (!TryResolveSlotKind(commandName, parameterSlot.ParameterName, out var slotKind))
        {
            return default;
        }

        var input = context.InputAst.Extent.Text;
        if (input is null || cursorOffset < 0 || cursorOffset > input.Length)
        {
            return default;
        }

        if (!TryCreateValueFragment(input, parameterSlot, cursorOffset, slotKind == SlotKind.McpServerList, out var fragment))
        {
            return default;
        }

        RefreshCacheIfNeeded();
        var snapshot = _cache;
        var suggestions = BuildSuggestions(snapshot, slotKind, fragment, input, cursorOffset, cancellationToken);
        return suggestions.Count > 0 ? new SuggestionPackage(suggestions) : default;
    }

    private static CommandAst? GetCommandAst(Ast inputAst)
    {
        if (inputAst is not ScriptBlockAst scriptBlock)
        {
            return null;
        }

        if (scriptBlock.EndBlock.Statements.Count != 1 ||
            scriptBlock.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipeline ||
            pipeline.PipelineElements[0] is not CommandAst command ||
            command.Redirections.Count != 0)
        {
            return null;
        }

        return command;
    }

    private static ParameterSlot? GetParameterSlot(CommandAst commandAst, string commandName, int cursorOffset)
    {
        var elements = commandAst.CommandElements;
        for (var i = 0; i < elements.Count; i++)
        {
            if (elements[i] is not CommandParameterAst parameter)
            {
                continue;
            }

            var valueStart = parameter.Extent.EndOffset;
            var valueEnd = commandAst.Extent.EndOffset;
            for (var j = i + 1; j < elements.Count; j++)
            {
                if (elements[j] is CommandParameterAst nextParameter)
                {
                    valueEnd = nextParameter.Extent.StartOffset;
                    break;
                }
            }

            if (cursorOffset < valueStart || cursorOffset > valueEnd)
            {
                continue;
            }

            if (valueStart == valueEnd || cursorOffset == valueStart)
            {
                return null;
            }

            return new ParameterSlot(commandName, parameter.ParameterName, valueStart, valueEnd);
        }

        return null;
    }

    private static bool TryCreateValueFragment(
        string input,
        ParameterSlot slot,
        int cursorOffset,
        bool allowList,
        out ValueFragment fragment)
    {
        fragment = default;

        if (slot.ValueStart >= slot.ValueEnd || slot.ValueStart >= cursorOffset)
        {
            return false;
        }
        if (cursorOffset < slot.ValueEnd)
        {
            var suffix = input.Substring(cursorOffset, slot.ValueEnd - cursorOffset);
            if (suffix.Any(static character => !char.IsWhiteSpace(character)))
            {
                return false;
            }
        }

        var rawBeforeCursor = input.Substring(slot.ValueStart, cursorOffset - slot.ValueStart);
        if (rawBeforeCursor.Length == 0)
        {
            return false;
        }

        var firstNonWhitespace = IndexOfFirstNonWhitespace(rawBeforeCursor);
        if (firstNonWhitespace < 0)
        {
            fragment = new ValueFragment(cursorOffset, string.Empty, string.Empty, []);
            return true;
        }

        if (!allowList && rawBeforeCursor.IndexOf(',') >= 0)
        {
            return false;
        }

        var existingValues = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var itemStart = firstNonWhitespace;
        if (allowList)
        {
            var listPortion = rawBeforeCursor.Substring(firstNonWhitespace);
            if (ContainsDisallowedExpressionChars(listPortion))
            {
                return false;
            }

            var lastComma = rawBeforeCursor.LastIndexOf(',');
            if (lastComma >= firstNonWhitespace)
            {
                var previous = rawBeforeCursor.Substring(firstNonWhitespace, lastComma - firstNonWhitespace);
                foreach (var token in previous.Split(',', StringSplitOptions.None))
                {
                    var trimmed = token.Trim();
                    if (trimmed.Length == 0 || !IsLiteralFragment(trimmed))
                    {
                        return false;
                    }

                    existingValues.Add(NormalizeLiteral(trimmed));
                }

                itemStart = lastComma + 1;
            }
        }

        while (itemStart < rawBeforeCursor.Length && char.IsWhiteSpace(rawBeforeCursor[itemStart]))
        {
            itemStart++;
        }

        var typedFragment = rawBeforeCursor.Substring(itemStart);
        if (typedFragment.Length > 0)
        {
            if (typedFragment.Contains(',') || !IsLiteralFragment(typedFragment))
            {
                return false;
            }
        }

        var replacementStart = slot.ValueStart + itemStart;
        var searchText = NormalizeLiteral(typedFragment);
        fragment = new ValueFragment(replacementStart, typedFragment, searchText, existingValues);
        return true;
    }

    private static bool IsLiteralFragment(string fragment)
    {
        if (fragment.Length == 0 || ContainsDisallowedExpressionChars(fragment))
        {
            return false;
        }

        var ast = Parser.ParseInput($"_ {fragment}", out _, out var errors);
        if (errors.Length != 0 ||
            ast.EndBlock.Statements.Count != 1 ||
            ast.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipeline ||
            pipeline.PipelineElements[0] is not CommandAst { CommandElements.Count: 2, Redirections.Count: 0 } command)
        {
            return false;
        }

        return command.CommandElements[1] is StringConstantExpressionAst
            or ExpandableStringExpressionAst
            or ConstantExpressionAst;
    }

    private static int IndexOfFirstNonWhitespace(string value)
    {
        for (var i = 0; i < value.Length; i++)
        {
            if (!char.IsWhiteSpace(value[i]))
            {
                return i;
            }
        }

        return -1;
    }

    private static bool ContainsDisallowedExpressionChars(string value)
        => value.IndexOfAny(['$', '(', ')', '{', '}', ';', '|', '&']) >= 0;

    private static string NormalizeLiteral(string value)
    {
        var trimmed = value.Trim();
        if (trimmed.Length == 0)
        {
            return string.Empty;
        }

        if (trimmed.Length >= 2 &&
            ((trimmed[0] == '\'' && trimmed[^1] == '\'') || (trimmed[0] == '"' && trimmed[^1] == '"')))
        {
            trimmed = trimmed[1..^1];
        }
        else if (trimmed[0] == '\'' || trimmed[0] == '"')
        {
            trimmed = trimmed[1..];
        }

        return trimmed;
    }

    private static string FormatLiteralArgument(string value)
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

    private static bool TryResolveSlotKind(string commandName, string parameterName, out SlotKind slotKind)
    {
        slotKind = SlotKind.None;

        if (parameterName.Equals("Id", StringComparison.OrdinalIgnoreCase) &&
            SessionIdCommands.Contains(commandName, StringComparer.OrdinalIgnoreCase))
        {
            slotKind = SlotKind.SessionId;
            return true;
        }

        if (SessionResumeCommands.Contains(commandName, StringComparer.OrdinalIgnoreCase))
        {
            if (parameterName.Equals("ResumeSession", StringComparison.OrdinalIgnoreCase))
            {
                slotKind = SlotKind.SessionId;
                return true;
            }

            if (parameterName.Equals("Model", StringComparison.OrdinalIgnoreCase))
            {
                slotKind = SlotKind.Model;
                return true;
            }

            if (parameterName.Equals("EnableMcpServer", StringComparison.OrdinalIgnoreCase) ||
                parameterName.Equals("DisableMcpServer", StringComparison.OrdinalIgnoreCase))
            {
                slotKind = SlotKind.McpServerList;
                return true;
            }
        }

        if (parameterName.Equals("Name", StringComparison.OrdinalIgnoreCase))
        {
            if (commandName.Equals("Unregister-CopilotMcpServer", StringComparison.OrdinalIgnoreCase))
            {
                slotKind = SlotKind.McpServerName;
                return true;
            }

            if (PluginNameCommands.Contains(commandName, StringComparer.OrdinalIgnoreCase))
            {
                slotKind = SlotKind.PluginName;
                return true;
            }

            if (MarketplaceNameCommands.Contains(commandName, StringComparer.OrdinalIgnoreCase))
            {
                slotKind = SlotKind.MarketplaceName;
                return true;
            }
        }

        return false;
    }

    private List<PredictiveSuggestion> BuildSuggestions(
        MetadataSnapshot snapshot,
        SlotKind slotKind,
        ValueFragment fragment,
        string input,
        int cursorOffset,
        CancellationToken cancellationToken)
    {
        var suggestions = new List<PredictiveSuggestion>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var search = fragment.SearchText;

        IEnumerable<(string value, string? tooltip)> candidates = slotKind switch
        {
            SlotKind.SessionId => GetSessionCandidates(snapshot, search),
            SlotKind.McpServerList or SlotKind.McpServerName => snapshot.McpServers.Select(name => (name, (string?)null)),
            SlotKind.PluginName => snapshot.Plugins.Select(name => (name, (string?)null)),
            SlotKind.MarketplaceName => snapshot.Marketplaces.Select(name => (name, (string?)null)),
            SlotKind.Model => snapshot.Models.Select(name => (name, (string?)null)),
            _ => []
        };

        foreach (var (value, tooltip) in candidates)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (slotKind != SlotKind.SessionId &&
                search.Length > 0 &&
                value.IndexOf(search, StringComparison.OrdinalIgnoreCase) < 0)
            {
                continue;
            }

            if (slotKind == SlotKind.McpServerList && fragment.ExistingValues.Contains(value))
            {
                continue;
            }

            if (!seen.Add(value))
            {
                continue;
            }

            var suggestionText =
                input[..fragment.ReplacementStart] +
                FormatLiteralArgument(value) +
                input[cursorOffset..];

            suggestions.Add(string.IsNullOrWhiteSpace(tooltip)
                ? new PredictiveSuggestion(suggestionText)
                : new PredictiveSuggestion(suggestionText, tooltip));
        }

        return suggestions;
    }

    private static IEnumerable<(string value, string? tooltip)> GetSessionCandidates(MetadataSnapshot snapshot, string search)
    {
        foreach (var session in snapshot.Sessions)
        {
            if (search.Length > 0 &&
                session.Id.IndexOf(search, StringComparison.OrdinalIgnoreCase) < 0 &&
                session.Summary.IndexOf(search, StringComparison.OrdinalIgnoreCase) < 0 &&
                session.Branch.IndexOf(search, StringComparison.OrdinalIgnoreCase) < 0)
            {
                continue;
            }

            var tooltip = session.Branch.Length > 0
                ? $"{session.Summary} [{session.Branch}]"
                : session.Summary;
            yield return (session.Id, tooltip);
        }
    }

    private void RefreshCacheIfNeeded()
    {
        var lastTicks = Interlocked.Read(ref _cacheTimeTicks);
        if (lastTicks != DateTime.MinValue.Ticks &&
            DateTime.UtcNow - new DateTime(lastTicks, DateTimeKind.Utc) <= CacheDuration)
        {
            return;
        }

        if (Interlocked.CompareExchange(ref _refreshing, 1, 0) != 0)
        {
            return;
        }

        try
        {
            _ = Task.Run(() =>
            {
                try
                {
                    _cache = LoadSnapshot();
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"CopilotPredictor refresh failed: {ex}");
                }
                finally
                {
                    Interlocked.Exchange(ref _refreshing, 0);
                }
            });
        }
        catch
        {
            Interlocked.Exchange(ref _refreshing, 0);
            throw;
        }
    }

    private static MetadataSnapshot LoadSnapshot()
    {
        var copilotDirectory = ResolveCopilotDirectory();
        var sessions = ReadSessions(Path.Combine(copilotDirectory, "session-state"));
        var mcpServers = ReadMcpServers(Path.Combine(copilotDirectory, "mcp-config.json"));
        var plugins = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var marketplaces = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var models = new HashSet<string>(KnownModels, StringComparer.OrdinalIgnoreCase);

        ReadConfig(Path.Combine(copilotDirectory, "config.json"), plugins, marketplaces, models);
        ReadSettings(Path.Combine(copilotDirectory, "settings.json"), marketplaces, models);

        return new MetadataSnapshot(
            sessions,
            mcpServers,
            plugins.OrderBy(static value => value, StringComparer.OrdinalIgnoreCase).ToArray(),
            marketplaces.OrderBy(static value => value, StringComparer.OrdinalIgnoreCase).ToArray(),
            models.OrderBy(static value => value, StringComparer.OrdinalIgnoreCase).ToArray());
    }

    private static string ResolveCopilotDirectory()
    {
        var home = Environment.GetEnvironmentVariable("COPILOT_HOME");
        if (string.IsNullOrWhiteSpace(home))
        {
            home = Environment.GetEnvironmentVariable("HOME");
        }

        if (string.IsNullOrWhiteSpace(home))
        {
            home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        }

        if (string.IsNullOrWhiteSpace(home))
        {
            return ".copilot";
        }

        return Path.Combine(home, ".copilot");
    }

    private static SessionCandidate[] ReadSessions(string sessionRoot)
    {
        if (!Directory.Exists(sessionRoot))
        {
            return [];
        }

        var sessions = new List<SessionCandidate>();
        foreach (var directory in Directory.EnumerateDirectories(sessionRoot))
        {
            try
            {
                var id = Path.GetFileName(directory);
                if (string.IsNullOrWhiteSpace(id))
                {
                    continue;
                }

                var workspacePath = Path.Combine(directory, "workspace.yaml");
                var summary = "(no summary)";
                var branch = string.Empty;
                if (File.Exists(workspacePath))
                {
                    var lines = File.ReadAllLines(workspacePath);
                    var name = ReadWorkspaceField(lines, "name");
                    var fallbackSummary = ReadWorkspaceField(lines, "summary");
                    branch = ReadWorkspaceField(lines, "branch") ?? string.Empty;
                    summary = string.IsNullOrWhiteSpace(name)
                        ? (string.IsNullOrWhiteSpace(fallbackSummary) ? "(no summary)" : fallbackSummary)
                        : name;
                }

                sessions.Add(new SessionCandidate(id, summary, branch));
            }
            catch
            {
            }
        }

        return sessions
            .OrderBy(static session => session.Summary, StringComparer.OrdinalIgnoreCase)
            .ThenBy(static session => session.Id, StringComparer.OrdinalIgnoreCase)
            .ToArray();
    }

    private static readonly Regex WorkspaceFieldRegexTemplate =
        new(@"^(?<indent>\s*)(?<field>FIELD)\s*:\s*(?<value>.*)$", RegexOptions.Compiled | RegexOptions.IgnoreCase);

    private static string? ReadWorkspaceField(string[] lines, string fieldName)
    {
        var pattern = new Regex(
            WorkspaceFieldRegexTemplate.ToString().Replace("FIELD", Regex.Escape(fieldName)),
            RegexOptions.Compiled | RegexOptions.IgnoreCase);

        for (var index = 0; index < lines.Length; index++)
        {
            var match = pattern.Match(lines[index]);
            if (!match.Success)
            {
                continue;
            }

            var value = match.Groups["value"].Value.TrimStart();
            if (value.StartsWith('|') || value.StartsWith('>'))
            {
                var indent = match.Groups["indent"].Value.Length;
                var block = new List<string>();
                for (var i = index + 1; i < lines.Length; i++)
                {
                    var line = lines[i];
                    if (line.Length == 0)
                    {
                        block.Add(string.Empty);
                        continue;
                    }

                    var lineIndent = 0;
                    while (lineIndent < line.Length && char.IsWhiteSpace(line[lineIndent]))
                    {
                        lineIndent++;
                    }

                    if (lineIndent <= indent)
                    {
                        break;
                    }

                    block.Add(line[lineIndent..].TrimEnd());
                    index = i;
                }

                return string.Join("\n", block).Trim();
            }

            return UnquoteYamlScalar(StripInlineComment(value).Trim());
        }

        return null;
    }

    private static string StripInlineComment(string value)
    {
        var singleQuoted = false;
        var doubleQuoted = false;
        for (var i = 0; i < value.Length; i++)
        {
            var character = value[i];
            if (character == '\'' && !doubleQuoted)
            {
                singleQuoted = !singleQuoted;
            }
            else if (character == '"' && !singleQuoted)
            {
                doubleQuoted = !doubleQuoted;
            }
            else if (character == '#' && !singleQuoted && !doubleQuoted)
            {
                return value[..i].TrimEnd();
            }
        }

        return value;
    }

    private static string UnquoteYamlScalar(string value)
    {
        if (value.Length >= 2 &&
            ((value[0] == '\'' && value[^1] == '\'') || (value[0] == '"' && value[^1] == '"')))
        {
            return value[1..^1];
        }

        return value;
    }

    private static string[] ReadMcpServers(string mcpConfigPath)
    {
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            using var document = ReadJsonDocument(mcpConfigPath);
            if (document?.RootElement.ValueKind != JsonValueKind.Object)
            {
                return [];
            }

            if (!document.RootElement.TryGetProperty("mcpServers", out var servers) ||
                servers.ValueKind != JsonValueKind.Object)
            {
                return [];
            }

            foreach (var property in servers.EnumerateObject())
            {
                if (!string.IsNullOrWhiteSpace(property.Name))
                {
                    names.Add(property.Name);
                }
            }
        }
        catch
        {
        }

        return names.OrderBy(static value => value, StringComparer.OrdinalIgnoreCase).ToArray();
    }

    private static void ReadConfig(
        string configPath,
        HashSet<string> plugins,
        HashSet<string> marketplaces,
        HashSet<string> models)
    {
        try
        {
            using var document = ReadJsonDocument(configPath);
            if (document?.RootElement.ValueKind != JsonValueKind.Object)
            {
                return;
            }

            if (document.RootElement.TryGetProperty("installedPlugins", out var installedPlugins) &&
                installedPlugins.ValueKind == JsonValueKind.Array)
            {
                foreach (var plugin in installedPlugins.EnumerateArray())
                {
                    if (plugin.ValueKind == JsonValueKind.String)
                    {
                        AddNonEmpty(plugins, plugin.GetString());
                        continue;
                    }

                    if (plugin.ValueKind != JsonValueKind.Object)
                    {
                        continue;
                    }

                    var name = plugin.TryGetProperty("name", out var nameElement) && nameElement.ValueKind == JsonValueKind.String
                        ? nameElement.GetString()
                        : null;
                    var marketplace = plugin.TryGetProperty("marketplace", out var marketplaceElement) && marketplaceElement.ValueKind == JsonValueKind.String
                        ? marketplaceElement.GetString()
                        : null;

                    AddNonEmpty(plugins, string.IsNullOrWhiteSpace(marketplace)
                        ? name
                        : $"{name}@{marketplace}");
                    AddNonEmpty(plugins, name);
                    AddNonEmpty(marketplaces, marketplace);
                }
            }

            if (document.RootElement.TryGetProperty("recentModelIds", out var recentModelIds) &&
                recentModelIds.ValueKind == JsonValueKind.Array)
            {
                foreach (var model in recentModelIds.EnumerateArray())
                {
                    if (model.ValueKind == JsonValueKind.String)
                    {
                        AddNonEmpty(models, model.GetString());
                    }
                }
            }
        }
        catch
        {
        }
    }

    private static void ReadSettings(
        string settingsPath,
        HashSet<string> marketplaces,
        HashSet<string> models)
    {
        try
        {
            using var document = ReadJsonDocument(settingsPath);
            if (document?.RootElement.ValueKind != JsonValueKind.Object)
            {
                return;
            }

            if (document.RootElement.TryGetProperty("model", out var modelProperty) &&
                modelProperty.ValueKind == JsonValueKind.String)
            {
                AddNonEmpty(models, modelProperty.GetString());
            }

            if (document.RootElement.TryGetProperty("recentModelIds", out var recentModels) &&
                recentModels.ValueKind == JsonValueKind.Array)
            {
                foreach (var model in recentModels.EnumerateArray())
                {
                    if (model.ValueKind == JsonValueKind.String)
                    {
                        AddNonEmpty(models, model.GetString());
                    }
                }
            }

            if (document.RootElement.TryGetProperty("extraKnownMarketplaces", out var knownMarketplaces))
            {
                if (knownMarketplaces.ValueKind == JsonValueKind.Array)
                {
                    foreach (var entry in knownMarketplaces.EnumerateArray())
                    {
                        if (entry.ValueKind == JsonValueKind.String)
                        {
                            AddNonEmpty(marketplaces, entry.GetString());
                        }
                    }
                }
                else if (knownMarketplaces.ValueKind == JsonValueKind.Object)
                {
                    foreach (var property in knownMarketplaces.EnumerateObject())
                    {
                        AddNonEmpty(marketplaces, property.Name);
                    }
                }
            }
        }
        catch
        {
        }
    }

    private static JsonDocument? ReadJsonDocument(string path)
    {
        if (!File.Exists(path))
        {
            return null;
        }

        var text = File.ReadAllText(path);
        if (string.IsNullOrWhiteSpace(text))
        {
            return null;
        }

        return JsonDocument.Parse(text);
    }

    private static void AddNonEmpty(HashSet<string> values, string? candidate)
    {
        if (!string.IsNullOrWhiteSpace(candidate))
        {
            values.Add(candidate);
        }
    }

    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }

    private readonly record struct ParameterSlot(string CommandName, string ParameterName, int ValueStart, int ValueEnd);
    private readonly record struct ValueFragment(int ReplacementStart, string TypedFragment, string SearchText, HashSet<string> ExistingValues);

    private enum SlotKind
    {
        None = 0,
        SessionId,
        McpServerList,
        McpServerName,
        PluginName,
        MarketplaceName,
        Model
    }

    private readonly record struct SessionCandidate(string Id, string Summary, string Branch);

    private sealed record MetadataSnapshot(
        SessionCandidate[] Sessions,
        string[] McpServers,
        string[] Plugins,
        string[] Marketplaces,
        string[] Models)
    {
        internal static readonly MetadataSnapshot Empty = new([], [], [], [], KnownModels);
    }
}

public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new CopilotCommandPredictor();
        CopilotCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        CopilotCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, CopilotCommandPredictor.PredictorId);
    }
}
