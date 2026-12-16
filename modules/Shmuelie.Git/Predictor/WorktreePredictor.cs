using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Runspaces;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;

namespace WorktreePredictor;

public sealed class WorktreeCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("a1b2c3d4-e5f6-7890-abcd-ef1234567890");

    internal readonly record struct RepositoryEntry(string Org, string Name);

    private enum CommandFamily
    {
        WorktreeBranch,
        CheckoutableBranch,
        Repository
    }

    private enum ParameterSlotKind
    {
        None,
        TargetBranch,
        TargetRepoName,
        TargetRepoFilterName,
        TargetOrg,
        TargetMultiOrg,
        TargetExclude,
        Root,
        SuppressingSwitch,
        SuppressingValue,
        Switch,
        OtherValue,
        Unknown
    }

    private sealed record CommandSpec(
        string Name,
        CommandFamily Family,
        (string Name, ParameterSlotKind Kind)[] Parameters,
        Dictionary<string, ParameterSlotKind> Aliases,
        ParameterSlotKind[] PositionalSlots,
        bool SupportsShouldProcess);

    private static readonly string[] WorktreeBranchCommands =
    [
        "Set-Worktree",
        "Remove-Worktree",
        "cw",
        "rw"
    ];

    private static readonly string[] AddWorktreeCommands =
    [
        "Add-Worktree"
    ];

    private static readonly (string Name, ParameterSlotKind Kind)[] CommonParameters =
    [
        ("Verbose", ParameterSlotKind.Switch),
        ("Debug", ParameterSlotKind.Switch),
        ("ErrorAction", ParameterSlotKind.OtherValue),
        ("WarningAction", ParameterSlotKind.OtherValue),
        ("InformationAction", ParameterSlotKind.OtherValue),
        ("ProgressAction", ParameterSlotKind.OtherValue),
        ("ErrorVariable", ParameterSlotKind.OtherValue),
        ("WarningVariable", ParameterSlotKind.OtherValue),
        ("InformationVariable", ParameterSlotKind.OtherValue),
        ("OutVariable", ParameterSlotKind.OtherValue),
        ("OutBuffer", ParameterSlotKind.OtherValue),
        ("PipelineVariable", ParameterSlotKind.OtherValue)
    ];

    private static readonly (string Name, ParameterSlotKind Kind)[] ShouldProcessParameters =
    [
        ("WhatIf", ParameterSlotKind.Switch),
        ("Confirm", ParameterSlotKind.Switch)
    ];

    private static readonly Dictionary<string, ParameterSlotKind> CommonAliases =
        new(StringComparer.OrdinalIgnoreCase)
        {
            ["ea"] = ParameterSlotKind.OtherValue,
            ["wa"] = ParameterSlotKind.OtherValue,
            ["infa"] = ParameterSlotKind.OtherValue,
            ["proga"] = ParameterSlotKind.OtherValue,
            ["ev"] = ParameterSlotKind.OtherValue,
            ["wv"] = ParameterSlotKind.OtherValue,
            ["iv"] = ParameterSlotKind.OtherValue,
            ["ov"] = ParameterSlotKind.OtherValue,
            ["ob"] = ParameterSlotKind.OtherValue,
            ["pv"] = ParameterSlotKind.OtherValue,
            ["vb"] = ParameterSlotKind.Switch,
            ["db"] = ParameterSlotKind.Switch
        };

    private static readonly Dictionary<string, ParameterSlotKind> ShouldProcessAliases =
        new(StringComparer.OrdinalIgnoreCase)
        {
            ["wi"] = ParameterSlotKind.Switch,
            ["cf"] = ParameterSlotKind.Switch
        };

    private static readonly CommandSpec[] AstCommandSpecs =
    [
        new(
            "Set-Repository",
            CommandFamily.Repository,
            [
                ("Name", ParameterSlotKind.TargetRepoName),
                ("Org", ParameterSlotKind.TargetOrg),
                ("Root", ParameterSlotKind.Root),
                ("Branch", ParameterSlotKind.OtherValue),
                ("Worktree", ParameterSlotKind.OtherValue)
            ],
            new(StringComparer.OrdinalIgnoreCase),
            [ParameterSlotKind.TargetRepoName],
            SupportsShouldProcess: true),

        new(
            "Update-AllWorktrees",
            CommandFamily.Repository,
            [
                ("Path", ParameterSlotKind.Root),
                ("Organization", ParameterSlotKind.TargetMultiOrg),
                ("Name", ParameterSlotKind.TargetRepoFilterName),
                ("Exclude", ParameterSlotKind.TargetExclude),
                ("ThrottleLimit", ParameterSlotKind.OtherValue),
                ("CheckRemote", ParameterSlotKind.Switch),
                ("GitHubAccountMap", ParameterSlotKind.OtherValue),
                ("GitHubAccountResolver", ParameterSlotKind.OtherValue),
                ("NoGitHubAccountResolve", ParameterSlotKind.Switch),
                ("ChangedOnly", ParameterSlotKind.Switch)
            ],
            new(StringComparer.OrdinalIgnoreCase)
            {
                ["Root"] = ParameterSlotKind.Root
            },
            [],
            SupportsShouldProcess: true),

        new(
            "Repair-RepositoryLayout",
            CommandFamily.Repository,
            [
                ("Root", ParameterSlotKind.Root),
                ("Organization", ParameterSlotKind.TargetMultiOrg),
                ("Name", ParameterSlotKind.TargetRepoFilterName)
            ],
            new(StringComparer.OrdinalIgnoreCase),
            [],
            SupportsShouldProcess: true),

        new(
            "Move-Worktree",
            CommandFamily.WorktreeBranch,
            [
                ("BranchName", ParameterSlotKind.TargetBranch),
                ("Path", ParameterSlotKind.SuppressingValue),
                ("DestinationPath", ParameterSlotKind.OtherValue),
                ("Force", ParameterSlotKind.Switch),
                ("SetLocation", ParameterSlotKind.Switch)
            ],
            new(StringComparer.OrdinalIgnoreCase)
            {
                ["Branch"] = ParameterSlotKind.TargetBranch,
                ["Destination"] = ParameterSlotKind.OtherValue,
                ["NewPath"] = ParameterSlotKind.OtherValue
            },
            [ParameterSlotKind.TargetBranch, ParameterSlotKind.OtherValue],
            SupportsShouldProcess: true),

        new(
            "Lock-Worktree",
            CommandFamily.WorktreeBranch,
            [
                ("BranchName", ParameterSlotKind.TargetBranch),
                ("Reason", ParameterSlotKind.OtherValue)
            ],
            new(StringComparer.OrdinalIgnoreCase)
            {
                ["Branch"] = ParameterSlotKind.TargetBranch
            },
            [ParameterSlotKind.TargetBranch],
            SupportsShouldProcess: true),

        new(
            "Unlock-Worktree",
            CommandFamily.WorktreeBranch,
            [
                ("BranchName", ParameterSlotKind.TargetBranch)
            ],
            new(StringComparer.OrdinalIgnoreCase)
            {
                ["Branch"] = ParameterSlotKind.TargetBranch
            },
            [ParameterSlotKind.TargetBranch],
            SupportsShouldProcess: true),

        new(
            "Get-WorktreePath",
            CommandFamily.WorktreeBranch,
            [
                ("BranchName", ParameterSlotKind.TargetBranch),
                ("Path", ParameterSlotKind.SuppressingValue)
            ],
            new(StringComparer.OrdinalIgnoreCase)
            {
                ["RepositoryPath"] = ParameterSlotKind.SuppressingValue,
                ["RepoPath"] = ParameterSlotKind.SuppressingValue
            },
            [ParameterSlotKind.TargetBranch, ParameterSlotKind.SuppressingValue],
            SupportsShouldProcess: false),

        new(
            "Set-Branch",
            CommandFamily.CheckoutableBranch,
            [
                ("Branch", ParameterSlotKind.TargetBranch),
                ("Path", ParameterSlotKind.SuppressingValue),
                ("CreateNew", ParameterSlotKind.SuppressingSwitch),
                ("Force", ParameterSlotKind.Switch),
                ("Track", ParameterSlotKind.SuppressingSwitch)
            ],
            new(StringComparer.OrdinalIgnoreCase)
            {
                ["BranchName"] = ParameterSlotKind.TargetBranch,
                ["RepositoryPath"] = ParameterSlotKind.SuppressingValue,
                ["RepoPath"] = ParameterSlotKind.SuppressingValue
            },
            [ParameterSlotKind.TargetBranch, ParameterSlotKind.SuppressingValue],
            SupportsShouldProcess: true),

        new(
            "Remove-Branch",
            CommandFamily.CheckoutableBranch,
            [
                ("Name", ParameterSlotKind.TargetBranch),
                ("Path", ParameterSlotKind.SuppressingValue),
                ("Force", ParameterSlotKind.Switch),
                ("Remote", ParameterSlotKind.SuppressingSwitch),
                ("RemoteName", ParameterSlotKind.SuppressingValue)
            ],
            new(StringComparer.OrdinalIgnoreCase)
            {
                ["BranchName"] = ParameterSlotKind.TargetBranch,
                ["Branch"] = ParameterSlotKind.TargetBranch,
                ["RepositoryPath"] = ParameterSlotKind.SuppressingValue,
                ["RepoPath"] = ParameterSlotKind.SuppressingValue
            },
            [ParameterSlotKind.TargetBranch, ParameterSlotKind.SuppressingValue],
            SupportsShouldProcess: true)
    ];

    private static readonly StringComparison PathComparison = OperatingSystem.IsWindows()
        ? StringComparison.OrdinalIgnoreCase
        : StringComparison.Ordinal;

    private volatile string[]? _cachedWorktreeBranches;
    private volatile string[]? _cachedCheckoutableBranches;
    private volatile string? _cachedCwd;
    private volatile string? _targetCwd;
    private int _refreshing;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;

    private volatile RepositoryEntry[]? _cachedRepositories;
    private volatile string? _cachedRepoRoot;
    private volatile string? _targetRepoRoot;
    private int _refreshingRepos;
    private long _repoCacheTimeTicks = DateTime.MinValue.Ticks;

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);

    // Static reference so the PowerShell hook can reach the registered instance
    internal static WorktreeCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "Worktree";
    public string Description => "Suggests git worktree, branch, and local repository names for Shmuelie.Git commands";

    /// <summary>
    /// Called from PowerShell (LocationChangedAction / Update-WorktreePrediction) to update the
    /// current working directory. This is the only reliable way to get the CWD since the
    /// predictor runs on a thread with no runspace.
    /// </summary>
    public static void UpdateWorkingDirectory(string path)
    {
        if (Instance is { } instance)
        {
            instance._targetCwd = path;
            instance.RefreshCache(path);
            var repoRoot = instance.ResolveRepositoryRoot(explicitRoot: null);
            if (!string.IsNullOrEmpty(repoRoot))
            {
                instance.RefreshRepositoryCache(repoRoot);
            }
        }
    }

    public static void InvalidateCache()
    {
        if (Instance is { } instance)
        {
            Interlocked.Exchange(ref instance._cacheTimeTicks, DateTime.MinValue.Ticks);
            Interlocked.Exchange(ref instance._repoCacheTimeTicks, DateTime.MinValue.Ticks);
        }
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        var input = context.InputAst.Extent.Text;
        if (string.IsNullOrWhiteSpace(input))
        {
            return default;
        }

        var astSpec = Array.Find(AstCommandSpecs, spec => StartsWithCommand(input, spec.Name));
        if (astSpec is not null)
        {
            return GetAstCommandSuggestion(input, context.InputAst, astSpec, cancellationToken);
        }

        string[]? branches = null;
        var matchedCommand = Array.Find(WorktreeBranchCommands, cmd => StartsWithCommand(input, cmd));
        if (matchedCommand is not null)
        {
            branches = _cachedWorktreeBranches;
        }
        else
        {
            matchedCommand = Array.Find(AddWorktreeCommands, cmd => StartsWithCommand(input, cmd));
            if (matchedCommand is not null)
            {
                branches = _cachedCheckoutableBranches;
            }
        }

        if (matchedCommand is null)
        {
            return default;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            var cwd = _targetCwd ?? _cachedCwd;
            if (!string.IsNullOrEmpty(cwd))
            {
                RefreshCache(cwd);
            }
        }

        if (branches is null || branches.Length == 0)
        {
            return default;
        }

        // Split the line into the already-typed prefix and the trailing partial token
        // (the branch fragment being typed). Everything before that token — including any
        // parameters/switches like -BranchName, -RemoveBranch, -Force — is preserved
        // verbatim so accepting the suggestion keeps the user's flags and casing. Only the
        // trailing token is completed against the branch list.
        string prefix;
        string partial;
        if (input.Length == matchedCommand.Length)
        {
            // Command typed with no trailing space yet (e.g. "Remove-Worktree").
            prefix = input + " ";
            partial = string.Empty;
        }
        else
        {
            var lastWs = -1;
            for (var i = input.Length - 1; i >= matchedCommand.Length; i--)
            {
                if (char.IsWhiteSpace(input[i])) { lastWs = i; break; }
            }
            if (lastWs < 0)
            {
                return default;
            }
            prefix = input[..(lastWs + 1)];
            partial = input[(lastWs + 1)..];
        }

        // The trailing token is a switch/parameter name being typed (e.g. "-Rem"), not a
        // branch — don't offer branch predictions there.
        if (partial.StartsWith('-'))
        {
            return default;
        }

        return BuildBranchSuggestions(prefix, partial, branches, cancellationToken);
    }

    private sealed class ParsedCommandContext
    {
        public ParameterSlotKind TargetSlot;
        public string Prefix = string.Empty;
        public string Partial = string.Empty;
        public string? BoundOrg;
        public string? BoundRepoName;
        public string? ExplicitRoot;
        public List<string>? OrgFilters;
        public HashSet<string>? ExistingArrayValues;
    }

    private SuggestionPackage GetAstCommandSuggestion(
        string input,
        Ast inputAst,
        CommandSpec spec,
        CancellationToken cancellationToken)
    {
        if (cancellationToken.IsCancellationRequested)
        {
            return default;
        }

        if (!TryParseCommandInput(input, inputAst, spec, out var parsed))
        {
            return default;
        }

        if (spec.Family != CommandFamily.Repository)
        {
            var cwd = _targetCwd ?? _cachedCwd;
            if (!string.IsNullOrEmpty(cwd))
            {
                RefreshCache(cwd);
            }

            var branches = spec.Family == CommandFamily.WorktreeBranch
                ? _cachedWorktreeBranches
                : _cachedCheckoutableBranches;
            if (branches is null || branches.Length == 0)
            {
                return default;
            }

            return BuildBranchSuggestions(parsed.Prefix, parsed.Partial, branches, cancellationToken);
        }

        var repositories = GetCachedRepositoriesForSuggestion(parsed.ExplicitRoot);
        if (repositories is null || repositories.Length == 0)
        {
            return default;
        }

        return parsed.TargetSlot switch
        {
            ParameterSlotKind.TargetRepoName => BuildSetRepositoryNameSuggestions(parsed, repositories, cancellationToken),
            ParameterSlotKind.TargetOrg or ParameterSlotKind.TargetMultiOrg => BuildOrganizationSuggestions(parsed, repositories, cancellationToken),
            ParameterSlotKind.TargetRepoFilterName => BuildRepositoryFilterNameSuggestions(parsed, repositories, cancellationToken),
            ParameterSlotKind.TargetExclude => BuildRepositoryExcludeSuggestions(parsed, repositories, cancellationToken),
            _ => default
        };
    }

    private static SuggestionPackage BuildBranchSuggestions(
        string prefix,
        string partial,
        string[] branches,
        CancellationToken cancellationToken)
    {
        var suggestions = new List<PredictiveSuggestion>();
        foreach (var branch in branches)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            // Substring match: ListView prediction displays suggestions even when the typed
            // fragment appears in the MIDDLE of the branch name (e.g. "wim" -> "user/alex/wim-work").
            if (partial.Length == 0 || branch.Contains(partial, StringComparison.OrdinalIgnoreCase))
            {
                suggestions.Add(new PredictiveSuggestion($"{prefix}{FormatLiteralArgument(branch)}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private RepositoryEntry[]? GetCachedRepositoriesForSuggestion(string? explicitRoot)
    {
        if (explicitRoot is not null)
        {
            var resolvedRoot = ResolveRepositoryRoot(explicitRoot);
            if (string.IsNullOrEmpty(resolvedRoot))
            {
                return null;
            }

            RefreshRepositoryCache(resolvedRoot);
            return string.Equals(_cachedRepoRoot, resolvedRoot, PathComparison)
                ? _cachedRepositories
                : null;
        }

        var envRoot = ResolveRepositoryRoot(explicitRoot: null);
        if (!string.IsNullOrEmpty(envRoot))
        {
            RefreshRepositoryCache(envRoot);
            return string.Equals(_cachedRepoRoot, envRoot, PathComparison)
                ? _cachedRepositories
                : null;
        }

        // Allow isolated tests to seed _cachedRepositories without SOURCE_REPOS,
        // while failing closed if SOURCE_REPOS was previously cached and then unset.
        return _cachedRepoRoot is null ? _cachedRepositories : null;
    }

    private static SuggestionPackage BuildSetRepositoryNameSuggestions(
        ParsedCommandContext parsed,
        RepositoryEntry[] repositories,
        CancellationToken cancellationToken)
    {
        var seenNames = new HashSet<string>(StringComparer.Ordinal);
        var duplicateNames = new HashSet<string>(StringComparer.Ordinal);
        foreach (var repo in repositories)
        {
            if (!seenNames.Add(repo.Name))
            {
                duplicateNames.Add(repo.Name);
            }
        }

        var suggestions = new List<PredictiveSuggestion>();
        var prefix = parsed.Prefix;
        var partial = parsed.Partial;
        var org = parsed.BoundOrg;

        if (org is not null)
        {
            if (partial.Contains('/'))
            {
                return default;
            }

            foreach (var repo in repositories)
            {
                if (cancellationToken.IsCancellationRequested)
                {
                    break;
                }

                if (string.Equals(repo.Org, org, StringComparison.Ordinal) &&
                    (partial.Length == 0 || repo.Name.Contains(partial, StringComparison.OrdinalIgnoreCase)))
                {
                    suggestions.Add(new PredictiveSuggestion($"{prefix}{FormatLiteralArgument(repo.Name)}"));
                }
            }
        }
        else if (partial.Contains('/'))
        {
            var slashIndex = partial.IndexOf('/');
            if (partial.IndexOf('/', slashIndex + 1) >= 0)
            {
                return default;
            }

            var orgPart = partial[..slashIndex];
            var namePart = partial[(slashIndex + 1)..];
            foreach (var repo in repositories)
            {
                if (cancellationToken.IsCancellationRequested)
                {
                    break;
                }

                if ((orgPart.Length == 0 || repo.Org.Contains(orgPart, StringComparison.OrdinalIgnoreCase)) &&
                    (namePart.Length == 0 || repo.Name.Contains(namePart, StringComparison.OrdinalIgnoreCase)))
                {
                    suggestions.Add(new PredictiveSuggestion($"{prefix}{FormatLiteralArgument($"{repo.Org}/{repo.Name}")}"));
                }
            }
        }
        else
        {
            foreach (var repo in repositories)
            {
                if (cancellationToken.IsCancellationRequested)
                {
                    break;
                }

                if (partial.Length == 0 || repo.Name.Contains(partial, StringComparison.OrdinalIgnoreCase))
                {
                    var value = duplicateNames.Contains(repo.Name)
                        ? $"{repo.Org}/{repo.Name}"
                        : repo.Name;
                    suggestions.Add(new PredictiveSuggestion($"{prefix}{FormatLiteralArgument(value)}"));
                }
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private static SuggestionPackage BuildOrganizationSuggestions(
        ParsedCommandContext parsed,
        RepositoryEntry[] repositories,
        CancellationToken cancellationToken)
    {
        // Set-Repository rejects combining -Org with an org/name -Name argument.
        if (parsed.TargetSlot == ParameterSlotKind.TargetOrg &&
            parsed.BoundRepoName is not null &&
            parsed.BoundRepoName.Contains('/'))
        {
            return default;
        }

        var orgSet = new HashSet<string>(StringComparer.Ordinal);
        var orgs = new List<string>();
        foreach (var repo in repositories)
        {
            if (orgSet.Add(repo.Org))
            {
                orgs.Add(repo.Org);
            }
        }

        orgs.Sort(static (left, right) =>
        {
            var cmp = StringComparer.OrdinalIgnoreCase.Compare(left, right);
            return cmp != 0 ? cmp : StringComparer.Ordinal.Compare(left, right);
        });

        var suggestions = new List<PredictiveSuggestion>();
        foreach (var org in orgs)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (parsed.ExistingArrayValues is not null && parsed.ExistingArrayValues.Contains(org))
            {
                continue;
            }

            if (parsed.Partial.Length == 0 || org.Contains(parsed.Partial, StringComparison.OrdinalIgnoreCase))
            {
                suggestions.Add(new PredictiveSuggestion($"{parsed.Prefix}{FormatLiteralArgument(org)}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private static SuggestionPackage BuildRepositoryFilterNameSuggestions(
        ParsedCommandContext parsed,
        RepositoryEntry[] repositories,
        CancellationToken cancellationToken)
    {
        var orgPatterns = BuildWildcardPatterns(parsed.OrgFilters);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var suggestions = new List<PredictiveSuggestion>();

        foreach (var repo in repositories)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (orgPatterns is not null && !MatchesAnyWildcard(repo.Org, orgPatterns))
            {
                continue;
            }

            if (!seen.Add(repo.Name))
            {
                continue;
            }

            if (parsed.ExistingArrayValues is not null && parsed.ExistingArrayValues.Contains(repo.Name))
            {
                continue;
            }

            if (parsed.Partial.Length == 0 || repo.Name.Contains(parsed.Partial, StringComparison.OrdinalIgnoreCase))
            {
                suggestions.Add(new PredictiveSuggestion($"{parsed.Prefix}{FormatLiteralArgument(repo.Name)}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private static SuggestionPackage BuildRepositoryExcludeSuggestions(
        ParsedCommandContext parsed,
        RepositoryEntry[] repositories,
        CancellationToken cancellationToken)
    {
        var orgPatterns = BuildWildcardPatterns(parsed.OrgFilters);
        var partial = parsed.Partial;
        var suggestions = new List<PredictiveSuggestion>();

        if (partial.Contains('/'))
        {
            var slashIndex = partial.IndexOf('/');
            if (partial.IndexOf('/', slashIndex + 1) >= 0)
            {
                return default;
            }

            var orgPart = partial[..slashIndex];
            var namePart = partial[(slashIndex + 1)..];
            foreach (var repo in repositories)
            {
                if (cancellationToken.IsCancellationRequested)
                {
                    break;
                }

                if (orgPatterns is not null && !MatchesAnyWildcard(repo.Org, orgPatterns))
                {
                    continue;
                }

                var qualified = $"{repo.Org}/{repo.Name}";
                if (parsed.ExistingArrayValues is not null && parsed.ExistingArrayValues.Contains(qualified))
                {
                    continue;
                }

                if ((orgPart.Length == 0 || repo.Org.Contains(orgPart, StringComparison.OrdinalIgnoreCase)) &&
                    (namePart.Length == 0 || repo.Name.Contains(namePart, StringComparison.OrdinalIgnoreCase)))
                {
                    suggestions.Add(new PredictiveSuggestion($"{parsed.Prefix}{FormatLiteralArgument(qualified)}"));
                }
            }

            return suggestions.Count > 0
                ? new SuggestionPackage(suggestions)
                : default;
        }

        var filtered = new List<RepositoryEntry>();
        var seenNames = new HashSet<string>(StringComparer.Ordinal);
        var duplicateNames = new HashSet<string>(StringComparer.Ordinal);
        var orgSet = new HashSet<string>(StringComparer.Ordinal);
        var orgs = new List<string>();

        foreach (var repo in repositories)
        {
            if (orgPatterns is not null && !MatchesAnyWildcard(repo.Org, orgPatterns))
            {
                continue;
            }

            filtered.Add(repo);
            if (!seenNames.Add(repo.Name))
            {
                duplicateNames.Add(repo.Name);
            }

            if (orgSet.Add(repo.Org))
            {
                orgs.Add(repo.Org);
            }
        }

        orgs.Sort(static (left, right) =>
        {
            var cmp = StringComparer.OrdinalIgnoreCase.Compare(left, right);
            return cmp != 0 ? cmp : StringComparer.Ordinal.Compare(left, right);
        });

        var emitted = new HashSet<string>(StringComparer.Ordinal);
        foreach (var repo in filtered)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (partial.Length == 0 || repo.Name.Contains(partial, StringComparison.OrdinalIgnoreCase))
            {
                var value = duplicateNames.Contains(repo.Name)
                    ? $"{repo.Org}/{repo.Name}"
                    : repo.Name;
                if ((parsed.ExistingArrayValues is null || !parsed.ExistingArrayValues.Contains(value)) &&
                    emitted.Add(value))
                {
                    suggestions.Add(new PredictiveSuggestion($"{parsed.Prefix}{FormatLiteralArgument(value)}"));
                }
            }
        }

        foreach (var org in orgs)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if ((partial.Length == 0 || org.Contains(partial, StringComparison.OrdinalIgnoreCase)) &&
                (parsed.ExistingArrayValues is null || !parsed.ExistingArrayValues.Contains(org)) &&
                emitted.Add(org))
            {
                suggestions.Add(new PredictiveSuggestion($"{parsed.Prefix}{FormatLiteralArgument(org)}"));
            }
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private static WildcardPattern[]? BuildWildcardPatterns(List<string>? filters)
    {
        if (filters is null || filters.Count == 0)
        {
            return null;
        }

        var patterns = new WildcardPattern[filters.Count];
        for (var i = 0; i < filters.Count; i++)
        {
            patterns[i] = WildcardPattern.Get(filters[i], WildcardOptions.IgnoreCase);
        }

        return patterns;
    }

    private static bool MatchesAnyWildcard(string candidate, WildcardPattern[] patterns)
    {
        foreach (var pattern in patterns)
        {
            if (pattern.IsMatch(candidate))
            {
                return true;
            }
        }

        return false;
    }

    private static bool IsPredictableTargetSlot(ParameterSlotKind kind) =>
        kind is ParameterSlotKind.TargetBranch
            or ParameterSlotKind.TargetRepoName
            or ParameterSlotKind.TargetRepoFilterName
            or ParameterSlotKind.TargetOrg
            or ParameterSlotKind.TargetMultiOrg
            or ParameterSlotKind.TargetExclude;

    private static bool SupportsArraySlot(ParameterSlotKind kind) =>
        kind is ParameterSlotKind.TargetMultiOrg
            or ParameterSlotKind.TargetRepoFilterName
            or ParameterSlotKind.TargetExclude;

    private static bool TryParseCommandInput(
        string input,
        Ast inputAst,
        CommandSpec spec,
        out ParsedCommandContext parsed)
    {
        parsed = new ParsedCommandContext();

        if (inputAst is not ScriptBlockAst { EndBlock.Statements.Count: 1 } scriptBlock ||
            scriptBlock.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipeline ||
            pipeline.PipelineElements[0] is not CommandAst { Redirections.Count: 0 } command ||
            command.CommandElements.Count == 0 ||
            command.CommandElements[0] is not StringConstantExpressionAst commandNameAst ||
            !string.Equals(commandNameAst.Value, spec.Name, StringComparison.OrdinalIgnoreCase))
        {
            return false;
        }

        if (command.CommandElements.Count == 1)
        {
            if (spec.PositionalSlots.Length == 0 || !IsPredictableTargetSlot(spec.PositionalSlots[0]))
            {
                return false;
            }

            parsed.TargetSlot = spec.PositionalSlots[0];
            parsed.Prefix = input.Length == commandNameAst.Extent.EndOffset ? input + " " : input;
            parsed.Partial = string.Empty;
            return true;
        }

        var lastElement = command.CommandElements[^1];
        var isTrailingCommaError = lastElement is ErrorExpressionAst errAst &&
            errAst.Extent.Text.EndsWith(',') &&
            input[errAst.Extent.EndOffset..].Trim().Length == 0;
        var hasActiveElement = lastElement.Extent.EndOffset == input.Length || isTrailingCommaError;
        var completedCount = hasActiveElement ? command.CommandElements.Count - 1 : command.CommandElements.Count;

        var boundSlots = new HashSet<ParameterSlotKind>();
        var nextPositionalIndex = 0;
        var endOfOptions = false;
        var pendingParam = ParameterSlotKind.None;

        for (var i = 1; i < completedCount; i++)
        {
            var element = command.CommandElements[i];
            if (pendingParam != ParameterSlotKind.None)
            {
                if (element is CommandParameterAst)
                {
                    return false;
                }

                if (!TryBindCompletedSlotValue(pendingParam, element, boundSlots, parsed))
                {
                    return false;
                }

                pendingParam = ParameterSlotKind.None;
                continue;
            }

            if (!endOfOptions && element is CommandParameterAst paramAst)
            {
                if (paramAst.Extent.Text == "--")
                {
                    endOfOptions = true;
                    continue;
                }

                var kind = ClassifyParameter(spec, paramAst.ParameterName);
                if (kind == ParameterSlotKind.Unknown ||
                    kind == ParameterSlotKind.SuppressingSwitch ||
                    kind == ParameterSlotKind.SuppressingValue)
                {
                    return false;
                }

                if (paramAst.Argument is not null)
                {
                    if (kind != ParameterSlotKind.Switch &&
                        !TryBindCompletedSlotValue(kind, paramAst.Argument, boundSlots, parsed))
                    {
                        return false;
                    }
                }
                else if (kind != ParameterSlotKind.Switch)
                {
                    pendingParam = kind;
                }

                continue;
            }

            // Positional argument
            var positionalSlot = GetNextUnboundPositionalSlot(spec.PositionalSlots, boundSlots, ref nextPositionalIndex);
            if (positionalSlot == ParameterSlotKind.None || positionalSlot == ParameterSlotKind.SuppressingValue)
            {
                return false;
            }

            if (!TryBindCompletedSlotValue(positionalSlot, element, boundSlots, parsed))
            {
                return false;
            }
        }

        if (!hasActiveElement)
        {
            if (pendingParam != ParameterSlotKind.None)
            {
                if (!IsPredictableTargetSlot(pendingParam) || boundSlots.Contains(pendingParam))
                {
                    return false;
                }

                parsed.TargetSlot = pendingParam;
                parsed.Prefix = input;
                parsed.Partial = string.Empty;
                return true;
            }

            var nextSlot = GetNextUnboundPositionalSlot(spec.PositionalSlots, boundSlots, ref nextPositionalIndex);
            if (!IsPredictableTargetSlot(nextSlot))
            {
                return false;
            }

            parsed.TargetSlot = nextSlot;
            parsed.Prefix = input;
            parsed.Partial = string.Empty;
            return true;
        }

        if (!endOfOptions && lastElement is CommandParameterAst activeParam)
        {
            if (pendingParam != ParameterSlotKind.None)
            {
                return false;
            }

            var activeKind = ClassifyParameter(spec, activeParam.ParameterName);
            if (!IsPredictableTargetSlot(activeKind) ||
                boundSlots.Contains(activeKind) ||
                !activeParam.Extent.Text.Contains(':'))
            {
                return false;
            }

            parsed.TargetSlot = activeKind;
            if (activeParam.Argument is null)
            {
                parsed.Prefix = input;
                parsed.Partial = string.Empty;
                return true;
            }

            return TryExtractActiveValue(input, activeParam.Argument, activeKind, endOfOptions: true, parsed);
        }

        var targetSlot = pendingParam != ParameterSlotKind.None
            ? pendingParam
            : GetNextUnboundPositionalSlot(spec.PositionalSlots, boundSlots, ref nextPositionalIndex);

        if (!IsPredictableTargetSlot(targetSlot) || boundSlots.Contains(targetSlot))
        {
            return false;
        }

        parsed.TargetSlot = targetSlot;
        return TryExtractActiveValue(input, lastElement, targetSlot, endOfOptions, parsed);
    }

    private static ParameterSlotKind GetNextUnboundPositionalSlot(
        ParameterSlotKind[] positionalSlots,
        HashSet<ParameterSlotKind> boundSlots,
        ref int index)
    {
        while (index < positionalSlots.Length)
        {
            var slot = positionalSlots[index++];
            if (!boundSlots.Contains(slot))
            {
                return slot;
            }
        }

        return ParameterSlotKind.None;
    }

    private static bool TryExtractActiveValue(
        string input,
        Ast valueAst,
        ParameterSlotKind targetSlot,
        bool endOfOptions,
        ParsedCommandContext parsed)
    {
        if (valueAst is StringConstantExpressionAst literal)
        {
            if (!endOfOptions &&
                literal.StringConstantType == StringConstantType.BareWord &&
                literal.Extent.Text.StartsWith('-'))
            {
                return false;
            }

            parsed.Prefix = input[..literal.Extent.StartOffset];
            parsed.Partial = literal.Value;
            return true;
        }

        if (!SupportsArraySlot(targetSlot))
        {
            return false;
        }

        if (valueAst is ArrayLiteralAst arrayAst && arrayAst.Elements.Count > 0)
        {
            if (arrayAst.Elements[^1] is not StringConstantExpressionAst lastItem)
            {
                return false;
            }

            if (lastItem.StringConstantType == StringConstantType.BareWord &&
                lastItem.Extent.Text.StartsWith('-'))
            {
                return false;
            }

            var existing = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (var i = 0; i < arrayAst.Elements.Count - 1; i++)
            {
                if (arrayAst.Elements[i] is not StringConstantExpressionAst prevLiteral)
                {
                    return false;
                }

                existing.Add(prevLiteral.Value);
            }

            parsed.ExistingArrayValues = existing;
            parsed.Prefix = input[..lastItem.Extent.StartOffset];
            parsed.Partial = lastItem.Value;
            return true;
        }

        if (valueAst is ErrorExpressionAst errorAst &&
            errorAst.Extent.Text.EndsWith(',') &&
            input[errorAst.Extent.EndOffset..].Trim().Length == 0)
        {
            var existing = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (!TryCollectLiteralArrayValues(errorAst.NestedAst, existing))
            {
                return false;
            }

            parsed.ExistingArrayValues = existing;
            parsed.Prefix = input;
            parsed.Partial = string.Empty;
            return true;
        }

        return false;
    }

    private static bool TryCollectLiteralArrayValues(
        System.Collections.ObjectModel.ReadOnlyCollection<Ast> nestedAst,
        HashSet<string> destination)
    {
        foreach (var child in nestedAst)
        {
            if (child is StringConstantExpressionAst literal)
            {
                destination.Add(literal.Value);
            }
            else if (child is ArrayLiteralAst arrayAst)
            {
                foreach (var elem in arrayAst.Elements)
                {
                    if (elem is not StringConstantExpressionAst elemLiteral)
                    {
                        return false;
                    }

                    destination.Add(elemLiteral.Value);
                }
            }
            else
            {
                return false;
            }
        }

        return true;
    }

    private static bool TryBindCompletedSlotValue(
        ParameterSlotKind kind,
        Ast valueAst,
        HashSet<ParameterSlotKind> boundSlots,
        ParsedCommandContext parsed)
    {
        switch (kind)
        {
            case ParameterSlotKind.TargetBranch:
            case ParameterSlotKind.TargetRepoFilterName:
            case ParameterSlotKind.TargetExclude:
                return boundSlots.Add(kind);

            case ParameterSlotKind.TargetRepoName:
                if (!boundSlots.Add(kind))
                {
                    return false;
                }

                if (valueAst is StringConstantExpressionAst nameLiteral)
                {
                    parsed.BoundRepoName = nameLiteral.Value;
                }

                return true;

            case ParameterSlotKind.TargetOrg:
                if (!boundSlots.Add(kind) ||
                    valueAst is not StringConstantExpressionAst orgLiteral ||
                    string.IsNullOrEmpty(orgLiteral.Value))
                {
                    return false;
                }

                parsed.BoundOrg = orgLiteral.Value;
                return true;

            case ParameterSlotKind.TargetMultiOrg:
                if (!boundSlots.Add(kind))
                {
                    return false;
                }

                var filters = new List<string>();
                if (!TryReadStringArrayLiteral(valueAst, filters))
                {
                    return false;
                }

                parsed.OrgFilters = filters;
                return true;

            case ParameterSlotKind.Root:
                if (!boundSlots.Add(kind) ||
                    valueAst is not StringConstantExpressionAst rootLiteral ||
                    string.IsNullOrEmpty(rootLiteral.Value))
                {
                    return false;
                }

                parsed.ExplicitRoot = rootLiteral.Value;
                return true;

            case ParameterSlotKind.OtherValue:
                return true;

            default:
                return false;
        }
    }

    private static bool TryReadStringArrayLiteral(Ast valueAst, List<string> values)
    {
        if (valueAst is StringConstantExpressionAst single)
        {
            if (string.IsNullOrWhiteSpace(single.Value))
            {
                return false;
            }

            foreach (var part in single.Value.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                values.Add(part);
            }

            return values.Count > 0;
        }

        if (valueAst is ArrayLiteralAst arrayAst && arrayAst.Elements.Count > 0)
        {
            foreach (var elem in arrayAst.Elements)
            {
                if (elem is not StringConstantExpressionAst elemLiteral || string.IsNullOrWhiteSpace(elemLiteral.Value))
                {
                    return false;
                }

                foreach (var part in elemLiteral.Value.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
                {
                    values.Add(part);
                }
            }

            return values.Count > 0;
        }

        return false;
    }

    private static ParameterSlotKind ClassifyParameter(CommandSpec spec, string parameterName)
    {
        if (string.IsNullOrEmpty(parameterName))
        {
            return ParameterSlotKind.Unknown;
        }

        if (spec.Aliases.TryGetValue(parameterName, out var aliasKind) ||
            CommonAliases.TryGetValue(parameterName, out aliasKind) ||
            (spec.SupportsShouldProcess && ShouldProcessAliases.TryGetValue(parameterName, out aliasKind)))
        {
            return aliasKind;
        }

        var matchedKind = ParameterSlotKind.Unknown;
        var matchCount = 0;

        foreach (var (name, kind) in spec.Parameters)
        {
            if (string.Equals(name, parameterName, StringComparison.OrdinalIgnoreCase))
            {
                return kind;
            }

            if (name.StartsWith(parameterName, StringComparison.OrdinalIgnoreCase))
            {
                matchedKind = kind;
                matchCount++;
            }
        }

        foreach (var (name, kind) in CommonParameters)
        {
            if (string.Equals(name, parameterName, StringComparison.OrdinalIgnoreCase))
            {
                return kind;
            }

            if (name.StartsWith(parameterName, StringComparison.OrdinalIgnoreCase))
            {
                matchedKind = kind;
                matchCount++;
            }
        }

        if (spec.SupportsShouldProcess)
        {
            foreach (var (name, kind) in ShouldProcessParameters)
            {
                if (string.Equals(name, parameterName, StringComparison.OrdinalIgnoreCase))
                {
                    return kind;
                }

                if (name.StartsWith(parameterName, StringComparison.OrdinalIgnoreCase))
                {
                    matchedKind = kind;
                    matchCount++;
                }
            }
        }

        return matchCount == 1 ? matchedKind : ParameterSlotKind.Unknown;
    }

    private string? ResolveRepositoryRoot(string? explicitRoot)
    {
        var rawRoot = explicitRoot ?? Environment.GetEnvironmentVariable("SOURCE_REPOS");
        if (string.IsNullOrWhiteSpace(rawRoot))
        {
            return null;
        }

        // Reject PowerShell provider-qualified paths (e.g. "Env:") and invalid Windows drive syntax.
        if (rawRoot.Contains(':'))
        {
            if (!OperatingSystem.IsWindows() ||
                rawRoot.Length < 3 ||
                !char.IsAsciiLetter(rawRoot[0]) ||
                rawRoot[1] != ':' ||
                rawRoot[2] is not ('\\' or '/') ||
                rawRoot.IndexOf(':', 2) >= 0)
            {
                return null;
            }
        }

        string candidate;
        if (Path.IsPathFullyQualified(rawRoot))
        {
            candidate = rawRoot;
        }
        else
        {
            var cwd = _targetCwd ?? _cachedCwd;
            if (string.IsNullOrEmpty(cwd))
            {
                return null;
            }

            if (Path.IsPathRooted(rawRoot))
            {
                var driveRoot = Path.GetPathRoot(cwd);
                if (string.IsNullOrEmpty(driveRoot))
                {
                    return null;
                }

                candidate = Path.Combine(driveRoot, rawRoot.TrimStart(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
            }
            else
            {
                candidate = Path.Combine(cwd, rawRoot);
            }
        }

        try
        {
            var fullPath = Path.GetFullPath(candidate);
            var pathRoot = Path.GetPathRoot(fullPath);
            return pathRoot is not null && fullPath.Length > pathRoot.Length
                ? fullPath.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                : fullPath;
        }
        catch
        {
            return null;
        }
    }

    // Match a command name at the start of the line only on a word boundary — the next
    // char must be whitespace or end-of-line — so "cwd" doesn't trigger the "cw" predictor.
    private static bool StartsWithCommand(string input, string cmd) =>
        input.StartsWith(cmd, StringComparison.OrdinalIgnoreCase) &&
        (input.Length == cmd.Length || char.IsWhiteSpace(input[cmd.Length]));

    private static string FormatLiteralArgument(string value)
    {
        // Preserve bare words only when they parse as one unchanged string argument.
        // This also catches numeric-looking names and PowerShell's Unicode quotes.
        var ast = Parser.ParseInput($"_ {value}", out _, out var errors);
        if (errors.Length == 0 &&
            ast.EndBlock.Statements.Count == 1 &&
            ast.EndBlock.Statements[0] is PipelineAst { PipelineElements.Count: 1 } pipeline &&
            pipeline.PipelineElements[0] is CommandAst { CommandElements.Count: 2, Redirections.Count: 0 } command &&
            command.CommandElements[1] is StringConstantExpressionAst { StringConstantType: StringConstantType.BareWord } literal &&
            string.Equals(literal.Value, value, StringComparison.Ordinal))
        {
            return value;
        }

        return $"'{CodeGeneration.EscapeSingleQuotedStringContent(value)}'";
    }

    internal void RefreshCache(string cwd)
    {
        var isSameCwd = string.Equals(_cachedCwd, cwd, StringComparison.OrdinalIgnoreCase);
        var cacheTime = new DateTime(Interlocked.Read(ref _cacheTimeTicks), DateTimeKind.Utc);
        var isExpired = DateTime.UtcNow - cacheTime > CacheDuration;

        if (isSameCwd && !isExpired)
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
                    var currentCwd = cwd;
                    while (true)
                    {
                        var worktreeBranches = FetchWorktreeBranches(currentCwd);
                        _cachedWorktreeBranches = worktreeBranches;
                        _cachedCheckoutableBranches = FetchCheckoutableBranches(currentCwd, worktreeBranches);
                        _cachedCwd = currentCwd;
                        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                        var latest = _targetCwd;
                        if (latest is null || string.Equals(latest, currentCwd, StringComparison.OrdinalIgnoreCase))
                        {
                            break;
                        }
                        currentCwd = latest;
                    }
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"WorktreePredictor refresh failed: {ex}");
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

    internal void RefreshRepositoryCache(string root)
    {
        _targetRepoRoot = root;
        var isSameRoot = string.Equals(_cachedRepoRoot, root, PathComparison);
        var cacheTime = new DateTime(Interlocked.Read(ref _repoCacheTimeTicks), DateTimeKind.Utc);
        var isExpired = DateTime.UtcNow - cacheTime > CacheDuration;

        if (isSameRoot && !isExpired)
        {
            return;
        }

        if (Interlocked.CompareExchange(ref _refreshingRepos, 1, 0) != 0)
        {
            return;
        }

        try
        {
            _ = Task.Run(() =>
            {
                try
                {
                    var currentRoot = root;
                    while (true)
                    {
                        var repositories = FetchRepositories(currentRoot);
                        _cachedRepositories = repositories;
                        _cachedRepoRoot = currentRoot;
                        Interlocked.Exchange(ref _repoCacheTimeTicks, DateTime.UtcNow.Ticks);
                        var latest = _targetRepoRoot;
                        if (latest is null || string.Equals(latest, currentRoot, PathComparison))
                        {
                            break;
                        }

                        currentRoot = latest;
                    }
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"WorktreePredictor repository refresh failed: {ex}");
                }
                finally
                {
                    Interlocked.Exchange(ref _refreshingRepos, 0);
                }
            });
        }
        catch
        {
            Interlocked.Exchange(ref _refreshingRepos, 0);
            throw;
        }
    }

    private static RepositoryEntry[] FetchRepositories(string root)
    {
        if (!Directory.Exists(root))
        {
            return [];
        }

        var repositories = new List<RepositoryEntry>();
        try
        {
            foreach (var ownerPath in Directory.EnumerateDirectories(root))
            {
                var ownerName = Path.GetFileName(ownerPath);
                if (string.IsNullOrEmpty(ownerName) ||
                    ownerName == ".git" ||
                    ownerName.Contains('\\') ||
                    (File.GetAttributes(ownerPath) & FileAttributes.ReparsePoint) != 0)
                {
                    continue;
                }

                try
                {
                    foreach (var repoPath in Directory.EnumerateDirectories(ownerPath))
                    {
                        var repoName = Path.GetFileName(repoPath);
                        if (string.IsNullOrEmpty(repoName) ||
                            repoName == ".git" ||
                            repoName.Contains('\\') ||
                            (File.GetAttributes(repoPath) & FileAttributes.ReparsePoint) != 0)
                        {
                            continue;
                        }

                        repositories.Add(new RepositoryEntry(ownerName, repoName));
                    }
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                }
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return [];
        }

        repositories.Sort(static (left, right) =>
        {
            var nameCompare = StringComparer.OrdinalIgnoreCase.Compare(left.Name, right.Name);
            if (nameCompare != 0)
            {
                return nameCompare;
            }

            nameCompare = StringComparer.Ordinal.Compare(left.Name, right.Name);
            if (nameCompare != 0)
            {
                return nameCompare;
            }

            var orgCompare = StringComparer.OrdinalIgnoreCase.Compare(left.Org, right.Org);
            return orgCompare != 0 ? orgCompare : StringComparer.Ordinal.Compare(left.Org, right.Org);
        });

        return repositories.ToArray();
    }

    private static string[] RunGit(string cwd, string arguments)
    {
        try
        {
            var psi = new ProcessStartInfo("git", arguments)
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = cwd
            };

            using var process = Process.Start(psi);
            if (process is null)
            {
                return [];
            }

            var outputTask = process.StandardOutput.ReadToEndAsync();
            var errorTask = process.StandardError.ReadToEndAsync();
            if (!process.WaitForExit(5000))
            {
                try
                {
                    process.Kill(entireProcessTree: true);
                }
                catch
                {
                }

                _ = Task.WaitAll(new Task[] { outputTask, errorTask }, 5000);
                return [];
            }

            if (!Task.WaitAll(new Task[] { outputTask, errorTask }, 5000))
            {
                return [];
            }

            var output = outputTask.Result;
            return output.Split('\n', StringSplitOptions.RemoveEmptyEntries);
        }
        catch
        {
            return [];
        }
    }

    private static string[] FetchWorktreeBranches(string cwd)
    {
        var branches = new List<string>();
        foreach (var line in RunGit(cwd, "worktree list --porcelain"))
        {
            var trimmed = line.Trim();
            if (trimmed.StartsWith("branch refs/heads/"))
            {
                branches.Add(trimmed["branch refs/heads/".Length..]);
            }
        }

        return branches.ToArray();
    }

    private static string[] FetchCheckoutableBranches(string cwd, string[] worktreeBranches)
    {
        var branches = new List<string>();
        foreach (var line in RunGit(cwd, "branch --format=%(refname:short)"))
        {
            var trimmed = line.Trim();
            if (trimmed.Length > 0 &&
                !worktreeBranches.Contains(trimmed, StringComparer.OrdinalIgnoreCase))
            {
                branches.Add(trimmed);
            }
        }

        return branches.ToArray();
    }

    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }
}

public class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new WorktreeCommandPredictor();
        WorktreeCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        WorktreeCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, WorktreeCommandPredictor.PredictorId);
    }
}
