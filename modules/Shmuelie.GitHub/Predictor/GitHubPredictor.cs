using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Text.Json;

namespace GitHubPredictor;

public sealed class GitHubCommandPredictor : ICommandPredictor
{
    private enum SlotKind
    {
        None,
        Account,
        Hostname,
        Branch,
        NativeSubcommand,
        NativeAction
    }

    private readonly record struct SuggestionSlot(SlotKind Kind, string Prefix, string Partial, string ContextKey = "");

    private sealed record CachedMetadata(string[] Accounts, string[] Hostnames, string[] Branches);

    internal static readonly Guid PredictorId = new("4b8c7d2e-91a3-4f6c-b5e0-2d9f8a1c6e43");

    private static readonly HashSet<string> GitHubCmdlets = new(StringComparer.OrdinalIgnoreCase)
    {
        "Get-GitHubAccount",
        "Switch-GitHubAccount",
        "Get-GitHubRepository",
        "Get-GitHubFork",
        "Sync-GitHubFork",
        "Get-GitHubIssue",
        "New-GitHubIssue",
        "Set-GitHubIssue",
        "Close-GitHubIssue",
        "Get-GitHubLabel",
        "Set-GitHubLabel",
        "Get-GitHubMilestone",
        "Get-GitHubPullRequest",
        "New-GitHubPullRequest",
        "Set-GitHubPullRequest",
        "Get-GitHubPullRequestCheck",
        "Merge-GitHubPullRequest",
        "Close-GitHubPullRequest",
        "Get-GitHubRelease",
        "New-GitHubRelease",
        "Remove-GitHubRelease",
        "Get-GitHubWorkflow",
        "Get-GitHubWorkflowRun",
        "Start-GitHubWorkflow",
        "Restart-GitHubWorkflowRun"
    };

    private static readonly string[] NativeTopLevelCommands =
    [
        "api", "auth", "browse", "cache", "config", "extension",
        "gist", "issue", "label", "pr", "release", "repo",
        "run", "search", "secret", "status", "variable", "workflow"
    ];

