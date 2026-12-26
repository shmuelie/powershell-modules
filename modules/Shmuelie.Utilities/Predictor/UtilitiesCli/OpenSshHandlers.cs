using System.Management.Automation;

namespace UtilitiesCliPredictor;

internal sealed record FlagSpec(string Name, string ToolTip, bool TakesValue);

internal static class OpenSshShared
{
    public static readonly (string Option, string ToolTip, string[] Values)[] SshConfigOptions =
    [
        ("StrictHostKeyChecking", "Control host key verification", ["accept-new", "yes", "no", "ask", "off"]),
        ("UserKnownHostsFile", "Path to user known_hosts file", ["/dev/null", "NUL", "~/.ssh/known_hosts"]),
        ("ForwardAgent", "Forward authentication agent connection", ["yes", "no"]),
        ("ServerAliveInterval", "Seconds between keepalive probes", ["30", "60", "120"]),
        ("ServerAliveCountMax", "Max unanswered keepalives before disconnect", ["3", "5"]),
        ("IdentityFile", "Private key file path", []),
        ("IdentitiesOnly", "Only use explicitly configured identities", ["yes", "no"]),
        ("ProxyJump", "Jump host destination", []),
        ("User", "Remote login username", []),
        ("Port", "Remote SSH port", ["22"]),
        ("ConnectTimeout", "Connection timeout in seconds", ["5", "10", "30"]),
        ("Compression", "Enable SSH compression", ["yes", "no"]),
        ("ControlMaster", "Enable connection sharing", ["auto", "yes", "no", "ask", "autoask"]),
        ("ControlPath", "Control socket path", []),
        ("ControlPersist", "Keep master connection open in background", ["yes", "no", "10m", "1h"]),
        ("PreferredAuthentications", "Order of authentication methods", ["publickey", "publickey,keyboard-interactive,password", "password"]),
        ("PubkeyAuthentication", "Enable public key authentication", ["yes", "no"]),
        ("BatchMode", "Disable interactive prompts", ["yes", "no"]),
        ("LogLevel", "Verbosity level", ["QUIET", "FATAL", "ERROR", "INFO", "VERBOSE", "DEBUG", "DEBUG1", "DEBUG2", "DEBUG3"]),
        ("RequestTTY", "Control pseudo-terminal allocation", ["auto", "yes", "no", "force"]),
        ("SendEnv", "Environment variables to send to server", []),
        ("SetEnv", "Environment variables to set on server", []),
        ("LocalForward", "Local port forwarding specification", []),
        ("RemoteForward", "Remote port forwarding specification", [])
    ];

    public static bool TryGetOptionSlot(
        IReadOnlyList<CliArgumentToken> precedingTokens,
        IReadOnlyDictionary<string, FlagSpec> flagsByName,
        out string? pendingOption,
        out bool afterDoubleDash,
        out int positionalCount)
    {
        pendingOption = null;
        afterDoubleDash = false;
        positionalCount = 0;

        for (var i = 0; i < precedingTokens.Count; i++)
        {
            var token = precedingTokens[i];
            if (pendingOption is not null)
            {
                pendingOption = null;
                continue;
            }

            if (!afterDoubleDash && !token.IsQuoted && string.Equals(token.Value, "--", StringComparison.Ordinal))
            {
                afterDoubleDash = true;
                continue;
            }

            if (!afterDoubleDash && !token.IsQuoted && token.Value.StartsWith("-", StringComparison.Ordinal) && token.Value.Length > 1)
            {
                if (flagsByName.TryGetValue(token.Value, out var exactFlag))
                {
                    if (exactFlag.TakesValue)
                    {
                        pendingOption = exactFlag.Name;
                    }

                    continue;
                }

                // Handle bundled short flags like -rv or -i~/.ssh/key.
                if (!token.Value.StartsWith("--", StringComparison.Ordinal))
                {
                    for (var chIndex = 1; chIndex < token.Value.Length; chIndex++)
                    {
                        var shortFlag = $"-{token.Value[chIndex]}";
                        if (flagsByName.TryGetValue(shortFlag, out var spec) && spec.TakesValue)
                        {
                            // If characters remain in the same token, they supply the flag's value.
                            if (chIndex == token.Value.Length - 1)
                            {
                                pendingOption = spec.Name;
                            }

                            break;
                        }
                    }

                    continue;
                }
            }

            positionalCount++;
        }

        return true;
    }

