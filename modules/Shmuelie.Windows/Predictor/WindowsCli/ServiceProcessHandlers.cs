using System.Management.Automation;

namespace WindowsCliPredictor;

internal sealed class ScExeCommandHandler : ICliCommandHandler
{
    private static readonly (string Name, string ToolTip, bool TakesService)[] Subcommands =
    [
        ("query", "Query the status of a service or enumerate services", true),
        ("queryex", "Query the extended status of a service", true),
        ("qc", "Query the configuration information for a service", true),
        ("qdescription", "Query the description for a service", true),
        ("qfailure", "Query the actions taken by a service upon failure", true),
        ("qtriggerinfo", "Query the trigger parameters of a service", true),
        ("qsidtype", "Query the service SID type", true),
        ("qprivs", "Query the required privileges of a service", true),
        ("config", "Change the configuration of a service", true),
        ("start", "Start a service", true),
        ("stop", "Send a STOP request to a service", true),
        ("pause", "Send a PAUSE request to a service", true),
        ("continue", "Send a CONTINUE request to a service", true),
        ("interrogate", "Send an INTERROGATE request to a service", true),
        ("delete", "Delete a service from the registry", true),
        ("create", "Create a service entry in the registry and SCM", false),
        ("description", "Set the description string of a service", true),
        ("failure", "Change the actions taken by a service upon failure", true),
        ("sdshow", "Display a service's security descriptor", true),
        ("sdset", "Set a service's security descriptor", true),
        ("enumdepend", "Enumerate service dependencies", true),
        ("GetKeyName", "Get the ServiceKeyName for a service display name", false),
        ("GetDisplayName", "Get the DisplayName for a service key name", true),
        ("showsids", "Display the service SID string corresponding to an arbitrary name", true),
        ("control", "Send a control code to a service", true)
    ];

    private static readonly Dictionary<string, (string Name, string ToolTip, bool TakesService)> SubcommandsByName =
        Subcommands.ToDictionary(s => s.Name, StringComparer.OrdinalIgnoreCase);

    private static readonly (string Key, string ToolTip, string[] Values)[] ConfigOptions =
    [
        ("start=", "Service start type", ["boot", "system", "auto", "demand", "disabled", "delayed-auto"]),
        ("type=", "Service type", ["own", "share", "interact", "kernel", "filesys", "rec", "adapt"]),
        ("error=", "Error control severity", ["normal", "severe", "critical", "ignore"]),
        ("state=", "Service state filter", ["active", "inactive", "all"]),
        ("binPath=", "Binary path to the service executable", []),
        ("depend=", "Service dependencies separated by /", []),
        ("obj=", "Account name under which the service runs", []),
        ("DisplayName=", "Friendly display name for the service", []),
        ("group=", "Load order group name", []),
        ("tag=", "Specify whether to obtain a tag ID", ["yes", "no"])
    ];

    private readonly WindowsServiceDiscovery _discovery;

    public ScExeCommandHandler(WindowsServiceDiscovery discovery) => _discovery = discovery;

