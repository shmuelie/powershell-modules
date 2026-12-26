using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;

namespace WindowsCliPredictor;

public sealed class WindowsCliCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("9a4c6e12-5d83-4b29-8f1a-2e7b3c90d41e");

    private static readonly WslLocalDiscovery SharedWslDiscovery = new();
    private static readonly WindowsTerminalLocalDiscovery SharedTerminalDiscovery = new();
    private static readonly WindowsServiceDiscovery SharedServiceDiscovery = new();
    private static readonly WindowsProcessDiscovery SharedProcessDiscovery = new();
    private static readonly ScheduledTasksLocalDiscovery SharedTasksDiscovery = new();
    private static readonly NetworkInterfaceLocalDiscovery SharedInterfaceDiscovery = new();
    private static readonly Dictionary<string, ICliCommandHandler> HandlersByCommand = CreateHandlers();

    internal static WindowsCliCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "WindowsCli";
    public string Description => "Suggests arguments and options for native Windows CLI tools (wsl, wt, sc.exe, net, taskkill, tasklist, reg, schtasks, netsh, robocopy, icacls, certutil, dism).";

    public static void InvalidateCache()
    {
        SharedWslDiscovery.Invalidate();
        SharedTerminalDiscovery.Invalidate();
        SharedServiceDiscovery.Invalidate();
        SharedProcessDiscovery.Invalidate();
        SharedTasksDiscovery.Invalidate();
        SharedInterfaceDiscovery.Invalidate();
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        if (!OperatingSystem.IsWindows())
        {
            return default;
        }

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
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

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
            new WslCommandHandler(SharedWslDiscovery),
            new WtCommandHandler(SharedTerminalDiscovery),
            new ScExeCommandHandler(SharedServiceDiscovery),
            new NetCommandHandler(SharedServiceDiscovery),
            new TaskkillCommandHandler(SharedProcessDiscovery),
            new TasklistCommandHandler(),
            new RegCommandHandler(),
            new SchtasksCommandHandler(SharedTasksDiscovery),
            new NetshCommandHandler(SharedInterfaceDiscovery),
            new RobocopyCommandHandler(),
            new IcaclsCommandHandler(),
            new CertutilCommandHandler(),
            new DismCommandHandler()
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
        var predictor = new WindowsCliCommandPredictor();
        WindowsCliCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        WindowsCliCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, WindowsCliCommandPredictor.PredictorId);
    }
}