    public static IReadOnlyList<CliCandidate> CompleteFlags(
        IEnumerable<FlagSpec> flags,
        string activeToken,
        bool isTabCompletion)
    {
        var matches = CliFormatting.FilterAndRank(
            flags,
            f => f.Name,
            activeToken,
            allowSubstring: !isTabCompletion);

        var results = new List<CliCandidate>(matches.Count);
        foreach (var flag in matches)
        {
            results.Add(new CliCandidate(
                CompletionText: flag.Name,
                ListItemText: flag.Name,
                ToolTip: flag.ToolTip,
                ResultType: CompletionResultType.ParameterName,
                AlreadyFormatted: true));
        }

        return results;
    }

    public static IReadOnlyList<CliCandidate> CompleteSshOptionValue(
        string activeToken,
        SshLocalSnapshot snapshot,
        bool isTabCompletion)
    {
        var eqIndex = activeToken.IndexOf('=');
        if (eqIndex >= 0)
        {
            var optionName = activeToken[..eqIndex];
            var valueFilter = activeToken[(eqIndex + 1)..];

            if (string.Equals(optionName, "ProxyJump", StringComparison.OrdinalIgnoreCase))
            {
                var hosts = CliFormatting.FilterAndRank(snapshot.AllHosts, h => h, valueFilter, allowSubstring: true);
                return hosts.Select(h => new CliCandidate(
                    CompletionText: $"{optionName}={h}",
                    ListItemText: $"{optionName}={h}",
                    ToolTip: "SSH jump host")).ToList();
            }

            if (string.Equals(optionName, "IdentityFile", StringComparison.OrdinalIgnoreCase))
            {
                var keys = CliFormatting.FilterAndRank(snapshot.KeyFiles, k => k, valueFilter, allowSubstring: true);
                return keys.Select(k => new CliCandidate(
                    CompletionText: $"{optionName}={k}",
                    ListItemText: $"{optionName}={k}",
                    ToolTip: "SSH identity file")).ToList();
            }

            foreach (var spec in SshConfigOptions)
            {
                if (!string.Equals(spec.Option, optionName, StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                var vals = CliFormatting.FilterAndRank(spec.Values, v => v, valueFilter, allowSubstring: !isTabCompletion);
                return vals.Select(v => new CliCandidate(
                    CompletionText: $"{spec.Option}={v}",
                    ListItemText: $"{spec.Option}={v}",
                    ToolTip: spec.ToolTip)).ToList();
            }

            return [];
        }

        var matchedOptions = CliFormatting.FilterAndRank(
            SshConfigOptions,
            o => o.Option,
            activeToken,
            allowSubstring: true);

        return matchedOptions.Select(o => new CliCandidate(
            CompletionText: $"{o.Option}=",
            ListItemText: o.Option,
            ToolTip: o.ToolTip)).ToList();
    }

    public static IReadOnlyList<CliCandidate> CompleteHosts(
        IReadOnlyList<string> hosts,
        string activeToken,
        string? fixedPrefix = null,
        string? suffix = null,
        string toolTip = "SSH host")
    {
        var prefix = fixedPrefix ?? string.Empty;
        var hostFilter = activeToken;

        if (string.IsNullOrEmpty(prefix))
        {
            var atIndex = activeToken.LastIndexOf('@');
            if (atIndex >= 0)
            {
                prefix = activeToken[..(atIndex + 1)];
                hostFilter = activeToken[(atIndex + 1)..];
            }
        }

        var matched = CliFormatting.FilterAndRank(hosts, h => h, hostFilter, allowSubstring: true);
        var tail = suffix ?? string.Empty;
        var results = new List<CliCandidate>(matched.Count);
        foreach (var host in matched)
        {
            var text = $"{prefix}{host}{tail}";
            results.Add(new CliCandidate(
                CompletionText: text,
                ListItemText: text,
                ToolTip: toolTip));
        }

        return results;
    }

    public static IReadOnlyList<CliCandidate> CompleteJumpHosts(
        IReadOnlyList<string> hosts,
        string activeToken)
    {
        var commaIndex = activeToken.LastIndexOf(',');
        var chainPrefix = commaIndex >= 0 ? activeToken[..(commaIndex + 1)] : string.Empty;
        var segment = commaIndex >= 0 ? activeToken[(commaIndex + 1)..] : activeToken;

        var atIndex = segment.LastIndexOf('@');
        var userPrefix = atIndex >= 0 ? segment[..(atIndex + 1)] : string.Empty;
        var hostFilter = atIndex >= 0 ? segment[(atIndex + 1)..] : segment;

        return CompleteHosts(
            hosts,
            hostFilter,
            fixedPrefix: chainPrefix + userPrefix,
            toolTip: "SSH jump host");
    }

    public static IReadOnlyList<CliCandidate> CompleteKeyFiles(
        SshLocalSnapshot snapshot,
        string activeToken,
        string currentDirectory,
        bool isTabCompletion)
    {
        if (!string.IsNullOrEmpty(activeToken) &&
            CliFormatting.LooksLikeLocalPath(activeToken) &&
            !activeToken.StartsWith("~/.ssh", StringComparison.OrdinalIgnoreCase) &&
            !activeToken.StartsWith("~\\.ssh", StringComparison.OrdinalIgnoreCase))
        {
            return isTabCompletion
                ? CliFormatting.CompleteLocalPaths(activeToken, currentDirectory)
                : [];
        }

        var matched = CliFormatting.FilterAndRank(snapshot.KeyFiles, k => k, activeToken, allowSubstring: true);
        var results = new List<CliCandidate>(matched.Count);
        foreach (var key in matched)
        {
            results.Add(new CliCandidate(
                CompletionText: key,
                ListItemText: Path.GetFileName(key),
                ToolTip: $"SSH key ({key})",
                ResultType: CompletionResultType.ProviderItem));
        }

        return results;
    }

    public static IReadOnlyList<CliCandidate> CompleteConfigFiles(
        string activeToken,
        string currentDirectory,
        bool isTabCompletion)
    {
        if (!string.IsNullOrEmpty(activeToken) && CliFormatting.LooksLikeLocalPath(activeToken))
        {
            return isTabCompletion
                ? CliFormatting.CompleteLocalPaths(activeToken, currentDirectory)
                : [];
        }

        var candidates = new List<string>();
        var home = CliFormatting.GetUserHomeDirectory();
        if (!string.IsNullOrWhiteSpace(home))
        {
            var userConfig = Path.Combine(home, ".ssh", "config");
            if (File.Exists(userConfig))
            {
                candidates.Add("~/.ssh/config");
            }
        }

        if (isTabCompletion)
        {
            var localPaths = CliFormatting.CompleteLocalPaths(activeToken, currentDirectory);
            var combined = new List<CliCandidate>(candidates.Count + localPaths.Count);
            foreach (var cfg in CliFormatting.FilterAndRank(candidates, c => c, activeToken, allowSubstring: true))
            {
                combined.Add(new CliCandidate(cfg, cfg, "SSH config file", CompletionResultType.ProviderItem));
            }

            combined.AddRange(localPaths);
            return combined;
        }

        return CliFormatting.FilterAndRank(candidates, c => c, activeToken, allowSubstring: true)
            .Select(c => new CliCandidate(c, c, "SSH config file", CompletionResultType.ProviderItem))
            .ToList();
    }
}

internal sealed class SshCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Flags =
    [
        new("-4", "Force IPv4 addresses only", false),
        new("-6", "Force IPv6 addresses only", false),
        new("-A", "Enable forwarding of the authentication agent connection", false),
        new("-a", "Disable forwarding of the authentication agent connection", false),
        new("-B", "Bind interface before attempting to connect", true),
        new("-b", "Bind address on the local machine", true),
        new("-C", "Request compression of all data", false),
        new("-c", "Cipher specification", true),
        new("-D", "Dynamic application-level port forwarding", true),
        new("-E", "Append debug logs to log_file", true),
        new("-e", "Escape character for sessions with a pty", true),
        new("-F", "Alternative per-user configuration file", true),
        new("-f", "Go to background just before command execution", false),
        new("-G", "Print configuration after evaluating Host and Match blocks", false),
        new("-g", "Allow remote hosts to connect to local forwarded ports", false),
        new("-I", "PKCS#11 shared library", true),
        new("-i", "Identity (private key) file", true),
        new("-J", "Connect via jump host(s)", true),
        new("-K", "Enable GSSAPI-based authentication and forwarding", false),
        new("-k", "Disable forwarding of GSSAPI credentials", false),
        new("-L", "Local port forwarding", true),
        new("-l", "Login name on the remote machine", true),
        new("-M", "Place ssh client into master mode for connection sharing", false),
        new("-m", "MAC specification", true),
        new("-N", "Do not execute a remote command", false),
        new("-n", "Redirect stdin from /dev/null", false),
        new("-O", "Control an active connection multiplexing master process", true),
        new("-o", "Set ssh_config option", true),
        new("-P", "Tag name for configuration matching", true),
        new("-p", "Port to connect to on the remote host", true),
        new("-Q", "Query supported algorithms", true),
        new("-q", "Quiet mode", false),
        new("-R", "Remote port forwarding", true),
        new("-S", "Location of control socket for connection sharing", true),
        new("-s", "Invoke a subsystem on the remote system", false),
        new("-T", "Disable pseudo-terminal allocation", false),
        new("-t", "Force pseudo-terminal allocation", false),
        new("-V", "Display version number and exit", false),
        new("-v", "Verbose mode", false),
        new("-W", "Forward stdio to host:port over secure channel", true),
        new("-w", "Request tunnel device forwarding", true),
        new("-X", "Enable X11 forwarding", false),
        new("-x", "Disable X11 forwarding", false),
        new("-Y", "Enable trusted X11 forwarding", false),
        new("-y", "Send log information using syslog", false)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        Flags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private static readonly string[] ControlCommands = ["check", "forward", "cancel", "exit", "stop"];
    private static readonly string[] QueryTypes =
    [
        "cipher", "cipher-auth", "help", "mac", "kex", "kex-gss",
        "key", "key-cert", "key-plain", "key-sig", "protocol-version", "sig"
    ];

    private readonly SshLocalDiscovery _discovery;

    public SshCommandHandler(SshLocalDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["ssh", "ssh.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        OpenSshShared.TryGetOptionSlot(
            context.PrecedingTokens,
            FlagsByName,
            out var pendingOption,
            out var afterDoubleDash,
            out var positionalCount);

        if (pendingOption is not null)
        {
            var snapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
            return pendingOption switch
            {
                "-i" => OpenSshShared.CompleteKeyFiles(snapshot, context.ActiveToken, context.CurrentDirectory, context.IsTabCompletion),
                "-J" => OpenSshShared.CompleteJumpHosts(snapshot.AllHosts, context.ActiveToken),
                "-F" => OpenSshShared.CompleteConfigFiles(context.ActiveToken, context.CurrentDirectory, context.IsTabCompletion),
                "-o" => OpenSshShared.CompleteSshOptionValue(context.ActiveToken, snapshot, context.IsTabCompletion),
                "-O" => CliFormatting.FilterAndRank(ControlCommands, c => c, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(c => new CliCandidate(c, c, "SSH ControlMaster command")).ToList(),
                "-Q" => CliFormatting.FilterAndRank(QueryTypes, q => q, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(q => new CliCandidate(q, q, "SSH query type")).ToList(),
                _ => []
            };
        }

        // After the target host positional argument, the remaining tokens are a remote command; fail closed.
        if (positionalCount >= 1)
        {
            return [];
        }

        if (!afterDoubleDash && context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return OpenSshShared.CompleteFlags(Flags, context.ActiveToken, context.IsTabCompletion);
        }

        var hostSnapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
        return OpenSshShared.CompleteHosts(hostSnapshot.AllHosts, context.ActiveToken);
    }
}

internal sealed class ScpCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Flags =
    [
        new("-3", "Copies between two remote hosts are transferred through the local host", false),
        new("-4", "Force IPv4 addresses only", false),
        new("-6", "Force IPv6 addresses only", false),
        new("-A", "Allow forwarding of ssh-agent", false),
        new("-B", "Select batch mode", false),
        new("-C", "Enable compression", false),
        new("-c", "Cipher specification", true),
        new("-D", "Connect directly to a local SFTP server program", true),
        new("-F", "Alternative ssh_config file", true),
        new("-i", "Identity (private key) file", true),
        new("-J", "Connect via jump host(s)", true),
        new("-l", "Limit bandwidth in Kbit/s", true),
        new("-O", "Use legacy SCP protocol instead of SFTP", false),
        new("-o", "Set ssh_config option", true),
        new("-P", "Port to connect to on the remote host", true),
        new("-p", "Preserve modification times, access times, and modes", false),
        new("-q", "Quiet mode", false),
        new("-R", "Copies between two remote hosts are performed by connecting to the origin host", false),
        new("-r", "Recursively copy entire directories", false),
        new("-S", "Program to use for the encrypted connection", true),
        new("-s", "Use SFTP protocol for transfers", false),
        new("-T", "Disable strict filename checking", false),
        new("-v", "Verbose mode", false),
        new("-X", "SFTP protocol option", true)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        Flags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private readonly SshLocalDiscovery _discovery;

    public ScpCommandHandler(SshLocalDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["scp", "scp.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        OpenSshShared.TryGetOptionSlot(
            context.PrecedingTokens,
            FlagsByName,
            out var pendingOption,
            out var afterDoubleDash,
            out _);

        if (pendingOption is not null)
        {
            var snapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
            return pendingOption switch
            {
                "-i" => OpenSshShared.CompleteKeyFiles(snapshot, context.ActiveToken, context.CurrentDirectory, context.IsTabCompletion),
                "-J" => OpenSshShared.CompleteJumpHosts(snapshot.AllHosts, context.ActiveToken),
                "-F" => OpenSshShared.CompleteConfigFiles(context.ActiveToken, context.CurrentDirectory, context.IsTabCompletion),
                "-o" => OpenSshShared.CompleteSshOptionValue(context.ActiveToken, snapshot, context.IsTabCompletion),
                _ => []
            };
        }

        if (!afterDoubleDash && context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return OpenSshShared.CompleteFlags(Flags, context.ActiveToken, context.IsTabCompletion);
        }

        // Disambiguate Windows drive paths (e.g., C:\foo) and local filesystem paths from remote host: targets.
        if (CliFormatting.IsWindowsDrivePath(context.ActiveToken) ||
            CliFormatting.LooksLikeLocalPath(context.ActiveToken))
        {
            return context.IsTabCompletion
                ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory)
                : [];
        }

        // Once the user has typed host:remote-path, never probe remote hosts over the network.
        if (context.ActiveToken.Contains(':'))
        {
            return [];
        }

        var hostSnapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
        var remoteHosts = OpenSshShared.CompleteHosts(
            hostSnapshot.AllHosts,
            context.ActiveToken,
            suffix: ":",
            toolTip: "Remote SCP host");

        if (!context.IsTabCompletion || context.ActiveToken.Contains('@'))
        {
            return remoteHosts;
        }

        var localPaths = CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory);
        if (localPaths.Count == 0)
        {
            return remoteHosts;
        }

        var combined = new List<CliCandidate>(remoteHosts.Count + localPaths.Count);
        combined.AddRange(remoteHosts);
        combined.AddRange(localPaths);
        return combined;
    }
}

internal sealed class SftpCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Flags =
    [
        new("-4", "Force IPv4 addresses only", false),
        new("-6", "Force IPv6 addresses only", false),
        new("-A", "Allow forwarding of ssh-agent", false),
        new("-a", "Attempt to continue interrupted transfers", false),
        new("-B", "Buffer size for read/write", true),
        new("-b", "Batch file containing sftp commands", true),
        new("-C", "Enable compression", false),
        new("-c", "Cipher specification", true),
        new("-D", "Connect directly to a local sftp server", true),
        new("-F", "Alternative ssh_config file", true),
        new("-i", "Identity (private key) file", true),
        new("-J", "Connect via jump host(s)", true),
        new("-l", "Limit bandwidth in Kbit/s", true),
        new("-N", "Disable quiet mode", false),
        new("-o", "Set ssh_config option", true),
        new("-P", "Port to connect to on the remote host", true),
        new("-p", "Preserve file permissions and access times", false),
        new("-q", "Quiet mode", false),
        new("-R", "Number of outstanding requests", true),
        new("-r", "Recursively copy entire directories", false),
        new("-S", "Program to use for the encrypted connection", true),
        new("-s", "SSH2 subsystem or path for remote sftp server", true),
        new("-v", "Verbose mode", false),
        new("-X", "SFTP protocol option", true)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        Flags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private readonly SshLocalDiscovery _discovery;

    public SftpCommandHandler(SshLocalDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["sftp", "sftp.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        OpenSshShared.TryGetOptionSlot(
            context.PrecedingTokens,
            FlagsByName,
            out var pendingOption,
            out var afterDoubleDash,
            out var positionalCount);

        if (pendingOption is not null)
        {
            var snapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
            return pendingOption switch
            {
                "-b" => context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory)
                    : [],
                "-i" => OpenSshShared.CompleteKeyFiles(snapshot, context.ActiveToken, context.CurrentDirectory, context.IsTabCompletion),
                "-J" => OpenSshShared.CompleteJumpHosts(snapshot.AllHosts, context.ActiveToken),
                "-F" => OpenSshShared.CompleteConfigFiles(context.ActiveToken, context.CurrentDirectory, context.IsTabCompletion),
                "-o" => OpenSshShared.CompleteSshOptionValue(context.ActiveToken, snapshot, context.IsTabCompletion),
                _ => []
            };
        }

        if (positionalCount >= 1)
        {
            return [];
        }

        if (!afterDoubleDash && context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return OpenSshShared.CompleteFlags(Flags, context.ActiveToken, context.IsTabCompletion);
        }

        var hostSnapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
        const string schemePrefix = "sftp://";
        if (context.ActiveToken.StartsWith(schemePrefix, StringComparison.OrdinalIgnoreCase))
        {
            var remainder = context.ActiveToken[schemePrefix.Length..];
            if (remainder.Contains('/') || remainder.Contains(':'))
            {
                return [];
            }

            var atIndex = remainder.LastIndexOf('@');
            var userPrefix = atIndex >= 0 ? remainder[..(atIndex + 1)] : string.Empty;
            var hostFilter = atIndex >= 0 ? remainder[(atIndex + 1)..] : remainder;
            return OpenSshShared.CompleteHosts(
                hostSnapshot.AllHosts,
                hostFilter,
                fixedPrefix: schemePrefix + userPrefix,
                toolTip: "SFTP host");
        }

        if (context.ActiveToken.Contains(':'))
        {
            return [];
        }

        return OpenSshShared.CompleteHosts(hostSnapshot.AllHosts, context.ActiveToken, toolTip: "SFTP host");
    }
}

internal sealed class SshAddCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Flags =
    [
        new("-c", "Require confirmation before using added identities", false),
        new("-D", "Delete all identities from the agent", false),
        new("-d", "Remove identities from the agent", false),
        new("-E", "Hash algorithm used when displaying key fingerprints", true),
        new("-e", "Remove keys provided by PKCS#11 shared library", true),
        new("-H", "Known hosts file for destination constraints", true),
        new("-h", "Restrict key use to destination constraint", true),
        new("-K", "Load resident keys from a FIDO authenticator", false),
        new("-k", "Load plain private keys only (skip certificates)", false),
        new("-L", "List public key parameters of all identities in the agent", false),
        new("-l", "List fingerprints of all identities in the agent", false),
        new("-q", "Be quiet after a successful operation", false),
        new("-S", "Path to FIDO authenticator provider library", true),
        new("-s", "Add keys provided by PKCS#11 shared library", true),
        new("-T", "Test whether private keys for public key files are usable", true),
        new("-t", "Set maximum lifetime in seconds for added identities", true),
        new("-v", "Verbose mode", false),
        new("-X", "Unlock the agent", false),
        new("-x", "Lock the agent with a password", false)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        Flags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private static readonly string[] HashAlgorithms = ["sha256", "md5"];

    private readonly SshLocalDiscovery _discovery;

    public SshAddCommandHandler(SshLocalDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["ssh-add", "ssh-add.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        OpenSshShared.TryGetOptionSlot(
            context.PrecedingTokens,
            FlagsByName,
            out var pendingOption,
            out var afterDoubleDash,
            out _);

        if (pendingOption is not null)
        {
            return pendingOption switch
            {
                "-E" => CliFormatting.FilterAndRank(HashAlgorithms, h => h, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(h => new CliCandidate(h, h, "Fingerprint hash algorithm")).ToList(),
                "-T" => context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory, preferredExtensions: [".pub"])
                    : [],
                _ => []
            };
        }

        if (!afterDoubleDash && context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return OpenSshShared.CompleteFlags(Flags, context.ActiveToken, context.IsTabCompletion);
        }

        var snapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
        return OpenSshShared.CompleteKeyFiles(snapshot, context.ActiveToken, context.CurrentDirectory, context.IsTabCompletion);
    }
}

internal sealed class SshKeygenCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Flags =
    [
        new("-A", "Generate host keys of all default key types if missing", false),
        new("-a", "Number of KDF rounds", true),
        new("-B", "Show bubblebabble digest of key file", false),
        new("-b", "Number of bits in the key to create", true),
        new("-C", "Provide a new comment", true),
        new("-c", "Request changing the comment in private and public key files", false),
        new("-D", "Download public keys from PKCS#11 shared library", true),
        new("-E", "Hash algorithm used when displaying key fingerprints", true),
        new("-e", "Export OpenSSH key in another format", false),
        new("-F", "Search for the specified hostname in known_hosts", true),
        new("-f", "Filename of the key file", true),
        new("-g", "Use generic DNS format when printing fingerprint resource records", false),
        new("-H", "Hash a known_hosts file", false),
        new("-h", "Create a host certificate instead of a user certificate", false),
        new("-I", "Specify key identity when signing a public key", true),
        new("-i", "Import unencrypted key from another format", false),
        new("-K", "Download resident keys from a FIDO authenticator", false),
        new("-k", "Generate a KRL file", false),
        new("-L", "Print the contents of one or more certificates", false),
        new("-l", "Show fingerprint of specified public key file", false),
        new("-M", "Generate candidate Diffie-Hellman Group Exchange moduli", true),
        new("-m", "Specify key format for conversion or generation", true),
        new("-N", "Provide the new passphrase", true),
        new("-n", "Specify one or more principals for a certificate", true),
        new("-O", "Specify key/value option", true),
        new("-P", "Provide the old passphrase", true),
        new("-p", "Request changing the passphrase of a private key file", false),
        new("-Q", "Test whether keys have been revoked in a KRL", false),
        new("-q", "Silence ssh-keygen", false),
        new("-R", "Remove all keys belonging to hostname from known_hosts", true),
        new("-r", "Print SSHFP fingerprint resource record for hostname", true),
        new("-s", "Certify (sign) a public key using the specified CA key", true),
        new("-t", "Type of key to create", true),
        new("-U", "Indicate that a CA key resides in ssh-agent", false),
        new("-u", "Update a KRL", false),
        new("-V", "Specify validity interval when signing a certificate", true),
        new("-v", "Verbose mode", false),
        new("-w", "Path to FIDO authenticator provider library", true),
        new("-Y", "Perform sshsig signing or verification operations", true),
        new("-y", "Read a private OpenSSH format file and print an OpenSSH public key", false),
        new("-Z", "Specify cipher for encrypting private key file", true),
        new("-z", "Specify serial number embedded in certificate", true)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        Flags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private static readonly (string Name, string ToolTip)[] KeyTypes =
    [
        ("ed25519", "Ed25519 elliptic curve key (recommended)"),
        ("ed25519-sk", "FIDO/U2F hardware-backed Ed25519 key"),
        ("rsa", "RSA key"),
        ("ecdsa", "ECDSA key"),
        ("ecdsa-sk", "FIDO/U2F hardware-backed ECDSA key")
    ];

    private static readonly (string Name, string ToolTip)[] KeyFormats =
    [
        ("RFC4716", "RFC 4716 SSH2 public/private key format"),
        ("PKCS8", "PKCS#8 format"),
        ("PEM", "PEM format")
    ];

    private static readonly string[] HashAlgorithms = ["sha256", "md5"];

    private static readonly (string Name, string ToolTip)[] SshSigOperations =
    [
        ("find-principals", "Find matching principals for a signature"),
        ("match-principals", "Match principals in allowed_signers"),
        ("check-novalidate", "Check signature structure without validating trust"),
        ("sign", "Sign a file or data using an SSH key"),
        ("verify", "Verify a signature against allowed_signers")
    ];

    private readonly SshLocalDiscovery _discovery;

    public SshKeygenCommandHandler(SshLocalDiscovery discovery) => _discovery = discovery;

    public IReadOnlyList<string> CommandNames => ["ssh-keygen", "ssh-keygen.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        OpenSshShared.TryGetOptionSlot(
            context.PrecedingTokens,
            FlagsByName,
            out var pendingOption,
            out var afterDoubleDash,
            out _);

        if (pendingOption is not null)
        {
            switch (pendingOption)
            {
                // Explicitly fail closed on passphrase arguments.
                case "-N":
                case "-P":
                    return [];

                case "-t":
                    return CliFormatting.FilterAndRank(KeyTypes, k => k.Name, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                        .Select(k => new CliCandidate(k.Name, k.Name, k.ToolTip)).ToList();

                case "-m":
                    return CliFormatting.FilterAndRank(KeyFormats, f => f.Name, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                        .Select(f => new CliCandidate(f.Name, f.Name, f.ToolTip)).ToList();

                case "-E":
                    return CliFormatting.FilterAndRank(HashAlgorithms, h => h, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                        .Select(h => new CliCandidate(h, h, "Fingerprint hash algorithm")).ToList();

                case "-Y":
                    return CliFormatting.FilterAndRank(SshSigOperations, op => op.Name, context.ActiveToken, allowSubstring: true)
                        .Select(op => new CliCandidate(op.Name, op.Name, op.ToolTip)).ToList();

                case "-F":
                case "-R":
                    var hostSnapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
                    return OpenSshShared.CompleteHosts(hostSnapshot.KnownHosts, context.ActiveToken, toolTip: "known_hosts entry");

                case "-f":
                    var keySnapshot = _discovery.GetSnapshot(synchronousIfEmpty: context.IsTabCompletion, cancellationToken);
                    return OpenSshShared.CompleteKeyFiles(keySnapshot, context.ActiveToken, context.CurrentDirectory, context.IsTabCompletion);

                default:
                    return [];
            }
        }

        if (!afterDoubleDash && context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return OpenSshShared.CompleteFlags(Flags, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}
