using System.Diagnostics;

namespace UtilitiesCliPredictor;

internal sealed record SshLocalSnapshot(
    string[] ConfigHosts,
    string[] KnownHosts,
    string[] AllHosts,
    string[] KeyFiles);

internal sealed class SshLocalDiscovery
{
    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);
    private const int MaxIncludeDepth = 8;
    private const int MaxIncludeFiles = 64;

    private static readonly HashSet<string> ExcludedSshFileNames = new(StringComparer.OrdinalIgnoreCase)
    {
        "config",
        "known_hosts",
        "known_hosts2",
        "known_hosts.old",
        "authorized_keys",
        "authorized_keys2",
        "environment",
        "rc",
        ".ds_store"
    };

    private volatile SshLocalSnapshot? _cached;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    public void Invalidate()
    {
        _cached = null;
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public SshLocalSnapshot GetSnapshot(bool synchronousIfEmpty, CancellationToken cancellationToken)
    {
        var current = _cached;
        if (current is null && synchronousIfEmpty && !cancellationToken.IsCancellationRequested)
        {
            var fresh = FetchSnapshot();
            _cached = fresh;
            Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
            return fresh;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            TriggerBackgroundRefreshIfNeeded();
        }

        return _cached ?? new SshLocalSnapshot([], [], [], []);
    }

    private void TriggerBackgroundRefreshIfNeeded()
    {
        if (!IsRefreshNeeded())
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
                    _cached = FetchSnapshot();
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"UtilitiesCliPredictor SSH discovery failed: {ex}");
                    _cached ??= new SshLocalSnapshot([], [], [], []);
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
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

    private bool IsRefreshNeeded()
    {
        if (_cached is null)
        {
            return true;
        }

        var timestamp = new DateTime(Interlocked.Read(ref _cacheTimeTicks), DateTimeKind.Utc);
        return DateTime.UtcNow - timestamp > CacheDuration;
    }

    internal static SshLocalSnapshot FetchSnapshot()
    {
        var home = CliFormatting.GetUserHomeDirectory();
        var userSshDir = string.IsNullOrWhiteSpace(home) ? null : Path.Combine(home, ".ssh");
        var systemConfigPath = GetSystemSshConfigPath();
        return FetchSnapshotFromPaths(userSshDir, systemConfigPath);
    }

    internal static SshLocalSnapshot FetchSnapshotFromPaths(string? userSshDir, string? systemConfigPath)
    {
        var configHosts = new List<string>();
        var configHostSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var visitedFiles = new HashSet<string>(
            OperatingSystem.IsWindows() ? StringComparer.OrdinalIgnoreCase : StringComparer.Ordinal);

        if (!string.IsNullOrWhiteSpace(userSshDir))
        {
            var userConfig = Path.Combine(userSshDir, "config");
            ParseSshConfigFile(userConfig, userSshDir, depth: 0, visitedFiles, configHosts, configHostSet);
        }

        if (!string.IsNullOrWhiteSpace(systemConfigPath))
        {
            var systemDir = Path.GetDirectoryName(systemConfigPath) ?? string.Empty;
            ParseSshConfigFile(systemConfigPath, systemDir, depth: 0, visitedFiles, configHosts, configHostSet);
        }

        var knownHosts = new List<string>();
        var knownHostSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (!string.IsNullOrWhiteSpace(userSshDir))
        {
            ParseKnownHostsFile(Path.Combine(userSshDir, "known_hosts"), knownHosts, knownHostSet);
            ParseKnownHostsFile(Path.Combine(userSshDir, "known_hosts2"), knownHosts, knownHostSet);
        }

        var allHosts = new List<string>(configHosts.Count + knownHosts.Count);
        var allHostSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var host in configHosts)
        {
            if (allHostSet.Add(host))
            {
                allHosts.Add(host);
            }
        }

        foreach (var host in knownHosts)
        {
            if (allHostSet.Add(host))
            {
                allHosts.Add(host);
            }
        }

        var keyFiles = DiscoverKeyFileNames(userSshDir);

        return new SshLocalSnapshot(
            ConfigHosts: configHosts.ToArray(),
            KnownHosts: knownHosts.ToArray(),
            AllHosts: allHosts.ToArray(),
            KeyFiles: keyFiles);
    }

    private static string? GetSystemSshConfigPath()
    {
        if (OperatingSystem.IsWindows())
        {
            var programData = Environment.GetEnvironmentVariable("ProgramData");
            return string.IsNullOrWhiteSpace(programData)
                ? null
                : Path.Combine(programData, "ssh", "ssh_config");
        }

        return "/etc/ssh/ssh_config";
    }

    private static void ParseSshConfigFile(
        string filePath,
        string baseDirectory,
        int depth,
        HashSet<string> visitedFiles,
        List<string> results,
        HashSet<string> seen)
    {
        if (depth > MaxIncludeDepth || visitedFiles.Count >= MaxIncludeFiles)
        {
            return;
        }

        string fullPath;
        try
        {
            fullPath = Path.GetFullPath(filePath);
        }
        catch
        {
            return;
        }

        if (!visitedFiles.Add(fullPath) || !File.Exists(fullPath))
        {
            return;
        }

        IEnumerable<string> lines;
        try
        {
            lines = File.ReadLines(fullPath);
        }
        catch
        {
            return;
        }

        foreach (var rawLine in lines)
        {
            var line = StripComment(rawLine).Trim();
            if (line.Length == 0)
            {
                continue;
            }

            if (!TrySplitDirective(line, out var keyword, out var arguments))
            {
                continue;
            }

            if (string.Equals(keyword, "Host", StringComparison.OrdinalIgnoreCase))
            {
                foreach (var pattern in TokenizeSshArguments(arguments))
                {
                    if (IsConcreteHostPattern(pattern) && seen.Add(pattern))
                    {
                        results.Add(pattern);
                    }
                }
            }
            else if (string.Equals(keyword, "Include", StringComparison.OrdinalIgnoreCase))
            {
                foreach (var includeSpec in TokenizeSshArguments(arguments))
                {
                    foreach (var includedFile in ResolveIncludePaths(includeSpec, baseDirectory))
                    {
                        ParseSshConfigFile(includedFile, baseDirectory, depth + 1, visitedFiles, results, seen);
                    }
                }
            }
        }
    }

    private static IEnumerable<string> ResolveIncludePaths(string includeSpec, string baseDirectory)
    {
        if (string.IsNullOrWhiteSpace(includeSpec))
        {
            yield break;
        }

        var expanded = CliFormatting.ExpandTildePath(includeSpec, out _);
        string candidatePath;
        try
        {
            candidatePath = Path.IsPathRooted(expanded)
                ? expanded
                : Path.Combine(baseDirectory, expanded);
        }
        catch
        {
            yield break;
        }

        if (!candidatePath.Contains('*') && !candidatePath.Contains('?'))
        {
            if (File.Exists(candidatePath))
            {
                yield return candidatePath;
            }

            yield break;
        }

        var directory = Path.GetDirectoryName(candidatePath);
        var pattern = Path.GetFileName(candidatePath);
        if (string.IsNullOrWhiteSpace(directory) ||
            string.IsNullOrWhiteSpace(pattern) ||
            directory.Contains('*') ||
            directory.Contains('?') ||
            !Directory.Exists(directory))
        {
            yield break;
        }

        string[] matches;
        try
        {
            matches = Directory.GetFiles(directory, pattern, SearchOption.TopDirectoryOnly);
            Array.Sort(matches, StringComparer.OrdinalIgnoreCase);
        }
        catch
        {
            yield break;
        }

        foreach (var match in matches)
        {
            yield return match;
        }
    }

    private static void ParseKnownHostsFile(string filePath, List<string> results, HashSet<string> seen)
    {
        if (!File.Exists(filePath))
        {
            return;
        }

        IEnumerable<string> lines;
        try
        {
            lines = File.ReadLines(filePath);
        }
        catch
        {
            return;
        }

        foreach (var rawLine in lines)
        {
            var line = rawLine.Trim();
            if (line.Length == 0 || line[0] == '#')
            {
                continue;
            }

            var fields = line.Split([' ', '\t'], StringSplitOptions.RemoveEmptyEntries);
            if (fields.Length < 2)
            {
                continue;
            }

            var hostFieldIndex = 0;
            if (fields[0].StartsWith("@", StringComparison.Ordinal))
            {
                if (fields.Length < 3)
                {
                    continue;
                }

                hostFieldIndex = 1;
            }

            var hostField = fields[hostFieldIndex];
            // Skip hashed known_hosts entries (e.g., |1|salt|hash).
            if (hostField.StartsWith("|", StringComparison.Ordinal))
            {
                continue;
            }

            foreach (var rawEntry in hostField.Split(',', StringSplitOptions.RemoveEmptyEntries))
            {
                var entry = rawEntry.Trim();
                if (entry.Length == 0)
                {
                    continue;
                }

                // Extract hostname from [hostname]:port syntax.
                if (entry[0] == '[')
                {
                    var closeBracket = entry.IndexOf(']');
                    if (closeBracket <= 1)
                    {
                        continue;
                    }

                    entry = entry[1..closeBracket];
                }

                if (IsConcreteHostPattern(entry) && seen.Add(entry))
                {
                    results.Add(entry);
                }
            }
        }
    }

    private static string[] DiscoverKeyFileNames(string? userSshDir)
    {
        if (string.IsNullOrWhiteSpace(userSshDir) || !Directory.Exists(userSshDir))
        {
            return [];
        }

        try
        {
            var keys = new List<string>();
            foreach (var filePath in Directory.EnumerateFiles(userSshDir, "*", SearchOption.TopDirectoryOnly))
            {
                var fileName = Path.GetFileName(filePath);
                if (string.IsNullOrWhiteSpace(fileName) ||
                    ExcludedSshFileNames.Contains(fileName) ||
                    fileName.StartsWith(".", StringComparison.Ordinal) ||
                    fileName.EndsWith(".pub", StringComparison.OrdinalIgnoreCase) ||
                    fileName.EndsWith(".old", StringComparison.OrdinalIgnoreCase) ||
                    fileName.EndsWith(".bak", StringComparison.OrdinalIgnoreCase) ||
                    fileName.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase) ||
                    fileName.EndsWith(".conf", StringComparison.OrdinalIgnoreCase) ||
                    fileName.StartsWith("config.", StringComparison.OrdinalIgnoreCase) ||
                    fileName.StartsWith("known_hosts", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                keys.Add($"~/.ssh/{fileName}");
            }

            keys.Sort(StringComparer.OrdinalIgnoreCase);
            return keys.ToArray();
        }
        catch
        {
            return [];
        }
    }

    private static string StripComment(string line)
    {
        var inQuotes = false;
        for (var i = 0; i < line.Length; i++)
        {
            var ch = line[i];
            if (ch == '"')
            {
                inQuotes = !inQuotes;
            }
            else if (ch == '#' && !inQuotes)
            {
                return line[..i];
            }
        }

        return line;
    }

    private static bool TrySplitDirective(string line, out string keyword, out string arguments)
    {
        keyword = string.Empty;
        arguments = string.Empty;

        var separatorIndex = -1;
        for (var i = 0; i < line.Length; i++)
        {
            if (char.IsWhiteSpace(line[i]) || line[i] == '=')
            {
                separatorIndex = i;
                break;
            }
        }

        if (separatorIndex <= 0)
        {
            return false;
        }

        keyword = line[..separatorIndex];
        var rest = line[(separatorIndex + 1)..].TrimStart();
        if (rest.StartsWith("=", StringComparison.Ordinal))
        {
            rest = rest[1..].TrimStart();
        }

        arguments = rest;
        return arguments.Length > 0;
    }

    private static IEnumerable<string> TokenizeSshArguments(string arguments)
    {
        var current = new System.Text.StringBuilder();
        var inQuotes = false;

        foreach (var ch in arguments)
        {
            if (ch == '"')
            {
                inQuotes = !inQuotes;
                continue;
            }

            if (char.IsWhiteSpace(ch) && !inQuotes)
            {
                if (current.Length > 0)
                {
                    yield return current.ToString();
                    current.Clear();
                }

                continue;
            }

            current.Append(ch);
        }

        if (current.Length > 0)
        {
            yield return current.ToString();
        }
    }

    private static bool IsConcreteHostPattern(string pattern) =>
        !string.IsNullOrWhiteSpace(pattern) &&
        !pattern.StartsWith("!", StringComparison.Ordinal) &&
        !pattern.Contains('*') &&
        !pattern.Contains('?');
}
