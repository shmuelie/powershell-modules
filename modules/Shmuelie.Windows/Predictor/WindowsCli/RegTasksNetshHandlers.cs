using System.Management.Automation;
using System.Runtime.Versioning;
using Microsoft.Win32;

namespace WindowsCliPredictor;

internal sealed class RegCommandHandler : ICliCommandHandler
{
    private const int MaxRegistryEntries = 64;

    private static readonly (string Name, string ToolTip)[] Subcommands =
    [
        ("query", "List the next tier of subkeys and entries under a registry key"),
        ("add", "Add a new subkey or entry to the registry"),
        ("delete", "Delete a subkey or entries from the registry"),
        ("copy", "Copy a registry entry to a specified location"),
        ("save", "Save a copy of specified subkeys, entries, and values to a file"),
        ("restore", "Write saved subkeys and entries back to the registry"),
        ("load", "Write saved subkeys and entries into a different subkey in the registry"),
        ("unload", "Remove a section of the registry that was loaded using reg load"),
        ("compare", "Compare specified registry subkeys or entries"),
        ("export", "Copy specified subkeys, entries, and values into a .reg file"),
        ("import", "Copy the contents of a .reg file into the registry"),
        ("flags", "Query or set registry key flags")
    ];

    private static readonly HashSet<string> SubcommandNames =
        Subcommands.Select(s => s.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);

    private static readonly string[] RootHives =
    [
        @"HKLM\",
        @"HKCU\",
        @"HKCR\",
        @"HKU\",
        @"HKCC\"
    ];

    private static readonly string[] ValueTypes =
    [
        "REG_SZ", "REG_MULTI_SZ", "REG_EXPAND_SZ", "REG_DWORD", "REG_QWORD", "REG_BINARY", "REG_NONE"
    ];

    private static readonly FlagSpec[] CommonSwitches =
    [
        new("/v", "Specify the value name under the selected key", true),
        new("/ve", "Target the default (empty) value name", false),
        new("/t", "Specify the registry value type", true),
        new("/d", "Specify the data to assign to the value", true),
        new("/f", "Force overwrite or deletion without prompting", false),
        new("/s", "Query all subkeys and values recursively", false),
        new("/k", "Search in key names only", false),
        new("/c", "Case-sensitive search", false),
        new("/e", "Return exact matches only", false),
        new("/se", "Specify separator character in REG_MULTI_SZ data", true),
        new("/va", "Delete all values under this key", false),
        new("/y", "Force overwriting of existing file", false),
        new("/reg:32", "Access the 32-bit registry view", false),
        new("/reg:64", "Access the 64-bit registry view", false),
        new("/z", "Include verbose type information in query output", false),
        new("/oa", "Output all differences and matches (compare)", false),
        new("/od", "Output only differences (compare)", false),
        new("/os", "Output only matches (compare)", false),
        new("/on", "No output (compare)", false)
    ];

    private static readonly Dictionary<string, FlagSpec> SwitchesByName =
        CommonSwitches.ToDictionary(s => s.Name, StringComparer.OrdinalIgnoreCase);

    // Test overrides for deterministic unit testing without reading live registry hives.
    internal static Dictionary<string, string[]>? SubKeysOverride { get; set; }
    internal static Dictionary<string, string[]>? ValueNamesOverride { get; set; }

    public IReadOnlyList<string> CommandNames => ["reg", "reg.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        if (context.PrecedingTokens.Count == 0)
        {
            return CliFormatting.FilterAndRank(Subcommands, s => s.Name, context.ActiveToken, allowSubstring: true)
                .Select(s => new CliCandidate(s.Name, s.Name, s.ToolTip, CompletionResultType.Command, AlreadyFormatted: true))
                .ToList();
        }

        var subcommand = context.PrecedingTokens[0].Value;
        if (!SubcommandNames.Contains(subcommand))
        {
            return [];
        }

        // Fail closed for remote registry paths (\\machine\HKLM\...).
        if (context.ActiveToken.StartsWith(@"\\", StringComparison.Ordinal) ||
            context.PrecedingTokens.Skip(1).Any(t => t.Value.StartsWith(@"\\", StringComparison.Ordinal)))
        {
            return [];
        }

        if (string.Equals(subcommand, "import", StringComparison.OrdinalIgnoreCase))
        {
            return context.IsTabCompletion && context.PrecedingTokens.Count == 1
                ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory)
                : [];
        }

