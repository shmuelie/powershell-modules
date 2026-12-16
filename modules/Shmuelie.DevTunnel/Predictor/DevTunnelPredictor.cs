using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Text.Json;

namespace DevTunnelPredictor;

public sealed class DevTunnelCommandPredictor : ICommandPredictor
{
    private sealed record CommandSpec(bool SupportsPositionalTunnelId, bool SupportsIdAlias);
    private readonly record struct SuggestionSlot(string Prefix, string Partial);

    internal static readonly Guid PredictorId = new("5e5ac5c3-2b41-4f4a-af0d-76dc7a6dd7be");

    private static readonly IReadOnlyDictionary<string, CommandSpec> CommandSpecs =
        new Dictionary<string, CommandSpec>(StringComparer.OrdinalIgnoreCase)
        {
            ["Start-DevTunnel"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: false),
            ["Connect-DevTunnel"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: false),
            ["Set-DevTunnel"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true),
            ["Remove-DevTunnel"] = new(SupportsPositionalTunnelId: false, SupportsIdAlias: true),
            ["Get-DevTunnel"] = new(SupportsPositionalTunnelId: false, SupportsIdAlias: true),
            ["Get-DevTunnelPort"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true),
            ["New-DevTunnelPort"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true),
            ["Set-DevTunnelPort"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true),
            ["Remove-DevTunnelPort"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true),
            ["Get-DevTunnelAccess"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true),
            ["Add-DevTunnelAccess"] = new(SupportsPositionalTunnelId: false, SupportsIdAlias: true),
            ["Remove-DevTunnelAccess"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true),
            ["Reset-DevTunnelAccess"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true),
            ["New-DevTunnelToken"] = new(SupportsPositionalTunnelId: true, SupportsIdAlias: true)
        };

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(120);
    private static readonly TimeSpan CommandTimeout = TimeSpan.FromSeconds(5);

    private volatile string[] _cachedTunnelIds = [];
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static DevTunnelCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "DevTunnel";
    public string Description => "Suggests tunnel IDs for DevTunnel commands.";

    public static void InvalidateCache()
    {
        if (Instance is { } instance)
        {
            Interlocked.Exchange(ref instance._cacheTimeTicks, DateTime.MinValue.Ticks);
        }
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        var input = context.InputAst?.Extent.Text;
        if (string.IsNullOrWhiteSpace(input))
        {
            return default;
        }

        if (!TryGetTunnelIdSlot(context.InputAst, input, out var slot))
        {
            return default;
        }

        if (slot.Partial.StartsWith("-", StringComparison.Ordinal))
        {
            return default;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            QueueCacheRefreshIfExpired();
        }

        var tunnelIds = _cachedTunnelIds;
        if (tunnelIds.Length == 0)
        {
            return default;
        }

        var suggestions = new List<PredictiveSuggestion>();
        foreach (var tunnelId in tunnelIds)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (slot.Partial.Length == 0 || tunnelId.Contains(slot.Partial, StringComparison.OrdinalIgnoreCase))
            {
                suggestions.Add(new PredictiveSuggestion($"{slot.Prefix}{FormatLiteralArgument(tunnelId)}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private void QueueCacheRefreshIfExpired()
    {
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
                _cachedTunnelIds = FetchTunnelIds();
                Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
            }
            catch
            {
                // Fail closed on network, auth, or parser failures.
            }
            finally
            {
                Interlocked.Exchange(ref _refreshing, 0);
            }
        });
    }

    private static string[] FetchTunnelIds()
    {
        var devTunnelPath = TryResolveDevTunnelPath();
        if (devTunnelPath is null)
        {
            return [];
        }

        try
        {
            var startInfo = new ProcessStartInfo(devTunnelPath)
            {
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                RedirectStandardInput = true,
                CreateNoWindow = true
            };
            startInfo.ArgumentList.Add("list");
            startInfo.ArgumentList.Add("--json");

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
                ? ParseTunnelIds(stdoutTask.Result)
                : [];
        }
        catch
        {
            return [];
        }
    }

    private static string? TryResolveDevTunnelPath()
    {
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

            if (OperatingSystem.IsWindows())
            {
                var candidate = Path.Combine(segment, "devtunnel.exe");
                if (File.Exists(candidate))
                {
                    return candidate;
                }

                continue;
            }

            var unixCandidate = Path.Combine(segment, "devtunnel");
            if (File.Exists(unixCandidate))
            {
                return unixCandidate;
            }
        }

        return null;
    }

    private static string[] ParseTunnelIds(string? json)
    {
        if (string.IsNullOrWhiteSpace(json))
        {
            return [];
        }

        try
        {
            using var document = JsonDocument.Parse(json);
            var ordered = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            CollectTunnelIds(document.RootElement, ordered, seen);
            return ordered.ToArray();
        }
        catch
        {
            return [];
        }
    }

