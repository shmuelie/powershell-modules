using System.Management.Automation;

namespace WindowsCliPredictor;

internal sealed class WtCommandHandler : ICliCommandHandler
{
    private static readonly (string Name, string ToolTip)[] Subcommands =
    [
        ("new-tab", "Open a new tab"),
        ("nt", "Alias for new-tab"),
        ("split-pane", "Split the current pane"),
        ("sp", "Alias for split-pane"),
        ("focus-tab", "Move focus to a specific tab"),
        ("ft", "Alias for focus-tab"),
        ("move-focus", "Move focus to an adjacent pane"),
        ("mf", "Alias for move-focus"),
        ("move-pane", "Move the focused pane to another tab"),
        ("mp", "Alias for move-pane"),
        ("swap-pane", "Swap the focused pane with an adjacent pane"),
        ("focus-pane", "Move focus to a pane by index"),
        ("fp", "Alias for focus-pane")
    ];

    private static readonly HashSet<string> SubcommandNames =
        Subcommands.Select(s => s.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);

    private static readonly FlagSpec[] GlobalAndSubcommandFlags =
    [
        new("-p", "Profile name from Windows Terminal settings", true),
        new("--profile", "Profile name from Windows Terminal settings", true),
        new("-d", "Starting directory for the shell", true),
        new("--startingDirectory", "Starting directory for the shell", true),
        new("--title", "Tab title text", true),
        new("--tabColor", "Tab accent color (#RRGGBB)", true),
        new("--colorScheme", "Color scheme name from Windows Terminal settings", true),
        new("--suppressApplicationTitle", "Ignore application-requested title changes", false),
        new("-H", "Split pane horizontally", false),
        new("--horizontal", "Split pane horizontally", false),
        new("-V", "Split pane vertically", false),
        new("--vertical", "Split pane vertically", false),
        new("-D", "Duplicate the focused pane profile", false),
        new("--duplicate", "Duplicate the focused pane profile", false),
        new("-s", "Size fraction for the new pane (0.01-0.99)", true),
        new("--size", "Size fraction for the new pane or window size", true),
        new("-t", "Target tab or pane index", true),
        new("--target", "Target tab or pane index", true),
        new("--direction", "Direction for move-focus / swap-pane", true),
        new("-w", "Window target (0, last, new, or named window)", true),
        new("--window", "Window target (0, last, new, or named window)", true),
        new("-M", "Launch window maximized", false),
        new("--maximized", "Launch window maximized", false),
        new("-F", "Launch window fullscreen", false),
        new("--fullscreen", "Launch window fullscreen", false),
        new("-f", "Launch window in focus mode", false),
        new("--focus", "Launch window in focus mode", false),
        new("--pos", "Initial window position (X,Y)", true),
        new("--savedLayout", "Launch with a saved layout", true)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        GlobalAndSubcommandFlags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private static readonly string[] WindowTargets = ["0", "last", "new"];
    private static readonly string[] Directions = ["left", "right", "up", "down", "first", "previous", "nextInOrder", "previousInOrder"];

    private readonly WindowsTerminalLocalDiscovery _discovery;

    public WtCommandHandler(WindowsTerminalLocalDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["wt", "wt.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        // Only inspect tokens in the current segment after the last `;` / `\;` wt command separator.
        var segmentStart = 0;
        for (var i = 0; i < context.PrecedingTokens.Count; i++)
        {
            var raw = context.PrecedingTokens[i].Value;
            if (raw is ";" or "\\;")
            {
                segmentStart = i + 1;
            }
        }

        string? pendingOption = null;
        string? subcommand = null;
        for (var i = segmentStart; i < context.PrecedingTokens.Count; i++)
        {
            var token = context.PrecedingTokens[i];
            if (pendingOption is not null)
            {
                pendingOption = null;
                continue;
            }

            if (subcommand is null && !token.IsParameter && SubcommandNames.Contains(token.Value))
            {
                subcommand = token.Value;
                continue;
            }

            if (FlagsByName.TryGetValue(token.Value, out var flagSpec) && flagSpec.TakesValue)
            {
                pendingOption = flagSpec.Name;
            }
        }

        if (pendingOption is not null)
        {
            if (string.Equals(pendingOption, "-p", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingOption, "--profile", StringComparison.OrdinalIgnoreCase))
            {
                var snapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
                return CliFormatting.FilterAndRank(snapshot.ProfileNames, p => p, context.ActiveToken, allowSubstring: true)
                    .Select(p => new CliCandidate(p, p, "Windows Terminal profile"))
                    .ToList();
            }

            if (string.Equals(pendingOption, "--colorScheme", StringComparison.OrdinalIgnoreCase))
            {
                var snapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
                return CliFormatting.FilterAndRank(snapshot.ColorSchemes, s => s, context.ActiveToken, allowSubstring: true)
                    .Select(s => new CliCandidate(s, s, "Windows Terminal color scheme"))
                    .ToList();
            }

            if (string.Equals(pendingOption, "-w", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingOption, "--window", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(WindowTargets, w => w, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(w => new CliCandidate(w, w, "Windows Terminal window target"))
                    .ToList();
            }

            if (string.Equals(pendingOption, "--direction", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(Directions, d => d, context.ActiveToken, allowSubstring: true)
                    .Select(d => new CliCandidate(d, d, "Pane direction"))
                    .ToList();
            }

            if (string.Equals(pendingOption, "-d", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingOption, "--startingDirectory", StringComparison.OrdinalIgnoreCase))
            {
                return context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory, directoriesOnly: true)
                    : [];
            }

            return [];
        }

        if (context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return CliFormatting.CompleteFlags(GlobalAndSubcommandFlags, context.ActiveToken, context.IsTabCompletion);
        }

        if (subcommand is null)
        {
            var matchedSubcommands = CliFormatting.FilterAndRank(
                Subcommands,
                s => s.Name,
                context.ActiveToken,
                allowSubstring: true);

            return matchedSubcommands.Select(s => new CliCandidate(
                CompletionText: s.Name,
                ListItemText: s.Name,
                ToolTip: s.ToolTip,
                ResultType: CompletionResultType.Command,
                AlreadyFormatted: true)).ToList();
        }

        // For move-focus / swap-pane, direction can also be passed positionally.
        if (string.Equals(subcommand, "move-focus", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(subcommand, "mf", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(subcommand, "swap-pane", StringComparison.OrdinalIgnoreCase))
        {
            return CliFormatting.FilterAndRank(Directions, d => d, context.ActiveToken, allowSubstring: true)
                .Select(d => new CliCandidate(d, d, "Pane direction"))
                .ToList();
        }

        return [];
    }
}