    // Strictly target sc.exe only — bare `sc` is PowerShell's built-in Set-Content alias.
    public IReadOnlyList<string> CommandNames => ["sc.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        // Fail closed for remote machine targets (\\server).
        if ((context.PrecedingTokens.Count > 0 && context.PrecedingTokens[0].Value.StartsWith(@"\\", StringComparison.Ordinal)) ||
            context.ActiveToken.StartsWith(@"\\", StringComparison.Ordinal))
        {
            return [];
        }

        if (context.PrecedingTokens.Count == 0)
        {
            return CliFormatting.FilterAndRank(Subcommands, s => s.Name, context.ActiveToken, allowSubstring: true)
                .Select(s => new CliCandidate(s.Name, s.Name, s.ToolTip, CompletionResultType.Command, AlreadyFormatted: true))
                .ToList();
        }

        var verbToken = context.PrecedingTokens[0].Value;
        if (!SubcommandsByName.TryGetValue(verbToken, out var verb))
        {
            return [];
        }

        // Handle `key= value` pairs (sc.exe requires a space after `=`).
        var lastPreceding = context.PrecedingTokens[^1].Value;
        if (lastPreceding.EndsWith("=", StringComparison.Ordinal))
        {
            // Never suggest passwords.
            if (string.Equals(lastPreceding, "password=", StringComparison.OrdinalIgnoreCase))
            {
                return [];
            }

            foreach (var opt in ConfigOptions)
            {
                if (string.Equals(opt.Key, lastPreceding, StringComparison.OrdinalIgnoreCase))
                {
                    if (opt.Values.Length == 0)
                    {
                        return [];
                    }

                    return CliFormatting.FilterAndRank(opt.Values, v => v, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                        .Select(v => new CliCandidate(v, v, opt.ToolTip))
                        .ToList();
                }
            }

            return [];
        }

        // Second argument after service-taking verbs is the local service name (or query options like state=).
        if (context.PrecedingTokens.Count == 1 && verb.TakesService)
        {
            var services = _discovery.GetServices(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
            var matchedServices = CliFormatting.FilterAndRank(services, s => s.Name, context.ActiveToken, allowSubstring: true)
                .Select(s => new CliCandidate(s.Name, s.Name, s.DisplayName))
                .ToList();

            if (string.Equals(verb.Name, "query", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(verb.Name, "queryex", StringComparison.OrdinalIgnoreCase))
            {
                var queryKeys = ConfigOptions.Where(o => o.Key is "state=" or "type=");
                foreach (var opt in CliFormatting.FilterAndRank(queryKeys, o => o.Key, context.ActiveToken, allowSubstring: !context.IsTabCompletion))
                {
                    matchedServices.Add(new CliCandidate(opt.Key, opt.Key, opt.ToolTip, CompletionResultType.ParameterName, AlreadyFormatted: true));
                }
            }

            return matchedServices;
        }

        if (string.Equals(verb.Name, "config", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(verb.Name, "create", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(verb.Name, "query", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(verb.Name, "queryex", StringComparison.OrdinalIgnoreCase))
        {
            return CliFormatting.FilterAndRank(ConfigOptions, o => o.Key, context.ActiveToken, allowSubstring: true)
                .Select(o => new CliCandidate(o.Key, o.Key, o.ToolTip, CompletionResultType.ParameterName, AlreadyFormatted: true))
                .ToList();
        }

        return [];
    }
}

internal sealed class NetCommandHandler : ICliCommandHandler
{
    private static readonly (string Name, string ToolTip)[] Subcommands =
    [
        ("accounts", "Update user accounts database and password/logon requirements"),
        ("computer", "Add or delete computers from a domain database"),
        ("config", "Display or configure Workstation or Server service settings"),
        ("continue", "Reactivate a suspended Windows service"),
        ("file", "Close a shared file and remove file locks"),
        ("group", "Add, display, or modify global groups in domains"),
        ("help", "Display help for a net command"),
        ("helpmsg", "Display an explanation for a Windows network message number"),
        ("localgroup", "Modify local groups on computers"),
        ("pause", "Suspend a Windows service or resource"),
        ("session", "List or disconnect sessions between the computer and clients"),
        ("share", "Manage shared resources"),
        ("start", "Start a Windows service or list running services"),
        ("statistics", "Display the statistics log for Workstation or Server"),
        ("stop", "Stop a Windows service"),
        ("time", "Synchronize or display time with another computer"),
        ("use", "Connect or disconnect a computer from a shared resource"),
        ("user", "Add or modify user accounts or display user account information"),
        ("view", "Display a list of resources being shared on a computer")
    ];

    private static readonly HashSet<string> ServiceVerbs = new(StringComparer.OrdinalIgnoreCase)
    {
        "start", "stop", "pause", "continue"
    };

    private static readonly Dictionary<string, FlagSpec[]> SubcommandOptions = new(StringComparer.OrdinalIgnoreCase)
    {
        ["use"] =
        [
            new("/delete", "Cancel the specified network connection", false),
            new("/persistent:yes", "Save connections as they are made and restore at next logon", false),
            new("/persistent:no", "Do not save the connection being made or subsequent connections", false),
            new("/savecred", "Store user credentials for reuse", false),
            new("/smartcard", "Use credentials on a smart card", false),
            new("/user:", "Specify a different user name for the connection", false),
            new("/yes", "Respond yes to prompts", false),
            new("/no", "Respond no to prompts", false)
        ],
        ["user"] =
        [
            new("/add", "Add a user account", false),
            new("/delete", "Remove a user account", false),
            new("/domain", "Perform operation on the domain controller", false),
            new("/active:yes", "Activate the account", false),
            new("/active:no", "Disable the account", false),
            new("/expires:never", "Set the account to never expire", false),
            new("/passwordchg:yes", "Allow user to change password", false),
            new("/passwordchg:no", "Prevent user from changing password", false),
            new("/passwordreq:yes", "Require user account to have a password", false),
            new("/passwordreq:no", "Do not require a password", false),
            new("/fullname:", "Specify the user's full name", false),
            new("/comment:", "Provide a descriptive comment", false)
        ],
        ["localgroup"] =
        [
            new("/add", "Add a group name or user name to a local group", false),
            new("/delete", "Remove a group name or user name from a local group", false),
            new("/domain", "Perform operation on the primary domain controller", false),
            new("/comment:", "Add a comment for a new or existing group", false)
        ],
        ["share"] =
        [
            new("/delete", "Stop sharing the resource", false),
            new("/grant:", "Create the share with specific user permissions", false),
            new("/remark:", "Add a descriptive comment about the resource", false),
            new("/unlimited", "Specify an unlimited number of concurrent users", false),
            new("/users:", "Set the maximum number of concurrent users", false),
            new("/cache:manual", "Enable manual client caching of files", false),
            new("/cache:documents", "Enable automatic caching of documents", false),
            new("/cache:programs", "Enable automatic caching of documents and programs", false),
            new("/cache:branchcache", "Enable manual caching with BranchCache", false),
            new("/cache:none", "Advise client that caching is inappropriate", false)
        ]
    };

    private static readonly string[] WorkstationServerTargets = ["workstation", "server"];

    private readonly WindowsServiceDiscovery _discovery;

    public NetCommandHandler(WindowsServiceDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["net", "net.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        if (context.PrecedingTokens.Count == 0)
        {
            return CliFormatting.FilterAndRank(Subcommands, s => s.Name, context.ActiveToken, allowSubstring: true)
                .Select(s => new CliCandidate(s.Name, s.Name, s.ToolTip, CompletionResultType.Command, AlreadyFormatted: true))
                .ToList();
        }

        var subcommand = context.PrecedingTokens[0].Value;

        if (string.Equals(subcommand, "help", StringComparison.OrdinalIgnoreCase) &&
            context.PrecedingTokens.Count == 1)
        {
            return CliFormatting.FilterAndRank(Subcommands, s => s.Name, context.ActiveToken, allowSubstring: true)
                .Select(s => new CliCandidate(s.Name, s.Name, s.ToolTip, CompletionResultType.Command, AlreadyFormatted: true))
                .ToList();
        }

        if (ServiceVerbs.Contains(subcommand) && context.PrecedingTokens.Count == 1)
        {
            var services = _discovery.GetServices(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
            return CliFormatting.FilterAndRank(services, s => s.Name, context.ActiveToken, allowSubstring: true)
                .Select(s => new CliCandidate(s.Name, s.Name, s.DisplayName))
                .ToList();
        }

        if ((string.Equals(subcommand, "statistics", StringComparison.OrdinalIgnoreCase) ||
             string.Equals(subcommand, "config", StringComparison.OrdinalIgnoreCase)) &&
            context.PrecedingTokens.Count == 1)
        {
            return CliFormatting.FilterAndRank(WorkstationServerTargets, t => t, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                .Select(t => new CliCandidate(t, t, $"net {subcommand} target"))
                .ToList();
        }

        if (SubcommandOptions.TryGetValue(subcommand, out var options) &&
            (context.ActiveToken.StartsWith("/", StringComparison.Ordinal) || context.IsTabCompletion))
        {
            return CliFormatting.CompleteFlags(options, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}

internal sealed class TaskkillCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Switches =
    [
        new("/IM", "Specify the image name of the process to be terminated", true),
        new("/PID", "Specify the PID of the process to be terminated", true),
        new("/FI", "Apply a filter to select a set of tasks", true),
        new("/F", "Forcefully terminate the process(es)", false),
        new("/T", "Terminate the specified process and any child processes", false),
        new("/S", "Specify the remote system to connect to", true),
        new("/U", "Specify the user context for execution", true),
        new("/P", "Specify the password for the given user context", true)
    ];

    private static readonly Dictionary<string, FlagSpec> SwitchesByName =
        Switches.ToDictionary(s => s.Name, StringComparer.OrdinalIgnoreCase);

    private static readonly (string Expr, string ToolTip)[] FilterTemplates =
    [
        ("STATUS eq NOT RESPONDING", "Match hung/not-responding processes"),
        ("STATUS eq RUNNING", "Match running processes"),
        ("IMAGENAME eq ", "Filter by process executable name"),
        ("USERNAME eq ", "Filter by owning user account"),
        ("WINDOWTITLE eq ", "Filter by main window title"),
        ("MEMUSAGE gt ", "Filter by memory usage in KB"),
        ("CPUTIME gt ", "Filter by CPU time (hh:mm:ss)"),
        ("SERVICES eq ", "Filter by hosted Windows service name")
    ];

    private readonly WindowsProcessDiscovery _discovery;

    public TaskkillCommandHandler(WindowsProcessDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["taskkill", "taskkill.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        var hasRemoteTarget = context.PrecedingTokens.Any(t =>
            string.Equals(t.Value, "/S", StringComparison.OrdinalIgnoreCase));

        string? pendingSwitch = null;
        foreach (var token in context.PrecedingTokens)
        {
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
            // Explicitly fail closed on password (/P), remote system (/S), and user (/U).
            if (string.Equals(pendingSwitch, "/P", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/S", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/U", StringComparison.OrdinalIgnoreCase))
            {
                return [];
            }

            if (string.Equals(pendingSwitch, "/FI", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(FilterTemplates, f => f.Expr, context.ActiveToken, allowSubstring: true)
                    .Select(f => new CliCandidate(f.Expr, f.Expr, f.ToolTip))
                    .ToList();
            }

            if (hasRemoteTarget)
            {
                return [];
            }

            var snapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
            if (string.Equals(pendingSwitch, "/IM", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(snapshot.UniqueImageNames, i => i, context.ActiveToken, allowSubstring: true)
                    .Select(i => new CliCandidate(i, i, "Running process image"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/PID", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(snapshot.Processes, p => p.Pid.ToString(), context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(p => new CliCandidate(p.Pid.ToString(), $"{p.Pid} ({p.ImageName})", $"{p.ImageName} (PID {p.Pid})"))
                    .ToList();
            }

            return [];
        }

        if (string.IsNullOrEmpty(context.ActiveToken) || context.ActiveToken.StartsWith("/", StringComparison.Ordinal))
        {
            return CliFormatting.CompleteFlags(Switches, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}

internal sealed class TasklistCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Switches =
    [
        new("/M", "List all tasks currently using the given exe/dll module", false),
        new("/SVC", "Display services hosted in each process", false),
        new("/APPS", "Display Store Apps and their associated processes", false),
        new("/V", "Display verbose task information", false),
        new("/FO", "Specify the output format (TABLE, LIST, CSV)", true),
        new("/NH", "Do not display column headers in TABLE or CSV output", false),
        new("/FI", "Display tasks that match the filter criteria", true),
        new("/S", "Specify the remote system to connect to", true),
        new("/U", "Specify the user context for execution", true),
        new("/P", "Specify the password for the given user context", true)
    ];

    private static readonly Dictionary<string, FlagSpec> SwitchesByName =
        Switches.ToDictionary(s => s.Name, StringComparer.OrdinalIgnoreCase);

    private static readonly string[] OutputFormats = ["TABLE", "LIST", "CSV"];

    private static readonly (string Expr, string ToolTip)[] FilterTemplates =
    [
        ("STATUS eq RUNNING", "Match running processes"),
        ("STATUS eq NOT RESPONDING", "Match hung/not-responding processes"),
        ("IMAGENAME eq ", "Filter by process executable name"),
        ("PID eq ", "Filter by process ID"),
        ("SERVICES eq ", "Filter by hosted Windows service name"),
        ("SESSIONNAME eq ", "Filter by session name (e.g., Console)"),
        ("USERNAME eq ", "Filter by owning user account"),
        ("MEMUSAGE gt ", "Filter by memory usage in KB"),
        ("CPUTIME gt ", "Filter by CPU time (hh:mm:ss)"),
        ("WINDOWTITLE eq ", "Filter by main window title"),
        ("MODULES eq ", "Filter by loaded DLL module name")
    ];

    public IReadOnlyList<string> CommandNames => ["tasklist", "tasklist.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        string? pendingSwitch = null;
        foreach (var token in context.PrecedingTokens)
        {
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
            if (string.Equals(pendingSwitch, "/P", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/S", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/U", StringComparison.OrdinalIgnoreCase))
            {
                return [];
            }

            if (string.Equals(pendingSwitch, "/FO", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(OutputFormats, f => f, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(f => new CliCandidate(f, f, "Output format"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/FI", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(FilterTemplates, f => f.Expr, context.ActiveToken, allowSubstring: true)
                    .Select(f => new CliCandidate(f.Expr, f.Expr, f.ToolTip))
                    .ToList();
            }

            return [];
        }

        if (string.IsNullOrEmpty(context.ActiveToken) || context.ActiveToken.StartsWith("/", StringComparison.Ordinal))
        {
            return CliFormatting.CompleteFlags(Switches, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}