    private static void CollectTunnelIds(JsonElement element, List<string> ordered, HashSet<string> seen)
    {
        switch (element.ValueKind)
        {
            case JsonValueKind.Array:
                foreach (var item in element.EnumerateArray())
                {
                    CollectTunnelIds(item, ordered, seen);
                }

                return;
            case JsonValueKind.Object:
            {
                if (TryGetPropertyIgnoreCase(element, "tunnelId", out var tunnelId) &&
                    tunnelId.ValueKind == JsonValueKind.String)
                {
                    var value = tunnelId.GetString();
                    if (!string.IsNullOrWhiteSpace(value) && seen.Add(value))
                    {
                        ordered.Add(value);
                    }
                }

                if (TryGetPropertyIgnoreCase(element, "tunnels", out var tunnels) && tunnels.ValueKind == JsonValueKind.Array)
                {
                    foreach (var item in tunnels.EnumerateArray())
                    {
                        CollectTunnelIds(item, ordered, seen);
                    }
                }

                if (TryGetPropertyIgnoreCase(element, "value", out var values) && values.ValueKind == JsonValueKind.Array)
                {
                    foreach (var item in values.EnumerateArray())
                    {
                        CollectTunnelIds(item, ordered, seen);
                    }
                }

                return;
            }
            default:
                return;
        }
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

    private static bool TryGetTunnelIdSlot(Ast? inputAst, string input, out SuggestionSlot slot)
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

        if (commandAst.CommandElements[0] is not StringConstantExpressionAst commandNameAst ||
            !CommandSpecs.TryGetValue(commandNameAst.Value, out var commandSpec))
        {
            return false;
        }

        return TryResolveSlot(commandAst, input, commandSpec, out slot);
    }

    private static bool TryResolveSlot(CommandAst commandAst, string input, CommandSpec commandSpec, out SuggestionSlot slot)
    {
        slot = default;
        var elements = commandAst.CommandElements;
        if (elements.Count == 1)
        {
            if (!commandSpec.SupportsPositionalTunnelId)
            {
                return false;
            }

            slot = InputEndsWithWhitespace(input)
                ? new SuggestionSlot(input, string.Empty)
                : new SuggestionSlot($"{input} ", string.Empty);
            return true;
        }

        var tunnelSpecifiedByName = false;
        for (var index = 1; index < elements.Count; index++)
        {
            var element = elements[index];
            if (element is CommandParameterAst parameterAst)
            {
                var isTunnelIdParameter = IsTunnelIdParameter(parameterAst.ParameterName, commandSpec);
                if (parameterAst.Argument is not null)
                {
                    if (isTunnelIdParameter)
                    {
                        tunnelSpecifiedByName = true;
                        if (index == elements.Count - 1 &&
                            parameterAst.Argument is StringConstantExpressionAst namedArgumentLiteral &&
                            TryCreateSlotForLiteral(namedArgumentLiteral, input, out slot))
                        {
                            return true;
                        }

                        return false;
                    }

                    continue;
                }

                if (index == elements.Count - 1)
                {
                    if (isTunnelIdParameter)
                    {
                        slot = InputEndsWithWhitespace(input) || HasOnlyTrailingWhitespace(input, element.Extent.EndOffset)
                            ? new SuggestionSlot(input, string.Empty)
                            : new SuggestionSlot($"{input} ", string.Empty);
                        return true;
                    }

                    return false;
                }

                var next = elements[index + 1];
                if (next is CommandParameterAst)
                {
                    if (isTunnelIdParameter)
                    {
                        return false;
                    }

                    continue;
                }

                if (isTunnelIdParameter)
                {
                    tunnelSpecifiedByName = true;
                    if (index + 1 == elements.Count - 1 &&
                        next is StringConstantExpressionAst nextArgumentLiteral &&
                        TryCreateSlotForLiteral(nextArgumentLiteral, input, out slot))
                    {
                        return true;
                    }

                    return false;
                }

                index++;
                continue;
            }

            if (tunnelSpecifiedByName || !commandSpec.SupportsPositionalTunnelId)
            {
                return false;
            }

            if (element is StringConstantExpressionAst positionalLiteral &&
                index == elements.Count - 1 &&
                TryCreateSlotForLiteral(positionalLiteral, input, out slot))
            {
                return true;
            }

            return false;
        }

        return false;
    }

    private static bool IsTunnelIdParameter(string parameterName, CommandSpec commandSpec)
    {
        if (string.Equals(parameterName, "TunnelId", StringComparison.OrdinalIgnoreCase))
        {
            return true;
        }

        return commandSpec.SupportsIdAlias &&
            string.Equals(parameterName, "Id", StringComparison.OrdinalIgnoreCase);
    }

    private static bool TryCreateSlotForLiteral(StringConstantExpressionAst literal, string input, out SuggestionSlot slot)
    {
        slot = default;
        var startOffset = literal.Extent.StartOffset;
        var endOffset = literal.Extent.EndOffset;
        if (startOffset < 0 || endOffset < startOffset || endOffset > input.Length)
        {
            return false;
        }

        slot = new SuggestionSlot(input[..startOffset], literal.Value);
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

    private static string FormatLiteralArgument(string argument)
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
        var predictor = new DevTunnelCommandPredictor();
        DevTunnelCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        DevTunnelCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, DevTunnelCommandPredictor.PredictorId);
    }
}