        if (context.PrecedingTokens.Count == 1)
        {
            return CompleteRegistryKeyPath(context.ActiveToken, context.IsTabCompletion);
        }

        string? pendingSwitch = null;
        var keyPath = context.PrecedingTokens[1].Value;
        for (var i = 2; i < context.PrecedingTokens.Count; i++)
        {
            var token = context.PrecedingTokens[i];
            if (pendingSwitch is not null)
            {
                pendingSwitch = null;
                continue;
            }

            if (SwitchesByName.TryGetValue(token.Value, out var spec) && spec.TakesValue)
            {
                pendingSwitch = spec.Name;
            }
        }

        if (pendingSwitch is not null)
        {
            // Never suggest or read registry value data (/d).
            if (string.Equals(pendingSwitch, "/d", StringComparison.OrdinalIgnoreCase))
            {
                return [];
            }

            if (string.Equals(pendingSwitch, "/t", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(ValueTypes, t => t, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(t => new CliCandidate(t, t, "Registry value type"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/v", StringComparison.OrdinalIgnoreCase))
            {
                var valueNames = GetValueNames(keyPath);
                return CliFormatting.FilterAndRank(valueNames, v => v, context.ActiveToken, allowSubstring: true)
                    .Select(v => new CliCandidate(v, v, $"Registry value under {keyPath}"))
                    .ToList();
            }

            return [];
        }

        if (context.ActiveToken.StartsWith("/", StringComparison.Ordinal) || context.IsTabCompletion)
        {
            return CliFormatting.CompleteFlags(CommonSwitches, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }

    private static IReadOnlyList<CliCandidate> CompleteRegistryKeyPath(string activeToken, bool isTabCompletion)
    {
        if (string.IsNullOrEmpty(activeToken) || !activeToken.Contains('\\'))
        {
            return CliFormatting.FilterAndRank(RootHives, h => h, activeToken, allowSubstring: !isTabCompletion)
                .Select(h => new CliCandidate(h, h, "Windows Registry root hive", CompletionResultType.ProviderContainer))
                .ToList();
        }

        var lastSlash = activeToken.LastIndexOf('\\');
        var parentKeyPath = activeToken[..lastSlash];
        var childPrefix = activeToken[(lastSlash + 1)..];
        var subKeys = GetSubKeyNames(parentKeyPath);
        if (subKeys.Length == 0)
        {
            return [];
        }

        var matched = CliFormatting.FilterAndRank(subKeys, k => k, childPrefix, allowSubstring: !isTabCompletion);
        return matched.Select(k =>
        {
            var full = $@"{parentKeyPath}\{k}";
            return new CliCandidate(full, k, full, CompletionResultType.ProviderContainer);
        }).ToList();
    }

    private static string[] GetSubKeyNames(string keyPath)
    {
        var overrides = SubKeysOverride;
        if (overrides is not null)
        {
            return overrides.TryGetValue(keyPath, out var names) ? names : [];
        }

        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        return ReadLiveSubKeyNames(keyPath);
    }

    private static string[] GetValueNames(string keyPath)
    {
        var overrides = ValueNamesOverride;
        if (overrides is not null)
        {
            return overrides.TryGetValue(keyPath, out var names) ? names : [];
        }

        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        return ReadLiveValueNames(keyPath);
    }

    [SupportedOSPlatform("windows")]
    private static string[] ReadLiveSubKeyNames(string keyPath)
    {
        if (!TrySplitHive(keyPath, out var hive, out var subPath))
        {
            return [];
        }

        try
        {
            if (string.IsNullOrEmpty(subPath))
            {
                return hive.GetSubKeyNames().Take(MaxRegistryEntries).OrderBy(n => n, StringComparer.OrdinalIgnoreCase).ToArray();
            }

            using var subKey = hive.OpenSubKey(subPath, writable: false);
            return subKey is null
                ? []
                : subKey.GetSubKeyNames().Take(MaxRegistryEntries).OrderBy(n => n, StringComparer.OrdinalIgnoreCase).ToArray();
        }
        catch
        {
            return [];
        }
    }

    [SupportedOSPlatform("windows")]
    private static string[] ReadLiveValueNames(string keyPath)
    {
        if (!TrySplitHive(keyPath, out var hive, out var subPath) || string.IsNullOrEmpty(subPath))
        {
            return [];
        }

        try
        {
            using var subKey = hive.OpenSubKey(subPath, writable: false);
            return subKey is null
                ? []
                : subKey.GetValueNames()
                    .Where(n => !string.IsNullOrEmpty(n))
                    .Take(MaxRegistryEntries)
                    .OrderBy(n => n, StringComparer.OrdinalIgnoreCase)
                    .ToArray();
        }
        catch
        {
            return [];
        }
    }

    [SupportedOSPlatform("windows")]
    private static bool TrySplitHive(string keyPath, out RegistryKey hive, out string subPath)
    {
        hive = null!;
        subPath = string.Empty;

        var trimmed = keyPath.TrimEnd('\\');
        var slashIndex = trimmed.IndexOf('\\');
        var hiveName = slashIndex >= 0 ? trimmed[..slashIndex] : trimmed;
        subPath = slashIndex >= 0 ? trimmed[(slashIndex + 1)..] : string.Empty;

        hive = hiveName.ToUpperInvariant() switch
        {
            "HKLM" or "HKEY_LOCAL_MACHINE" => Registry.LocalMachine,
            "HKCU" or "HKEY_CURRENT_USER" => Registry.CurrentUser,
            "HKCR" or "HKEY_CLASSES_ROOT" => Registry.ClassesRoot,
            "HKU" or "HKEY_USERS" => Registry.Users,
            "HKCC" or "HKEY_CURRENT_CONFIG" => Registry.CurrentConfig,
            _ => null!
        };

        return hive is not null;
    }
}

internal sealed class SchtasksCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Verbs =
    [
        new("/Query", "Display all scheduled tasks", false),
        new("/Run", "Run a scheduled task on demand", false),
        new("/End", "Stop a currently running scheduled task", false),
        new("/Create", "Create a new scheduled task", false),
        new("/Delete", "Delete a scheduled task", false),
        new("/Change", "Change properties of a scheduled task", false),
        new("/ShowSid", "Show the security identifier corresponding to a scheduled task name", false)
    ];

    private static readonly HashSet<string> VerbNames =
        Verbs.Select(v => v.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);

    private static readonly FlagSpec[] CommonSwitches =
    [
        new("/TN", "Specify the scheduled task name/path", true),
        new("/FO", "Output format (TABLE, LIST, CSV)", true),
        new("/NH", "Omit column header in TABLE or CSV output", false),
        new("/V", "Display verbose task output", false),
        new("/XML", "Display or import task definition in XML format", false),
        new("/F", "Force creation or deletion without confirmation", false),
        new("/TR", "Specify the path and arguments of the program to run", true),
        new("/SC", "Specify schedule frequency", true),
        new("/MO", "Refine the schedule type modifier", true),
        new("/D", "Specify the day of week or month", true),
        new("/M", "Specify month(s) of the year", true),
        new("/ST", "Specify start time (HH:mm)", true),
        new("/ET", "Specify end time (HH:mm)", true),
        new("/DU", "Specify duration (HHHH:mm)", true),
        new("/RI", "Specify repetition interval in minutes", true),
        new("/SD", "Specify start date", true),
        new("/ED", "Specify end date", true),
        new("/RU", "Specify run-as user account", true),
        new("/RP", "Specify run-as password", true),
        new("/RL", "Set run level (LIMITED or HIGHEST)", true),
        new("/ENABLE", "Enable the scheduled task", false),
        new("/DISABLE", "Disable the scheduled task", false),
        new("/I", "Run the task immediately ignoring constraints", false),
        new("/IT", "Run only when user is logged on interactively", false),
        new("/NP", "No password is stored (task runs non-interactively)", false),
        new("/DELAY", "Specify wait time after trigger fires", true),
        new("/K", "Terminate task at end time or duration", false),
        new("/Z", "Mark task to be deleted after final run", false),
        new("/HRESULT", "Display exit code in HRESULT format", false),
        new("/S", "Specify remote system to connect to", true),
        new("/U", "Specify user context for remote connection", true),
        new("/P", "Specify password for user context", true)
    ];

    private static readonly Dictionary<string, FlagSpec> SwitchesByName =
        CommonSwitches.ToDictionary(s => s.Name, StringComparer.OrdinalIgnoreCase);

    private static readonly string[] OutputFormats = ["TABLE", "LIST", "CSV"];
    private static readonly string[] ScheduleTypes =
    [
        "MINUTE", "HOURLY", "DAILY", "WEEKLY", "MONTHLY", "ONCE", "ONSTART", "ONLOGON", "ONIDLE", "ONEVENT"
    ];
    private static readonly string[] RunLevels = ["LIMITED", "HIGHEST"];

    private readonly ScheduledTasksLocalDiscovery _discovery;

    public SchtasksCommandHandler(ScheduledTasksLocalDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["schtasks", "schtasks.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        if (context.PrecedingTokens.Count == 0)
        {
            return CliFormatting.CompleteFlags(Verbs, context.ActiveToken, context.IsTabCompletion);
        }

        var hasRemote = context.PrecedingTokens.Any(t =>
            string.Equals(t.Value, "/S", StringComparison.OrdinalIgnoreCase));

        string? pendingSwitch = null;
        var hasVerb = false;
        foreach (var token in context.PrecedingTokens)
        {
            if (pendingSwitch is not null)
            {
                pendingSwitch = null;
                continue;
            }

            if (!hasVerb && VerbNames.Contains(token.Value))
            {
                hasVerb = true;
                continue;
            }

            if (SwitchesByName.TryGetValue(token.Value, out var spec) && spec.TakesValue)
            {
                pendingSwitch = spec.Name;
            }
        }

        if (pendingSwitch is not null)
        {
            // Explicitly fail closed on credentials and remote system parameters.
            if (string.Equals(pendingSwitch, "/RP", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/P", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/S", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/U", StringComparison.OrdinalIgnoreCase))
            {
                return [];
            }

            if (string.Equals(pendingSwitch, "/TN", StringComparison.OrdinalIgnoreCase))
            {
                if (hasRemote)
                {
                    return [];
                }

                var tasks = _discovery.GetTasks(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
                return CliFormatting.FilterAndRank(tasks, t => t, context.ActiveToken, allowSubstring: true)
                    .Select(t => new CliCandidate(t, t, "Scheduled task"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/FO", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(OutputFormats, f => f, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(f => new CliCandidate(f, f, "Output format"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/SC", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(ScheduleTypes, s => s, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(s => new CliCandidate(s, s, "Schedule frequency"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/RL", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(RunLevels, r => r, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(r => new CliCandidate(r, r, "Task run level"))
                    .ToList();
            }

            return [];
        }

        if (string.IsNullOrEmpty(context.ActiveToken) || context.ActiveToken.StartsWith("/", StringComparison.Ordinal))
        {
            return CliFormatting.CompleteFlags(CommonSwitches, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}

internal sealed class NetshCommandHandler : ICliCommandHandler
{
    private static readonly (string Name, string ToolTip)[] TopContexts =
    [
        ("interface", "Manage network interfaces, IP configuration, and portproxy"),
        ("wlan", "Manage wireless LAN profiles, interfaces, and drivers"),
        ("advfirewall", "Manage Windows Defender Firewall with Advanced Security"),
        ("http", "Manage HTTP.sys URL ACLs, SSL certificates, and listeners"),
        ("winsock", "Manage Windows Sockets catalog and settings"),
        ("winhttp", "Manage WinHTTP proxy and tracing settings"),
        ("branchcache", "Manage BranchCache settings"),
        ("lan", "Manage wired LAN settings"),
        ("ras", "Manage Remote Access Service"),
        ("rpc", "Manage RPC firewall and filter settings"),
        ("trace", "Capture and manage network event traces"),
        ("dump", "Display a configuration script"),
        ("exec", "Run a script file"),
        ("show", "Display information"),
        ("help", "Display a list of commands")
    ];

    private static readonly Dictionary<string, string[]> ContextTree = new(StringComparer.OrdinalIgnoreCase)
    {
        ["interface"] = ["ipv4", "ipv6", "portproxy", "show", "set", "dump"],
        ["interface show"] = ["interface"],
        ["interface ipv4"] = ["show", "set", "add", "delete", "reset", "dump"],
        ["interface ipv6"] = ["show", "set", "add", "delete", "reset", "dump"],
        ["interface ipv4 show"] = ["interfaces", "addresses", "config", "route", "dnsservers", "neighbors", "subinterfaces", "tcpstats", "udpstats", "all"],
        ["interface ipv6 show"] = ["interfaces", "addresses", "route", "dnsservers", "neighbors", "subinterfaces", "tcpstats", "udpstats", "all"],
        ["interface ipv4 set"] = ["address", "dnsservers", "interface", "subinterface"],
        ["interface ipv6 set"] = ["address", "dnsservers", "interface", "subinterface"],
        ["interface ipv4 add"] = ["address", "dnsserver", "route"],
        ["interface ipv6 add"] = ["address", "dnsserver", "route"],
        ["interface ipv4 delete"] = ["address", "dnsserver", "route"],
        ["interface ipv6 delete"] = ["address", "dnsserver", "route"],
        ["interface portproxy"] = ["show", "add", "delete", "set", "reset", "dump"],
        ["interface portproxy show"] = ["all", "v4tov4", "v4tov6", "v6tov4", "v6tov6"],
        ["interface portproxy add"] = ["v4tov4", "v4tov6", "v6tov4", "v6tov6"],
        ["interface portproxy delete"] = ["v4tov4", "v4tov6", "v6tov4", "v6tov6"],
        ["interface portproxy set"] = ["v4tov4", "v4tov6", "v6tov4", "v6tov6"],
        ["wlan"] = ["show", "connect", "disconnect", "delete", "export", "add", "set"],
        ["wlan show"] = ["profiles", "interfaces", "drivers", "networks", "wlanreport", "all", "settings", "autoconfig"],
        ["advfirewall"] = ["show", "set", "firewall", "export", "import", "reset", "monitor"],
        ["advfirewall show"] = ["allprofiles", "domainprofile", "privateprofile", "publicprofile", "currentprofile", "global"],
        ["advfirewall set"] = ["allprofiles", "domainprofile", "privateprofile", "publicprofile", "global"],
        ["advfirewall firewall"] = ["show", "add", "set", "delete"],
        ["advfirewall firewall show"] = ["rule"],
        ["advfirewall firewall add"] = ["rule"],
        ["advfirewall firewall set"] = ["rule"],
        ["advfirewall firewall delete"] = ["rule"],
        ["http"] = ["show", "add", "delete", "flush"],
        ["http show"] = ["urlacl", "sslcert", "iplisten", "servicestate", "cachestate", "timeout"],
        ["http add"] = ["urlacl", "sslcert", "iplisten"],
        ["http delete"] = ["urlacl", "sslcert", "iplisten"],
        ["winsock"] = ["show", "reset", "audit"],
        ["winsock show"] = ["catalog", "autotuning"],
        ["winhttp"] = ["show", "set", "reset", "import"],
        ["winhttp show"] = ["proxy", "tracing"],
        ["winhttp set"] = ["proxy", "tracing"],
        ["winhttp reset"] = ["proxy", "tracing"],
        ["winhttp import"] = ["proxy"],
        ["trace"] = ["start", "stop", "status", "convert", "show"]
    };

    private static readonly string[] FirewallRuleParams =
    [
        "name=", "dir=in", "dir=out", "action=allow", "action=block",
        "protocol=TCP", "protocol=UDP", "localport=", "remoteport=",
        "profile=domain", "profile=private", "profile=public", "profile=any",
        "enable=yes", "enable=no", "program=", "service="
    ];

    private static readonly string[] PortProxyParams =
    [
        "listenaddress=", "listenport=", "connectaddress=", "connectport=", "protocol=tcp"
    ];

    private static readonly string[] InterfaceParams =
    [
        "name=", "interface=", "source=static", "source=dhcp", "addr=", "mask=", "gateway=", "store=active", "store=persistent"
    ];

    private readonly NetworkInterfaceLocalDiscovery _interfaceDiscovery;

    public NetshCommandHandler(NetworkInterfaceLocalDiscovery interfaceDiscovery) =>
        _interfaceDiscovery = interfaceDiscovery;

    public IReadOnlyList<string> CommandNames => ["netsh", "netsh.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        if (context.PrecedingTokens.Count == 0)
        {
            return CliFormatting.FilterAndRank(TopContexts, c => c.Name, context.ActiveToken, allowSubstring: true)
                .Select(c => new CliCandidate(c.Name, c.Name, c.ToolTip, CompletionResultType.Command, AlreadyFormatted: true))
                .ToList();
        }

        // Split leading context path tokens (without '=') from key=value parameter tokens.
        var pathParts = new List<string>();
        foreach (var token in context.PrecedingTokens)
        {
            if (token.Value.Contains('='))
            {
                break;
            }

            pathParts.Add(token.Value);
        }

        var pathKey = string.Join(' ', pathParts);
        if (!context.ActiveToken.Contains('=') &&
            ContextTree.TryGetValue(pathKey, out var nextSteps))
        {
            return CliFormatting.FilterAndRank(nextSteps, s => s, context.ActiveToken, allowSubstring: true)
                .Select(s => new CliCandidate(s, s, $"netsh {pathKey} {s}", CompletionResultType.Command, AlreadyFormatted: true))
                .ToList();
        }

        // Parameter key=value completions for known leaf contexts.
        var isInterfaceContext = pathParts.Count > 0 &&
            string.Equals(pathParts[0], "interface", StringComparison.OrdinalIgnoreCase);

        if (isInterfaceContext &&
            (context.ActiveToken.StartsWith("interface=", StringComparison.OrdinalIgnoreCase) ||
             context.ActiveToken.StartsWith("name=", StringComparison.OrdinalIgnoreCase)))
        {
            var eqIdx = context.ActiveToken.IndexOf('=');
            var keyPrefix = context.ActiveToken[..(eqIdx + 1)];
            var adapterFilter = context.ActiveToken[(eqIdx + 1)..];
            var adapters = _interfaceDiscovery.GetInterfaces(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
            return CliFormatting.FilterAndRank(adapters, a => a, adapterFilter, allowSubstring: true)
                .Select(a => new CliCandidate($"{keyPrefix}{a}", a, $"Network interface ({a})"))
                .ToList();
        }

        if (pathParts.Count >= 4 &&
            string.Equals(pathParts[0], "advfirewall", StringComparison.OrdinalIgnoreCase) &&
            string.Equals(pathParts[1], "firewall", StringComparison.OrdinalIgnoreCase) &&
            string.Equals(pathParts[3], "rule", StringComparison.OrdinalIgnoreCase))
        {
            return CliFormatting.FilterAndRank(FirewallRuleParams, p => p, context.ActiveToken, allowSubstring: true)
                .Select(p => new CliCandidate(p, p, "Firewall rule parameter"))
                .ToList();
        }

        if (pathParts.Count >= 3 &&
            string.Equals(pathParts[0], "interface", StringComparison.OrdinalIgnoreCase) &&
            string.Equals(pathParts[1], "portproxy", StringComparison.OrdinalIgnoreCase))
        {
            return CliFormatting.FilterAndRank(PortProxyParams, p => p, context.ActiveToken, allowSubstring: true)
                .Select(p => new CliCandidate(p, p, "Portproxy parameter"))
                .ToList();
        }

        if (isInterfaceContext && pathParts.Count >= 3)
        {
            return CliFormatting.FilterAndRank(InterfaceParams, p => p, context.ActiveToken, allowSubstring: true)
                .Select(p => new CliCandidate(p, p, "Interface parameter"))
                .ToList();
        }

        return [];
    }
}
