using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Text.Json;

namespace DscResourcePredictor;

public sealed class DscResourceCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("578c9ac5-c4ff-4317-b66a-366c09abf073");

    private readonly record struct CommandMetadata(HashSet<string> TypeParameters, int TypePosition);

    private static readonly Dictionary<string, CommandMetadata> SupportedCommands = new(StringComparer.OrdinalIgnoreCase)
    {
        ["Find-DscResource"] = new(new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "Name", "Type" }, 0),
        ["Get-DscResourceState"] = new(new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "Resource", "Type" }, 0),
        ["Test-DscResourceState"] = new(new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "Resource", "Type" }, 0),
        ["Set-DscResourceState"] = new(new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "Resource", "Type" }, 0)
    };

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(60);
    private volatile string[] _cachedResourceTypes = [];
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    public Guid Id => PredictorId;
    public string Name => "DscResource";
    public string Description => "Suggests DSC resource type names for DSC wrapper commands";

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        var input = context.InputAst?.Extent.Text;
        if (string.IsNullOrWhiteSpace(input))
        {
            return default;
        }

        if (!TryResolveTypeSlot(context.InputAst, input, out var prefix, out var typedValue))
        {
            return default;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            RefreshCacheIfNeeded();
        }

        var resourceTypes = _cachedResourceTypes;
        if (resourceTypes.Length == 0)
        {
            return default;
        }

        var suggestions = new List<PredictiveSuggestion>();
        foreach (var resourceType in resourceTypes)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (typedValue.Length == 0 || resourceType.Contains(typedValue, StringComparison.OrdinalIgnoreCase))
            {
                suggestions.Add(new PredictiveSuggestion($"{prefix}{FormatLiteralArgument(resourceType)}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    internal void RefreshCacheIfNeeded()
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
                _cachedResourceTypes = DiscoverResourceTypes();
            }
            catch (Exception ex)
            {
                Debug.WriteLine($"DscResource predictor refresh failed: {ex}");
                _cachedResourceTypes = [];
            }
            finally
            {
                Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                Interlocked.Exchange(ref _refreshing, 0);
            }
        });
    }

    private static bool TryResolveTypeSlot(Ast? inputAst, string input, out string prefix, out string typedValue)
    {
        prefix = string.Empty;
        typedValue = string.Empty;

        if (inputAst is not ScriptBlockAst scriptBlockAst)
        {
            return false;
        }

        if (scriptBlockAst.EndBlock.Statements.Count != 1 ||
            scriptBlockAst.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipeline ||
            pipeline.PipelineElements[0] is not CommandAst commandAst ||
            commandAst.CommandElements.Count == 0 ||
            commandAst.CommandElements[0] is not StringConstantExpressionAst commandNameAst ||
            !SupportedCommands.TryGetValue(commandNameAst.Value, out var metadata))
        {
            return false;
        }

        var endsWithWhitespace = input.Length > 0 && char.IsWhiteSpace(input[^1]);
        var positionalIndex = 0;
        var typeBound = false;
        string? pendingParameter = null;
        var elements = commandAst.CommandElements;

        for (var index = 1; index < elements.Count; index++)
        {
            var element = elements[index];
            if (pendingParameter is not null)
            {
                if (element is CommandParameterAst)
                {
                    return false;
                }

                var pendingIsType = IsTypeParameterToken(pendingParameter, metadata.TypeParameters);
                if (pendingIsType)
                {
                    if (!TryGetLiteralValue(element, out typedValue))
                    {
                        return false;
                    }

                    typeBound = true;
                    if (index == elements.Count - 1 && !endsWithWhitespace)
                    {
                        prefix = input[..element.Extent.StartOffset];
                        return true;
                    }
                }

                pendingParameter = null;
                continue;
            }

            if (element is CommandParameterAst parameterAst)
            {
                if (index == elements.Count - 1 && !endsWithWhitespace)
                {
                    return false;
                }

                if (parameterAst.Argument is not null)
                {
                    if (IsTypeParameterToken(parameterAst.ParameterName, metadata.TypeParameters))
                    {
                        typeBound = true;
                    }
                    continue;
                }

                pendingParameter = parameterAst.ParameterName;
                continue;
            }

            var positionalIsType = positionalIndex == metadata.TypePosition;
            if (positionalIsType)
            {
                if (!TryGetLiteralValue(element, out typedValue))
                {
                    return false;
                }

                typeBound = true;
                if (index == elements.Count - 1 && !endsWithWhitespace)
                {
                    prefix = input[..element.Extent.StartOffset];
                    return true;
                }
            }

            positionalIndex++;
        }

        if (pendingParameter is not null)
        {
            if (!endsWithWhitespace || !IsTypeParameterToken(pendingParameter, metadata.TypeParameters))
            {
                return false;
            }
            prefix = input;
            typedValue = string.Empty;
            return true;
        }

        if (!typeBound && positionalIndex == metadata.TypePosition)
        {
            if (endsWithWhitespace)
            {
                prefix = input;
                typedValue = string.Empty;
                return true;
            }

            if (elements.Count == 1)
            {
                prefix = $"{input} ";
                typedValue = string.Empty;
                return true;
            }
        }

        return false;
    }

    private static bool IsTypeParameterToken(string token, HashSet<string> typeParameters)
    {
        if (string.IsNullOrWhiteSpace(token))
        {
            return false;
        }

        var matches = 0;
        foreach (var parameter in typeParameters)
        {
            if (parameter.StartsWith(token, StringComparison.OrdinalIgnoreCase))
            {
                matches++;
                if (matches > 1)
                {
                    return false;
                }
            }
        }

        return matches == 1;
    }

    private static bool TryGetLiteralValue(CommandElementAst element, out string value)
    {
        value = string.Empty;
        if (element is StringConstantExpressionAst literal &&
            literal.StringConstantType is StringConstantType.BareWord or StringConstantType.SingleQuoted or StringConstantType.DoubleQuoted)
        {
            value = literal.Value;
            return true;
        }

        return false;
    }

    private static string[] DiscoverResourceTypes()
    {
        var output = RunDscResourceList();
        return string.IsNullOrWhiteSpace(output)
            ? []
            : ParseResourceTypes(output);
    }

    private static string? RunDscResourceList()
    {
        try
        {
            var psi = new ProcessStartInfo("dsc", "resource list --output-format json")
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true
            };

            using var process = Process.Start(psi);
            if (process is null)
            {
                return null;
            }

            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();
            if (!process.WaitForExit(5000))
            {
                try
                {
                    process.Kill(entireProcessTree: true);
                }
                catch
                {
                }

                _ = Task.WaitAll([stdoutTask, stderrTask], 1000);
                return null;
            }

            if (!Task.WaitAll([stdoutTask, stderrTask], 1000))
            {
                return null;
            }

            if (process.ExitCode != 0)
            {
                return null;
            }

            return stdoutTask.Result;
        }
        catch
        {
            return null;
        }
    }

    internal static string[] ParseResourceTypes(string output)
    {
        if (string.IsNullOrWhiteSpace(output))
        {
            return [];
        }

        if (TryParseJsonDocument(output, out var parsed))
        {
            using (parsed)
            {
                return ExtractTypesFromJson(parsed.RootElement);
            }
        }

        var collector = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var rawLine in output.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries))
        {
            var line = rawLine.Trim();
            if (line.Length == 0)
            {
                continue;
            }

            if (!TryParseJsonDocument(line, out var lineDocument))
            {
                return [];
            }

            using (lineDocument)
            {
                AddTypesFromJson(lineDocument.RootElement, collector);
            }
        }

        return [.. collector.OrderBy(static value => value, StringComparer.OrdinalIgnoreCase)];
    }

    private static bool TryParseJsonDocument(string json, out JsonDocument document)
    {
        try
        {
            document = JsonDocument.Parse(json);
            return true;
        }
        catch
        {
            document = null!;
            return false;
        }
    }

    private static string[] ExtractTypesFromJson(JsonElement root)
    {
        var collector = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        AddTypesFromJson(root, collector);
        return [.. collector.OrderBy(static value => value, StringComparer.OrdinalIgnoreCase)];
    }

    private static void AddTypesFromJson(JsonElement element, HashSet<string> collector)
    {
        switch (element.ValueKind)
        {
            case JsonValueKind.Object:
                if (element.TryGetProperty("type", out var typeProperty) &&
                    typeProperty.ValueKind == JsonValueKind.String)
                {
                    var typeName = typeProperty.GetString();
                    if (!string.IsNullOrWhiteSpace(typeName))
                    {
                        collector.Add(typeName);
                    }
                }

                if (element.TryGetProperty("results", out var resultsProperty))
                {
                    AddTypesFromJson(resultsProperty, collector);
                }

                break;

            case JsonValueKind.Array:
                foreach (var item in element.EnumerateArray())
                {
                    AddTypesFromJson(item, collector);
                }

                break;
        }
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
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, new DscResourceCommandPredictor());
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, DscResourceCommandPredictor.PredictorId);
    }
}
