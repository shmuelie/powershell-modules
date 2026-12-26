using System.Management.Automation;

namespace UtilitiesCliPredictor;

internal sealed class TarCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Flags =
    [
        new("-c", "Create a new archive", false),
        new("--create", "Create a new archive", false),
        new("-x", "Extract files from an archive", false),
        new("--extract", "Extract files from an archive", false),
        new("-t", "List the contents of an archive", false),
        new("--list", "List the contents of an archive", false),
        new("-r", "Append files to the end of an archive", false),
        new("--append", "Append files to the end of an archive", false),
        new("-u", "Only append files newer than copy in archive", false),
        new("--update", "Only append files newer than copy in archive", false),
        new("-z", "Filter archive through gzip", false),
        new("--gzip", "Filter archive through gzip", false),
        new("-j", "Filter archive through bzip2", false),
        new("--bzip2", "Filter archive through bzip2", false),
        new("-J", "Filter archive through xz", false),
        new("--xz", "Filter archive through xz", false),
        new("-a", "Use archive suffix to determine compression program", false),
        new("--auto-compress", "Use archive suffix to determine compression program", false),
        new("-v", "Verbosely list files processed", false),
        new("--verbose", "Verbosely list files processed", false),
        new("-f", "Use archive file", true),
        new("--file", "Use archive file", true),
        new("-C", "Change to directory before performing operations", true),
        new("--directory", "Change to directory before performing operations", true),
        new("-k", "Do not replace existing files when extracting", false),
        new("--keep-old-files", "Do not replace existing files when extracting", false),
        new("-p", "Extract information about file permissions", false),
        new("--preserve-permissions", "Extract information about file permissions", false),
        new("-O", "Extract files to standard output", false),
        new("--to-stdout", "Extract files to standard output", false),
        new("-T", "Get names to extract or create from file", true),
        new("--files-from", "Get names to extract or create from file", true),
        new("-X", "Exclude patterns listed in file", true),
        new("--exclude-from", "Exclude patterns listed in file", true),
        new("--strip-components", "Strip NUMBER leading components from file names on extraction", true),
        new("--exclude", "Exclude files matching pattern", true),
        new("--wildcards", "Use wildcards for exclusion/matching", false),
        new("--format", "Create archive of the given format", true),
        new("--numeric-owner", "Always use numbers for user/group names", false),
        new("--no-same-owner", "Extract files as yourself", false),
        new("--help", "Display help text", false),
        new("--version", "Display version information", false)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        Flags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private static readonly string[] ArchiveExtensions =
    [
        ".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz2", ".tar.xz", ".txz", ".zip"
    ];

    private static readonly (string Name, string ToolTip)[] ArchiveFormats =
    [
        ("pax", "POSIX.1-2001 pax format"),
        ("ustar", "POSIX.1-1988 ustar format"),
        ("gnutar", "GNU tar format"),
        ("v7", "Old V7 tar format"),
        ("zip", "ZIP format (supported by bsdtar)")
    ];

    public IReadOnlyList<string> CommandNames => ["tar", "tar.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        string? pendingOption = null;
        var afterDoubleDash = false;

        foreach (var token in context.PrecedingTokens)
        {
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
                if (token.Value.StartsWith("--", StringComparison.Ordinal))
                {
                    if (!token.Value.Contains('=') &&
                        FlagsByName.TryGetValue(token.Value, out var longFlag) &&
                        longFlag.TakesValue)
                    {
                        pendingOption = longFlag.Name;
                    }

                    continue;
                }

                // Walk bundled short flags (e.g., -xzf, -czf, -xvf).
                for (var i = 1; i < token.Value.Length; i++)
                {
                    var shortFlag = $"-{token.Value[i]}";
                    if (FlagsByName.TryGetValue(shortFlag, out var shortSpec) && shortSpec.TakesValue)
                    {
                        if (i == token.Value.Length - 1)
                        {
                            pendingOption = shortSpec.Name;
                        }

                        break;
                    }
                }
            }
        }

        if (!afterDoubleDash && context.ActiveToken.StartsWith("--format=", StringComparison.OrdinalIgnoreCase))
        {
            var valueFilter = context.ActiveToken["--format=".Length..];
            return CliFormatting.FilterAndRank(ArchiveFormats, f => f.Name, valueFilter, allowSubstring: !context.IsTabCompletion)
                .Select(f => new CliCandidate($"--format={f.Name}", f.Name, f.ToolTip))
                .ToList();
        }

        if (pendingOption is not null)
        {
            return pendingOption switch
            {
                "-f" or "--file" => context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory, preferredExtensions: ArchiveExtensions)
                    : [],
                "-C" or "--directory" => context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory, directoriesOnly: true)
                    : [],
                "-T" or "--files-from" or "-X" or "--exclude-from" => context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory)
                    : [],
                "--format" => CliFormatting.FilterAndRank(ArchiveFormats, f => f.Name, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(f => new CliCandidate(f.Name, f.Name, f.ToolTip))
                    .ToList(),
                _ => []
            };
        }

        if (!afterDoubleDash && (context.ActiveToken.StartsWith("-", StringComparison.Ordinal) ||
            (context.PrecedingTokens.Count == 0 && string.IsNullOrEmpty(context.ActiveToken))))
        {
            return OpenSshShared.CompleteFlags(Flags, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}

internal sealed class CurlCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Flags =
    [
        new("-X", "Specify HTTP request method", true),
        new("--request", "Specify HTTP request method", true),
        new("-H", "Pass custom HTTP header to server", true),
        new("--header", "Pass custom HTTP header to server", true),
        new("-d", "HTTP POST data", true),
        new("--data", "HTTP POST data", true),
        new("--data-raw", "HTTP POST data, '@' allowed", true),
        new("--data-binary", "HTTP POST binary data", true),
        new("--data-urlencode", "HTTP POST data URL encoded", true),
        new("--json", "HTTP POST JSON with Content-Type and Accept headers", true),
        new("-F", "Specify multipart MIME data", true),
        new("--form", "Specify multipart MIME data", true),
        new("-o", "Write output to file instead of stdout", true),
        new("--output", "Write output to file instead of stdout", true),
        new("-O", "Write output to local file named like remote file", false),
        new("--remote-name", "Write output to local file named like remote file", false),
        new("-L", "Follow redirects", false),
        new("--location", "Follow redirects", false),
        new("-I", "Show document info only (HEAD request)", false),
        new("--head", "Show document info only (HEAD request)", false),
        new("-i", "Include protocol response headers in the output", false),
        new("--include", "Include protocol response headers in the output", false),
        new("-s", "Silent mode", false),
        new("--silent", "Silent mode", false),
        new("-S", "Show error even when -s is used", false),
        new("--show-error", "Show error even when -s is used", false),
        new("-f", "Fail fast with no output on HTTP errors", false),
        new("--fail", "Fail fast with no output on HTTP errors", false),
        new("--fail-with-body", "Fail on HTTP errors but save the body", false),
        new("-v", "Verbose operation", false),
        new("--verbose", "Verbose operation", false),
        new("-k", "Allow insecure server connections", false),
        new("--insecure", "Allow insecure server connections", false),
        new("-u", "Server user and password", true),
        new("--user", "Server user and password", true),
        new("-U", "Proxy user and password", true),
        new("--proxy-user", "Proxy user and password", true),
        new("--oauth2-bearer", "OAuth 2 Bearer Token", true),
        new("-A", "Send User-Agent to server", true),
        new("--user-agent", "Send User-Agent to server", true),
        new("-b", "Send cookies from string/file", true),
        new("--cookie", "Send cookies from string/file", true),
        new("-c", "Write cookies to file after operation", true),
        new("--cookie-jar", "Write cookies to file after operation", true),
        new("-K", "Read config from a file", true),
        new("--config", "Read config from a file", true),
        new("-w", "Use output FORMAT after completion", true),
        new("--write-out", "Use output FORMAT after completion", true),
        new("-e", "Referer URL", true),
        new("--referer", "Referer URL", true),
        new("-G", "Put the post data in the URL and use GET", false),
        new("--get", "Put the post data in the URL and use GET", false),
        new("-x", "Use this proxy", true),
        new("--proxy", "Use this proxy", true),
        new("--cacert", "CA certificate file to verify peer against", true),
        new("--cert", "Client certificate file", true),
        new("--key", "Private key file name", true),
        new("--connect-timeout", "Maximum time allowed for connection", true),
        new("--max-time", "Maximum time allowed for transfer", true),
        new("--retry", "Retry request if transient problems occur", true),
        new("--resolve", "Resolve host+port to this address", true),
        new("--compressed", "Request compressed response", false),
        new("--http1.1", "Use HTTP 1.1", false),
        new("--http2", "Use HTTP 2", false),
        new("--http3", "Use HTTP 3", false),
        new("--tlsv1.2", "Use TLSv1.2 or greater", false),
        new("--tlsv1.3", "Use TLSv1.3 or greater", false),
        new("--help", "Display help text", false),
        new("--version", "Show version number and quit", false)
    ];

    private static readonly Dictionary<string, FlagSpec> FlagsByName =
        Flags.ToDictionary(f => f.Name, StringComparer.Ordinal);

    private static readonly string[] HttpMethods =
    [
        "GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"
    ];

    private static readonly (string Header, string ToolTip)[] CommonHeaders =
    [
        ("Accept: application/json", "Request JSON response"),
        ("Accept: ", "Media types accepted by client"),
        ("Authorization: Bearer ", "Bearer token authorization header"),
        ("Content-Type: application/json", "JSON request body media type"),
        ("Content-Type: ", "Request body media type"),
        ("User-Agent: ", "Client user agent string"),
        ("Cache-Control: no-cache", "Control caching behavior"),
        ("If-None-Match: ", "Conditional ETag header"),
        ("X-Requested-With: ", "Custom client request marker")
    ];

    private static readonly HashSet<string> FileFlags = new(StringComparer.Ordinal)
    {
        "-o", "--output",
        "-K", "--config",
        "-b", "--cookie",
        "-c", "--cookie-jar",
        "--cacert", "--cert", "--key"
    };

    private static readonly HashSet<string> DataFlags = new(StringComparer.Ordinal)
    {
        "-d", "--data", "--data-binary", "--data-urlencode", "--json"
    };

    private static readonly HashSet<string> SecretFlags = new(StringComparer.Ordinal)
    {
        "-u", "--user", "-U", "--proxy-user", "--oauth2-bearer"
    };

    public IReadOnlyList<string> CommandNames => ["curl", "curl.exe"];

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
            // Never suggest or cache credentials or bearer tokens.
            if (SecretFlags.Contains(pendingOption))
            {
                return [];
            }

            if (pendingOption is "-X" or "--request")
            {
                return CliFormatting.FilterAndRank(HttpMethods, m => m, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(m => new CliCandidate(m, m, "HTTP request method"))
                    .ToList();
            }

            if (pendingOption is "-H" or "--header")
            {
                return CliFormatting.FilterAndRank(CommonHeaders, h => h.Header, context.ActiveToken, allowSubstring: true)
                    .Select(h => new CliCandidate(h.Header, h.Header, h.ToolTip))
                    .ToList();
            }

            if (FileFlags.Contains(pendingOption))
            {
                return context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory)
                    : [];
            }

            if (DataFlags.Contains(pendingOption) &&
                context.IsTabCompletion &&
                context.ActiveToken.StartsWith("@", StringComparison.Ordinal))
            {
                var fileMatches = CliFormatting.CompleteLocalPaths(context.ActiveToken[1..], context.CurrentDirectory);
                return fileMatches.Select(f => new CliCandidate(
                    CompletionText: $"@{f.CompletionText}",
                    ListItemText: f.ListItemText,
                    ToolTip: $"File payload (@{f.CompletionText})",
                    ResultType: f.ResultType)).ToList();
            }

            return [];
        }

        if (!afterDoubleDash && context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return OpenSshShared.CompleteFlags(Flags, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}
