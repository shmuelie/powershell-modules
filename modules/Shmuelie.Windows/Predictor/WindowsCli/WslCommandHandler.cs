using System.Management.Automation;

namespace WindowsCliPredictor;

internal sealed class WslCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] AllFlags =
    [
        new("-d", "Run the specified distribution", true),
        new("--distribution", "Run the specified distribution", true),
        new("--distribution-id", "Run the specified distribution by GUID", true),
        new("-u", "Run as the specified user", true),
        new("--user", "Run as the specified user", true),
        new("--cd", "Set the working directory", true),
        new("-e", "Execute the specified command without the default Linux shell", true),
        new("--exec", "Execute the specified command without the default Linux shell", true),
        new("--shell-type", "Execute command with standard, login, or none shell", true),
        new("--system", "Launch a shell for the system distribution", false),
        new("-l", "List distributions", false),
        new("--list", "List distributions", false),
        new("-v", "Show detailed information about all distributions", false),
        new("--verbose", "Show detailed information about all distributions", false),
        new("--all", "List all distributions, including installing/uninstalling", false),
        new("--running", "List only currently running distributions", false),
        new("-q", "Only show distribution names", false),
        new("--quiet", "Only show distribution names", false),
        new("-o", "List available distributions for installation", false),
        new("--online", "List available distributions for installation", false),
        new("--install", "Install WSL or a specific distribution", false),
        new("--uninstall", "Uninstall WSL from this machine", false),
        new("--unregister", "Unregister the distribution and delete the root filesystem", true),
        new("-t", "Terminate the specified distribution", true),
        new("--terminate", "Terminate the specified distribution", true),
        new("--shutdown", "Immediately terminate all running distributions and WSL 2 VM", false),
        new("-s", "Set the distribution as the default", true),
        new("--set-default", "Set the distribution as the default", true),
        new("--set-version", "Change the WSL version of the specified distribution", true),
        new("--set-default-version", "Change the default install version for new distributions", true),
        new("--export", "Export the distribution to a tar or VHD file", true),
        new("--import", "Import a tar or VHD file as a new distribution", true),
        new("--import-in-place", "Import an existing .vhdx file as a new distribution", true),
        new("--mount", "Attach and mount a physical or virtual disk", true),
        new("--unmount", "Unmount and detach a disk from all WSL 2 distributions", false),
        new("--status", "Show the status of Windows Subsystem for Linux", false),
        new("--update", "Update Windows Subsystem for Linux", false),
        new("--version", "Display version information", false),
        new("--manage", "Change distribution-specific options", true),
        new("--vhd", "Specify that the export/import file is a VHD", false),
        new("--vhd-size", "Specify the size of the VHD", true),
        new("--help", "Display usage information", false)
    ];

    private static readonly FlagSpec[] ListSubFlags =
    [
        new("--verbose", "Show detailed information about all distributions", false),
        new("-v", "Show detailed information about all distributions", false),
        new("--all", "List all distributions", false),
        new("--running", "List only currently running distributions", false),
        new("--quiet", "Only show distribution names", false),
        new("-q", "Only show distribution names", false),
        new("--online", "List available distributions for installation", false),
        new("-o", "List available distributions for installation", false)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        AllFlags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private static readonly HashSet<string> DistroFlags = new(StringComparer.OrdinalIgnoreCase)
    {
        "-d", "--distribution",
        "-t", "--terminate",
        "-s", "--set-default",
        "--export", "--unregister", "--set-version", "--manage"
    };

    private static readonly string[] ShellTypes = ["standard", "login", "none"];
    private static readonly string[] WslVersions = ["2", "1"];

    private readonly WslLocalDiscovery _discovery;

    public WslCommandHandler(WslLocalDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["wsl", "wsl.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        string? pendingOption = null;
        var isListMode = false;

        foreach (var token in context.PrecedingTokens)
        {
            if (pendingOption is not null)
            {
                // After -e/--exec <command>, all remaining arguments belong to the Linux command; fail closed.
                if (string.Equals(pendingOption, "-e", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(pendingOption, "--exec", StringComparison.OrdinalIgnoreCase))
                {
                    return [];
                }

                pendingOption = null;
                continue;
            }

            // Stop completing WSL options after the `--` command pass-through separator.
            if (!token.IsQuoted && string.Equals(token.Value, "--", StringComparison.Ordinal))
            {
                return [];
            }

            if (string.Equals(token.Value, "-l", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(token.Value, "--list", StringComparison.OrdinalIgnoreCase))
            {
                isListMode = true;
                continue;
            }

            if (FlagsByName.TryGetValue(token.Value, out var flagSpec) && flagSpec.TakesValue)
            {
                pendingOption = flagSpec.Name;
            }
        }

        if (pendingOption is not null)
        {
            if (DistroFlags.Contains(pendingOption))
            {
                var distros = _discovery.GetDistributions(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
                return CliFormatting.FilterAndRank(distros, d => d, context.ActiveToken, allowSubstring: true)
                    .Select(d => new CliCandidate(d, d, "WSL distribution"))
                    .ToList();
            }

            if (string.Equals(pendingOption, "--shell-type", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(ShellTypes, s => s, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(s => new CliCandidate(s, s, "WSL shell type"))
                    .ToList();
            }

            if (string.Equals(pendingOption, "--set-default-version", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(WslVersions, v => v, context.ActiveToken, allowSubstring: false)
                    .Select(v => new CliCandidate(v, v, "WSL version"))
                    .ToList();
            }

            if (string.Equals(pendingOption, "--cd", StringComparison.OrdinalIgnoreCase))
            {
                var results = new List<CliCandidate>();
                if (string.IsNullOrEmpty(context.ActiveToken) ||
                    "~".StartsWith(context.ActiveToken, StringComparison.OrdinalIgnoreCase))
                {
                    results.Add(new CliCandidate("~", "~", "Linux home directory", CompletionResultType.ProviderContainer));
                }

                if (context.IsTabCompletion)
                {
                    results.AddRange(CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory, directoriesOnly: true));
                }

                return results;
            }

            return [];
        }

        if (isListMode)
        {
            return CliFormatting.CompleteFlags(ListSubFlags, context.ActiveToken, context.IsTabCompletion);
        }

        if (string.IsNullOrEmpty(context.ActiveToken) || context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return CliFormatting.CompleteFlags(AllFlags, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}
