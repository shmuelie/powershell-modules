using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;

namespace UtilitiesCliPredictor;

public sealed class UtilitiesCliCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("3f7a2c91-8b4e-4d61-a21f-6e9c4b0d1f58");

    private static readonly SshLocalDiscovery SharedSshDiscovery = new();
    private static readonly Dictionary<string, ICliCommandHandler> HandlersByCommand = CreateHandlers();

    internal static UtilitiesCliCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "UtilitiesCli";
    public string Description => "Suggests arguments and options for cross-platform native CLI tools (OpenSSH, tar, curl).";

    public static void InvalidateCache() => SharedSshDiscovery.Invalidate();

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        var input = context.InputAst?.Extent.Text;
        if (!CliAstParser.TryParsePrediction(context.InputAst, input, currentDirectory: null, out var parsed))
        {
            return default;
        }

        if (!HandlersByCommand.TryGetValue(parsed.CommandName, out var handler))
        {
            return default;
        }

        var candidates = handler.GetCandidates(parsed, cancellationToken);
        if (candidates.Count == 0)
        {
            return default;
        }

        var suggestions = new List<PredictiveSuggestion>(candidates.Count);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var candidate in candidates)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            var formatted = candidate.AlreadyFormatted
                ? candidate.CompletionText
                : CliFormatting.FormatLiteralArgument(candidate.CompletionText);
            var suggestionLine = parsed.Prefix + formatted;
            if (seen.Add(suggestionLine))
            {
                suggestions.Add(new PredictiveSuggestion(suggestionLine, candidate.ToolTip));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    public static IReadOnlyList<CompletionResult> CompleteNativeCommand(
        string? commandName,
        string? wordToComplete,
        CommandAst? commandAst,
        int cursorPosition,
        string? currentDirectory = null)
    {
        if (!CliAstParser.TryParseTabCompletion(
                commandName,
                wordToComplete,
                commandAst,
                cursorPosition,
                currentDirectory,
                out var parsed))
        {
            return [];
        }

        if (!HandlersByCommand.TryGetValue(parsed.CommandName, out var handler))
        {
            return [];
        }

        var candidates = handler.GetCandidates(parsed, CancellationToken.None);
        if (candidates.Count == 0)
        {
            return [];
        }

        var results = new List<CompletionResult>(candidates.Count);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var candidate in candidates)
        {
            var formatted = candidate.AlreadyFormatted
                ? candidate.CompletionText
                : CliFormatting.FormatLiteralArgument(candidate.CompletionText);
            if (!seen.Add(formatted))
            {
                continue;
            }

            var listText = string.IsNullOrEmpty(candidate.ListItemText) ? candidate.CompletionText : candidate.ListItemText;
            var toolTip = string.IsNullOrEmpty(candidate.ToolTip) ? listText : candidate.ToolTip;
            results.Add(new CompletionResult(formatted, listText, candidate.ResultType, toolTip));
        }

        return results;
    }

    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }

    private static Dictionary<string, ICliCommandHandler> CreateHandlers()
    {
        ICliCommandHandler[] handlers =
        [
            new SshCommandHandler(SharedSshDiscovery),
            new ScpCommandHandler(SharedSshDiscovery),
            new SftpCommandHandler(SharedSshDiscovery),
            new SshAddCommandHandler(SharedSshDiscovery),
            new SshKeygenCommandHandler(SharedSshDiscovery),
            new TarCommandHandler(),
            new CurlCommandHandler()
        ];

        var map = new Dictionary<string, ICliCommandHandler>(StringComparer.OrdinalIgnoreCase);
        foreach (var handler in handlers)
        {
            foreach (var commandName in handler.CommandNames)
            {
                map[commandName] = handler;
            }
        }

        return map;
    }
}

public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new UtilitiesCliCommandPredictor();
        UtilitiesCliCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        UtilitiesCliCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, UtilitiesCliCommandPredictor.PredictorId);
    }
}
