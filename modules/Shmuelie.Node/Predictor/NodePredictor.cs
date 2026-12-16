using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace NodePredictor;

internal enum PredictionSource
{
    None = 0,
    VersionOrAlias = 1,
    Alias = 2,
    NpmPackage = 3
}

internal sealed record CommandMetadata(
    string Name,
    string[] TargetParameters,
    string[] OtherValueParameters,
    string[] SwitchParameters,
    int? PositionalTargetIndex,
    bool SuppressWhenLatestSwitchIsPresent,
    PredictionSource PredictionSource);

internal readonly record struct CompletionContext(
    PredictionSource Source,
    string Prefix,
    string Partial,
    bool RequiresNvm,
    bool RequiresNpm);

public sealed class NodeCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("5e5e6f9c-d7f8-4de5-8fcb-09022ca95f69");
    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);
    private static readonly Regex NvmVersionPattern = new(@"^v?\d+\.\d+\.\d+$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly StringComparer IgnoreCase = StringComparer.OrdinalIgnoreCase;
    private static readonly CommandMetadata SetNodeVersionMetadata = new(
        Name: "Set-NodeVersion",
        TargetParameters: ["Version"],
        OtherValueParameters: ["Architecture"],
        SwitchParameters: ["Latest"],
        PositionalTargetIndex: 1,
        SuppressWhenLatestSwitchIsPresent: true,
        PredictionSource: PredictionSource.VersionOrAlias);
    private static readonly CommandMetadata UninstallNodeVersionMetadata = new(
        Name: "Uninstall-NodeVersion",
        TargetParameters: ["Version"],
        OtherValueParameters: [],
        SwitchParameters: [],
        PositionalTargetIndex: 1,
        SuppressWhenLatestSwitchIsPresent: false,
        PredictionSource: PredictionSource.VersionOrAlias);
    private static readonly CommandMetadata RemoveNodeAliasMetadata = new(
        Name: "Remove-NodeAlias",
        TargetParameters: ["Name"],
        OtherValueParameters: [],
        SwitchParameters: [],
        PositionalTargetIndex: null,
        SuppressWhenLatestSwitchIsPresent: false,
        PredictionSource: PredictionSource.Alias);
    private static readonly CommandMetadata UpdateNpmPackageMetadata = new(
        Name: "Update-NpmPackage",
        TargetParameters: ["Name"],
        OtherValueParameters: [],
        SwitchParameters: ["Global"],
        PositionalTargetIndex: 1,
        SuppressWhenLatestSwitchIsPresent: false,
        PredictionSource: PredictionSource.NpmPackage);
    private static readonly IReadOnlyDictionary<string, CommandMetadata> MetadataByCommandName = new Dictionary<string, CommandMetadata>(IgnoreCase)
    {
        [SetNodeVersionMetadata.Name] = SetNodeVersionMetadata,
        [UninstallNodeVersionMetadata.Name] = UninstallNodeVersionMetadata,
        [RemoveNodeAliasMetadata.Name] = RemoveNodeAliasMetadata,
        [UpdateNpmPackageMetadata.Name] = UpdateNpmPackageMetadata
    };

    private volatile string[] _versionAndAliasCandidates = [];
    private volatile string[] _aliasCandidates = [];
    private volatile string[] _npmPackageCandidates = [];
    private volatile bool _nvmAvailable;
    private volatile bool _npmAvailable;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static NodeCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "Node";
    public string Description => "Suggests Node versions, aliases, and npm package names.";

    public static void InvalidateCache()
    {
        if (Instance is { } instance)
        {
            Interlocked.Exchange(ref instance._cacheTimeTicks, DateTime.MinValue.Ticks);
        }
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        if (!TryResolveCompletionContext(context, out var completion))
        {
            return default;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            RefreshCache();
        }

        if ((completion.RequiresNvm && !_nvmAvailable) ||
            (completion.RequiresNpm && !_npmAvailable))
        {
            return default;
        }

        var candidates = completion.Source switch
        {
            PredictionSource.VersionOrAlias => _versionAndAliasCandidates,
            PredictionSource.Alias => _aliasCandidates,
            PredictionSource.NpmPackage => _npmPackageCandidates,
            _ => []
        };
        if (candidates.Length == 0)
        {
            return default;
        }

        var partial = completion.Partial;
        var suggestions = new List<PredictiveSuggestion>();
        foreach (var candidate in candidates)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (partial.Length == 0 || candidate.Contains(partial, StringComparison.OrdinalIgnoreCase))
            {
                suggestions.Add(new PredictiveSuggestion($"{completion.Prefix}{FormatLiteralArgument(candidate)}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private bool TryResolveCompletionContext(PredictionContext context, out CompletionContext completion)
    {
        completion = default;
        if (context.InputAst is null)
        {
            return false;
        }

        var input = context.InputAst.Extent.Text;
        if (string.IsNullOrWhiteSpace(input))
        {
            return false;
        }

        if (!TryGetCommandAst(context.InputAst, out var commandAst))
        {
            return false;
        }

        var commandName = commandAst.GetCommandName();
        if (string.IsNullOrWhiteSpace(commandName) || !MetadataByCommandName.TryGetValue(commandName, out var metadata))
        {
            return false;
        }

        if (!TryResolveValueSlot(input, context.InputAst.Extent.StartOffset, commandAst, metadata, out var prefix, out var partial))
        {
            return false;
        }

        completion = new CompletionContext(
            Source: metadata.PredictionSource,
            Prefix: prefix,
            Partial: partial,
            RequiresNvm: metadata.PredictionSource is PredictionSource.VersionOrAlias or PredictionSource.Alias,
            RequiresNpm: metadata.PredictionSource is PredictionSource.NpmPackage);
        return true;
    }

    private static bool TryGetCommandAst(Ast inputAst, out CommandAst commandAst)
    {
        commandAst = null!;
        if (inputAst is not ScriptBlockAst scriptBlockAst ||
            scriptBlockAst.EndBlock.Statements.Count != 1 ||
            scriptBlockAst.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipelineAst ||
            pipelineAst.PipelineElements[0] is not CommandAst { Redirections.Count: 0 } parsedCommand)
        {
            return false;
        }

        commandAst = parsedCommand;
        return true;
    }

    private static bool TryResolveValueSlot(
        string input,
        int inputStartOffset,
        CommandAst commandAst,
        CommandMetadata metadata,
        out string prefix,
        out string partial)
    {
        prefix = string.Empty;
        partial = string.Empty;
        if (commandAst.CommandElements.Count == 0)
        {
            return false;
        }

        var endsWithWhitespace = input.Length > 0 && char.IsWhiteSpace(input[^1]);
        var lastIndex = commandAst.CommandElements.Count - 1;
        var positionalIndex = 0;
        var targetAssigned = false;
        var latestSwitchSeen = false;
        string? pendingNamedSlot = null;
        var pendingTargetSlot = false;
        var partialStart = input.Length;

        for (var index = 1; index < commandAst.CommandElements.Count; index++)
        {
            var element = commandAst.CommandElements[index];
            var isTrailingElement = !endsWithWhitespace && index == lastIndex;

            if (element is CommandParameterAst parameterAst)
            {
                if (pendingNamedSlot is not null)
                {
                    return false;
                }

                var parameterName = parameterAst.ParameterName;
                if (string.IsNullOrWhiteSpace(parameterName))
                {
                    return false;
                }

                if (metadata.SuppressWhenLatestSwitchIsPresent &&
                    parameterName.Equals("Latest", StringComparison.OrdinalIgnoreCase))
                {
                    latestSwitchSeen = true;
                }

                var hasInlineArgument = parameterAst.Argument is not null;
                if (Contains(metadata.TargetParameters, parameterName))
                {
                    if (targetAssigned)
                    {
                        return false;
                    }

                    if (hasInlineArgument)
                    {
                        targetAssigned = true;
                        if (isTrailingElement)
                        {
                            return false;
                        }

                        continue;
                    }

                    if (isTrailingElement)
                    {
                        return false;
                    }

                    pendingNamedSlot = parameterName;
                    pendingTargetSlot = true;
                    continue;
                }

                if (Contains(metadata.OtherValueParameters, parameterName))
                {
                    if (hasInlineArgument)
                    {
                        if (isTrailingElement)
                        {
                            return false;
                        }

                        continue;
                    }

                    if (isTrailingElement)
                    {
                        return false;
                    }

                    pendingNamedSlot = parameterName;
                    pendingTargetSlot = false;
                    continue;
                }

                if (Contains(metadata.SwitchParameters, parameterName))
                {
                    if (isTrailingElement)
                    {
                        return false;
                    }

                    continue;
                }

                return false;
            }

            if (pendingNamedSlot is not null)
            {
                if (pendingTargetSlot)
                {
                    if (!TryGetLiteralArgumentValue(element, out partial))
                    {
                        return false;
                    }

                    targetAssigned = true;
                    if (isTrailingElement)
                    {
                        partialStart = element.Extent.StartOffset - inputStartOffset;
                    }
                }
                else if (isTrailingElement)
                {
                    return false;
                }

                pendingNamedSlot = null;
                pendingTargetSlot = false;
                continue;
            }

            positionalIndex++;
            var isTargetPositional = metadata.PositionalTargetIndex is not null && positionalIndex == metadata.PositionalTargetIndex.Value;
            if (isTargetPositional)
            {
                if (targetAssigned)
                {
                    return false;
                }

                if (!TryGetLiteralArgumentValue(element, out partial))
                {
                    return false;
                }

                targetAssigned = true;
                if (isTrailingElement)
                {
                    partialStart = element.Extent.StartOffset - inputStartOffset;
                }
            }
            else if (isTrailingElement)
            {
                return false;
            }
        }

        if (metadata.SuppressWhenLatestSwitchIsPresent && latestSwitchSeen)
        {
            return false;
        }

        if (pendingNamedSlot is not null)
        {
            if (!pendingTargetSlot || !endsWithWhitespace)
            {
                return false;
            }

            partial = string.Empty;
            partialStart = input.Length;
        }
        else if (!targetAssigned)
        {
            if (metadata.PositionalTargetIndex != 1 || !endsWithWhitespace)
            {
                return false;
            }

            partial = string.Empty;
            partialStart = input.Length;
        }
        else if (partialStart == input.Length)
        {
            return false;
        }

        if (partialStart < 0 || partialStart > input.Length)
        {
            return false;
        }

        prefix = input[..partialStart];
        return true;
    }

    private static bool Contains(string[] values, string candidate)
    {
        foreach (var value in values)
        {
            if (value.Equals(candidate, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
        }

        return false;
    }

    private static bool TryGetLiteralArgumentValue(CommandElementAst argument, out string value)
    {
        switch (argument)
        {
            case StringConstantExpressionAst stringLiteral:
                value = stringLiteral.Value;
                return true;
            case ConstantExpressionAst constant:
                value = constant.Extent.Text;
                return true;
            case ExpandableStringExpressionAst expandable when expandable.NestedExpressions.Count == 0:
                value = expandable.Value;
                return true;
            default:
                value = string.Empty;
                return false;
        }
    }

    private static string FormatLiteralArgument(string value)
    {
        if (value.StartsWith('@'))
        {
            return $"'{CodeGeneration.EscapeSingleQuotedStringContent(value)}'";
        }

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

    internal void RefreshCache()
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

        try
        {
            _ = Task.Run(() =>
            {
                try
                {
                    var snapshot = BuildCacheSnapshot();
                    _versionAndAliasCandidates = snapshot.VersionAndAliasCandidates;
                    _aliasCandidates = snapshot.AliasCandidates;
                    _npmPackageCandidates = snapshot.NpmPackageCandidates;
                    _nvmAvailable = snapshot.NvmAvailable;
                    _npmAvailable = snapshot.NpmAvailable;
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"NodePredictor refresh failed: {ex}");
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

    private static CacheSnapshot BuildCacheSnapshot()
    {
        var installedVersions = Array.Empty<string>();
        var aliases = Array.Empty<string>();
        var versionAndAliases = Array.Empty<string>();
        var npmPackages = Array.Empty<string>();
        var nvmAvailable = false;
        var npmAvailable = false;

        var nvmListOutput = RunCommand("nvm", "list");
        if (nvmListOutput is not null)
        {
            nvmAvailable = true;
            installedVersions = ParseNvmInstalledVersions(nvmListOutput);
            var nvmAliasOutput = RunCommand("nvm", "alias");
            aliases = nvmAliasOutput is null ? [] : ParseNvmAliases(nvmAliasOutput);
            versionAndAliases = MergeDistinct(installedVersions, aliases);
        }

        var npmListOutput = RunCommand("npm", "list --global --json --depth=0");
        if (npmListOutput is not null)
        {
            npmAvailable = true;
            npmPackages = ParseGlobalNpmPackages(npmListOutput);
        }

        return new CacheSnapshot(
            VersionAndAliasCandidates: versionAndAliases,
            AliasCandidates: aliases,
            NpmPackageCandidates: npmPackages,
            NvmAvailable: nvmAvailable,
            NpmAvailable: npmAvailable);
    }

    private static string[]? RunCommand(string command, string arguments)
    {
        try
        {
            var psi = new ProcessStartInfo(command, arguments)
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

            var outputTask = process.StandardOutput.ReadToEndAsync();
            var errorTask = process.StandardError.ReadToEndAsync();

            if (!process.WaitForExit(5000))
            {
                try
                {
                    process.Kill(entireProcessTree: true);
                }
                catch
                {
                }

                _ = Task.WaitAll([outputTask, errorTask], 5000);
                return null;
            }

            if (!Task.WaitAll([outputTask, errorTask], 5000) || process.ExitCode != 0)
            {
                return null;
            }

            var merged = outputTask.Result + Environment.NewLine + errorTask.Result;
            return merged.Split(["\r\n", "\n"], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        }
        catch
        {
            return null;
        }
    }

    private static string[] ParseNvmInstalledVersions(IReadOnlyCollection<string> lines)
    {
        var versions = new List<string>();
        foreach (var line in lines)
        {
            if (string.IsNullOrWhiteSpace(line))
            {
                continue;
            }

            var candidate = line.Trim().TrimStart('*').Trim();
            var metadataIndex = candidate.IndexOf('(');
            if (metadataIndex >= 0)
            {
                candidate = candidate[..metadataIndex].Trim();
            }

            if (NvmVersionPattern.IsMatch(candidate))
            {
                versions.Add(candidate.TrimStart('v'));
            }
        }

        return MergeDistinct(versions);
    }

    private static string[] ParseNvmAliases(IReadOnlyCollection<string> lines)
    {
        var aliases = new List<string>();
        foreach (var line in lines)
        {
            if (string.IsNullOrWhiteSpace(line))
            {
                continue;
            }

            var trimmed = line.Trim();
            var separatorIndex = trimmed.IndexOf(':');
            if (separatorIndex < 0)
            {
                separatorIndex = trimmed.IndexOf("->", StringComparison.Ordinal);
            }

            if (separatorIndex <= 0)
            {
                continue;
            }

            var alias = trimmed[..separatorIndex].Trim();
            if (alias.Length > 0)
            {
                aliases.Add(alias);
            }
        }

        return MergeDistinct(aliases);
    }

    private static string[] ParseGlobalNpmPackages(IReadOnlyCollection<string> lines)
    {
        var content = string.Join(Environment.NewLine, lines);
        var firstBrace = content.IndexOf('{');
        var lastBrace = content.LastIndexOf('}');
        if (firstBrace < 0 || lastBrace <= firstBrace)
        {
            return [];
        }

        var json = content[firstBrace..(lastBrace + 1)];
        using var document = JsonDocument.Parse(json);
        if (!document.RootElement.TryGetProperty("dependencies", out var dependencies) ||
            dependencies.ValueKind is not JsonValueKind.Object)
        {
            return [];
        }

        var packages = new List<string>();
        foreach (var property in dependencies.EnumerateObject())
        {
            if (!string.IsNullOrWhiteSpace(property.Name))
            {
                packages.Add(property.Name);
            }
        }

        return MergeDistinct(packages);
    }

    private static string[] MergeDistinct(IEnumerable<string> first, IEnumerable<string>? second = null)
    {
        var seen = new HashSet<string>(IgnoreCase);
        var merged = new List<string>();
        foreach (var value in first)
        {
            if (!string.IsNullOrWhiteSpace(value) && seen.Add(value))
            {
                merged.Add(value);
            }
        }

        if (second is not null)
        {
            foreach (var value in second)
            {
                if (!string.IsNullOrWhiteSpace(value) && seen.Add(value))
                {
                    merged.Add(value);
                }
            }
        }

        return [.. merged];
    }

    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }

    private readonly record struct CacheSnapshot(
        string[] VersionAndAliasCandidates,
        string[] AliasCandidates,
        string[] NpmPackageCandidates,
        bool NvmAvailable,
        bool NpmAvailable);
}

public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new NodeCommandPredictor();
        NodeCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo module)
    {
        NodeCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, NodeCommandPredictor.PredictorId);
    }
}