    private static readonly IReadOnlyDictionary<string, string[]> NativeSubcommandActions =
        new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase)
        {
            ["auth"] = ["login", "logout", "refresh", "setup-git", "status", "switch", "token"],
            ["issue"] = ["close", "comment", "create", "delete", "develop", "edit", "list", "lock", "pin", "reopen", "status", "transfer", "unlock", "unpin", "view"],
            ["pr"] = ["checkout", "checks", "close", "comment", "create", "diff", "edit", "list", "lock", "merge", "ready", "reopen", "review", "status", "unlock", "update-branch", "view"],
            ["repo"] = ["archive", "clone", "create", "delete", "deploy-key", "edit", "fork", "list", "rename", "set-default", "sync", "unarchive", "view"],
            ["release"] = ["create", "delete", "delete-asset", "download", "edit", "list", "upload", "verify", "verify-asset", "view"],
            ["run"] = ["cancel", "delete", "download", "list", "rerun", "view", "watch"],
            ["workflow"] = ["disable", "enable", "list", "run", "view"],
            ["label"] = ["clone", "create", "delete", "edit", "list"],
            ["cache"] = ["delete", "list"],
            ["search"] = ["code", "commits", "issues", "prs", "repos"]
        };

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(60);
    private static readonly TimeSpan CommandTimeout = TimeSpan.FromSeconds(4);

    private volatile CachedMetadata _cache = new([], ["github.com"], []);
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static GitHubCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "GitHub";
    public string Description => "Suggests GitHub CLI subcommands, authenticated accounts, hosts, and branches for Shmuelie.GitHub and gh.";

    public static void InvalidateCache()
    {
        if (Instance is { } instance)
        {
            Interlocked.Exchange(ref instance._cacheTimeTicks, DateTime.MinValue.Ticks);
        }
    }

    public void SetCachedMetadataForTesting(string[]? accounts, string[]? hostnames, string[]? branches)
    {
        _cache = new CachedMetadata(
            accounts ?? [],
            hostnames ?? ["github.com"],
            branches ?? []);
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        var input = context.InputAst?.Extent.Text;
        if (string.IsNullOrWhiteSpace(input))
        {
            return default;
        }

        if (!TryGetSuggestionSlot(context.InputAst, input, out var slot))
        {
            return default;
        }

        if (slot.Partial.StartsWith("-", StringComparison.Ordinal))
        {
            return default;
        }

        if (slot.Kind is SlotKind.Account or SlotKind.Hostname or SlotKind.Branch && !cancellationToken.IsCancellationRequested)
        {
            QueueCacheRefreshIfExpired();
        }

        var candidates = GetCandidatesForSlot(slot);
        if (candidates.Length == 0)
        {
            return default;
        }

        var suggestions = new List<PredictiveSuggestion>();
        foreach (var candidate in candidates)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (slot.Partial.Length == 0 || candidate.Contains(slot.Partial, StringComparison.OrdinalIgnoreCase))
            {
                var formatted = slot.Kind is SlotKind.NativeSubcommand or SlotKind.NativeAction
                    ? candidate
                    : FormatLiteralArgument(candidate);
                suggestions.Add(new PredictiveSuggestion($"{slot.Prefix}{formatted}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private string[] GetCandidatesForSlot(SuggestionSlot slot)
    {
        var snapshot = _cache;
        return slot.Kind switch
        {
            SlotKind.Account => snapshot.Accounts,
            SlotKind.Hostname => snapshot.Hostnames,
            SlotKind.Branch => snapshot.Branches,
            SlotKind.NativeSubcommand => NativeTopLevelCommands,
            SlotKind.NativeAction => NativeSubcommandActions.TryGetValue(slot.ContextKey, out var actions) ? actions : [],
            _ => []
        };
    }

    private void QueueCacheRefreshIfExpired()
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

        _ = Task.Run(() =>
        {
            try
            {
                var (accounts, hostnames) = FetchAccountsAndHosts();
                var branches = FetchLocalGitBranches();
                _cache = new CachedMetadata(accounts, hostnames, branches);
                Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
            }
            catch
            {
                // Fail closed on missing CLI, auth, or parser failures.
            }
            finally
            {
                Interlocked.Exchange(ref _refreshing, 0);
            }
        });
    }

    internal static (string[] Accounts, string[] Hostnames) ParseAuthStatusJson(string? json)
    {
        if (string.IsNullOrWhiteSpace(json))
        {
            return ([], ["github.com"]);
        }

        try
        {
            using var document = JsonDocument.Parse(json);
            if (!document.RootElement.TryGetProperty("hosts", out var hostsElement) ||
                hostsElement.ValueKind != JsonValueKind.Object)
            {
                return ([], ["github.com"]);
            }

            var accounts = new List<string>();
            var seenAccounts = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var hosts = new List<string>();
            var seenHosts = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var hostProperty in hostsElement.EnumerateObject())
            {
                if (!string.IsNullOrWhiteSpace(hostProperty.Name) && seenHosts.Add(hostProperty.Name))
                {
                    hosts.Add(hostProperty.Name);
                }

                if (hostProperty.Value.ValueKind != JsonValueKind.Array)
                {
                    continue;
                }

                foreach (var accountEntry in hostProperty.Value.EnumerateArray())
                {
                    if (accountEntry.ValueKind != JsonValueKind.Object)
                    {
                        continue;
                    }

                    if (accountEntry.TryGetProperty("state", out var stateEl) &&
                        stateEl.ValueKind == JsonValueKind.String &&
                        !string.Equals(stateEl.GetString(), "success", StringComparison.OrdinalIgnoreCase))
                    {
                        continue;
                    }

                    if (accountEntry.TryGetProperty("login", out var loginEl) &&
                        loginEl.ValueKind == JsonValueKind.String)
                    {
                        var login = loginEl.GetString();
                        if (!string.IsNullOrWhiteSpace(login) && seenAccounts.Add(login))
                        {
                            accounts.Add(login);
                        }
                    }
                }
            }

            if (hosts.Count == 0)
            {
                hosts.Add("github.com");
            }

            return (accounts.ToArray(), hosts.ToArray());
        }
        catch
        {
            return ([], ["github.com"]);
        }
    }

    private static (string[] Accounts, string[] Hostnames) FetchAccountsAndHosts()
    {
        var ghPath = TryResolveExecutable("gh");
        if (ghPath is null)
        {
            return ([], ["github.com"]);
        }

        var output = RunReadOnlyCommand(ghPath, ["auth", "status", "--json", "hosts"]);
        return ParseAuthStatusJson(output);
    }

    private static string[] FetchLocalGitBranches()
    {
        var gitPath = TryResolveExecutable("git");
        if (gitPath is null)
        {
            return [];
        }

        var output = RunReadOnlyCommand(gitPath, ["for-each-ref", "--format=%(refname:short)", "refs/heads"]);
        if (string.IsNullOrWhiteSpace(output))
        {
            return [];
        }

        var branches = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using var reader = new StringReader(output);
        while (reader.ReadLine() is { } line)
        {
            var trimmed = line.Trim();
            if (trimmed.Length > 0 && seen.Add(trimmed))
            {
                branches.Add(trimmed);
            }
        }

        return branches.ToArray();
    }

    private static string? RunReadOnlyCommand(string executablePath, string[] arguments)
    {
        try
        {
            var startInfo = new ProcessStartInfo(executablePath)
            {
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                RedirectStandardInput = true,
                CreateNoWindow = true
            };
            foreach (var arg in arguments)
            {
                startInfo.ArgumentList.Add(arg);
            }

            using var process = Process.Start(startInfo);
            if (process is null)
            {
                return null;
            }

            process.StandardInput.Close();
            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();

            if (!process.WaitForExit((int)CommandTimeout.TotalMilliseconds))
            {
                try
                {
                    process.Kill(entireProcessTree: true);
                }
                catch
                {
                }

                _ = Task.WaitAll([stdoutTask, stderrTask], (int)CommandTimeout.TotalMilliseconds);
                return null;
            }

            if (!Task.WaitAll([stdoutTask, stderrTask], (int)CommandTimeout.TotalMilliseconds))
            {
                return null;
            }

            return stdoutTask.Result;
        }
        catch
        {
            return null;
        }
    }

    private static string? TryResolveExecutable(string baseName)
    {
        var path = Environment.GetEnvironmentVariable("PATH");
        if (string.IsNullOrWhiteSpace(path))
        {
            return null;
        }

        foreach (var rawSegment in path.Split(Path.PathSeparator))
        {
            var segment = rawSegment.Trim().Trim('"');
            if (segment.Length == 0)
            {
                continue;
            }

            var candidate = OperatingSystem.IsWindows()
                ? Path.Combine(segment, $"{baseName}.exe")
                : Path.Combine(segment, baseName);
            if (File.Exists(candidate))
            {
                return candidate;
            }
        }

        return null;
    }

    private static bool TryGetSuggestionSlot(Ast? inputAst, string input, out SuggestionSlot slot)
    {
        slot = default;
        if (inputAst is not ScriptBlockAst { EndBlock.Statements.Count: 1 } scriptBlockAst)
        {
            return false;
        }

        if (scriptBlockAst.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipelineAst)
        {
            return false;
        }

        if (pipelineAst.PipelineElements[0] is not CommandAst commandAst ||
            commandAst.Redirections.Count != 0 ||
            commandAst.CommandElements.Count == 0)
        {
            return false;
        }

        if (commandAst.CommandElements[0] is not StringConstantExpressionAst commandNameAst)
        {
            return false;
        }

        var commandName = commandNameAst.Value;
        if (string.Equals(commandName, "gh", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(commandName, "gh.exe", StringComparison.OrdinalIgnoreCase))
        {
            return TryResolveNativeSlot(commandAst, input, out slot);
        }

        if (GitHubCmdlets.Contains(commandName))
        {
            return TryResolveCmdletSlot(commandAst, input, out slot);
        }

        return false;
    }

    private static bool TryResolveNativeSlot(CommandAst commandAst, string input, out SuggestionSlot slot)
    {
        slot = default;
        var elements = commandAst.CommandElements;
        if (elements.Count == 1)
        {
            slot = InputEndsWithWhitespace(input)
                ? new SuggestionSlot(SlotKind.NativeSubcommand, input, string.Empty)
                : new SuggestionSlot(SlotKind.NativeSubcommand, $"{input} ", string.Empty);
            return true;
        }

        // Check native --user / -u or --hostname / -h flag slots
        var lastIndex = elements.Count - 1;
        var lastElement = elements[lastIndex];
        var lastText = lastElement.Extent.Text;

        if (IsNativeFlag(lastText, "--user", "-u"))
        {
            slot = InputEndsWithWhitespace(input)
                ? new SuggestionSlot(SlotKind.Account, input, string.Empty)
                : new SuggestionSlot(SlotKind.Account, $"{input} ", string.Empty);
            return true;
        }

        if (IsNativeFlag(lastText, "--hostname", "-h"))
        {
            slot = InputEndsWithWhitespace(input)
                ? new SuggestionSlot(SlotKind.Hostname, input, string.Empty)
                : new SuggestionSlot(SlotKind.Hostname, $"{input} ", string.Empty);
            return true;
        }

        if (lastIndex >= 2 && lastElement is StringConstantExpressionAst lastLiteral)
        {
            var prevText = elements[lastIndex - 1].Extent.Text;
            if (IsNativeFlag(prevText, "--user", "-u") &&
                TryCreateSlotForLiteral(lastLiteral, input, SlotKind.Account, out slot))
            {
                return true;
            }

            if (IsNativeFlag(prevText, "--hostname", "-h") &&
                TryCreateSlotForLiteral(lastLiteral, input, SlotKind.Hostname, out slot))
            {
                return true;
            }
        }

        // Positional subcommand / action prediction
        if (elements.Count == 2 && elements[1] is StringConstantExpressionAst subAst)
        {
            if (InputEndsWithWhitespace(input))
            {
                if (NativeSubcommandActions.ContainsKey(subAst.Value))
                {
                    slot = new SuggestionSlot(SlotKind.NativeAction, input, string.Empty, subAst.Value);
                    return true;
                }

                return false;
            }

            return TryCreateSlotForLiteral(subAst, input, SlotKind.NativeSubcommand, out slot);
        }

        if (elements.Count == 3 &&
            elements[1] is StringConstantExpressionAst parentSub &&
            NativeSubcommandActions.ContainsKey(parentSub.Value) &&
            elements[2] is StringConstantExpressionAst actionAst &&
            !InputEndsWithWhitespace(input))
        {
            return TryCreateSlotForLiteral(actionAst, input, SlotKind.NativeAction, out slot, parentSub.Value);
        }

        return false;
    }

    private static bool IsNativeFlag(string text, string longFlag, string shortFlag) =>
        string.Equals(text, longFlag, StringComparison.OrdinalIgnoreCase) ||
        string.Equals(text, shortFlag, StringComparison.Ordinal);

    private static bool TryResolveCmdletSlot(CommandAst commandAst, string input, out SuggestionSlot slot)
    {
        slot = default;
        var elements = commandAst.CommandElements;
        if (elements.Count < 2)
        {
            return false;
        }

        var lastIndex = elements.Count - 1;
        var last = elements[lastIndex];

        if (last is CommandParameterAst lastParam)
        {
            var kind = MapParameterToSlotKind(lastParam.ParameterName);
            if (kind == SlotKind.None)
            {
                return false;
            }

            if (lastParam.Argument is not null)
            {
                return lastParam.Argument is StringConstantExpressionAst inlineLit &&
                    TryCreateSlotForLiteral(inlineLit, input, kind, out slot);
            }

            slot = InputEndsWithWhitespace(input) || HasOnlyTrailingWhitespace(input, lastParam.Extent.EndOffset)
                ? new SuggestionSlot(kind, input, string.Empty)
                : new SuggestionSlot(kind, $"{input} ", string.Empty);
            return true;
        }

        if (last is StringConstantExpressionAst valueLiteral &&
            lastIndex >= 2 &&
            elements[lastIndex - 1] is CommandParameterAst prevParam &&
            prevParam.Argument is null)
        {
            var kind = MapParameterToSlotKind(prevParam.ParameterName);
            if (kind != SlotKind.None && !InputEndsWithWhitespace(input))
            {
                return TryCreateSlotForLiteral(valueLiteral, input, kind, out slot);
            }
        }

        return false;
    }

    private static SlotKind MapParameterToSlotKind(string parameterName)
    {
        if (string.Equals(parameterName, "Account", StringComparison.OrdinalIgnoreCase))
        {
            return SlotKind.Account;
        }

        if (string.Equals(parameterName, "Hostname", StringComparison.OrdinalIgnoreCase))
        {
            return SlotKind.Hostname;
        }

        if (string.Equals(parameterName, "Branch", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(parameterName, "Base", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(parameterName, "Head", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(parameterName, "Ref", StringComparison.OrdinalIgnoreCase))
        {
            return SlotKind.Branch;
        }

        return SlotKind.None;
    }

    private static bool TryCreateSlotForLiteral(
        StringConstantExpressionAst literal,
        string input,
        SlotKind kind,
        out SuggestionSlot slot,
        string contextKey = "")
    {
        slot = default;
        var startOffset = literal.Extent.StartOffset;
        var endOffset = literal.Extent.EndOffset;
        if (startOffset < 0 || endOffset < startOffset || endOffset > input.Length)
        {
            return false;
        }

        slot = new SuggestionSlot(kind, input[..startOffset], literal.Value, contextKey);
        return true;
    }

    private static bool InputEndsWithWhitespace(string value) =>
        value.Length > 0 && char.IsWhiteSpace(value[^1]);

    private static bool HasOnlyTrailingWhitespace(string value, int offset)
    {
        if (offset >= value.Length)
        {
            return false;
        }

        for (var index = offset; index < value.Length; index++)
        {
            if (!char.IsWhiteSpace(value[index]))
            {
                return false;
            }
        }

        return true;
    }

    public static string FormatLiteralArgument(string argument)
    {
        var ast = Parser.ParseInput($"_ {argument}", out _, out var errors);
        if (errors.Length == 0 &&
            ast.EndBlock.Statements.Count == 1 &&
            ast.EndBlock.Statements[0] is PipelineAst { PipelineElements.Count: 1 } pipeline &&
            pipeline.PipelineElements[0] is CommandAst { CommandElements.Count: 2, Redirections.Count: 0 } command &&
            command.CommandElements[1] is StringConstantExpressionAst { StringConstantType: StringConstantType.BareWord } literal &&
            string.Equals(literal.Value, argument, StringComparison.Ordinal))
        {
            return argument;
        }

        return $"'{CodeGeneration.EscapeSingleQuotedStringContent(argument)}'";
    }

    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }
}

public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new GitHubCommandPredictor();
        GitHubCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        GitHubCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, GitHubCommandPredictor.PredictorId);
    }
}
