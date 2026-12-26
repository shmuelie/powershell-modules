using System.Management.Automation;
using System.Management.Automation.Language;

namespace WindowsCliPredictor;

internal static class CliFormatting
{
    public static string NormalizeCommandName(string commandName)
    {
        if (string.IsNullOrWhiteSpace(commandName))
        {
            return string.Empty;
        }

        var trimmed = commandName.Trim();
        var fileName = Path.GetFileName(trimmed);
        return string.IsNullOrWhiteSpace(fileName) ? trimmed : fileName;
    }

    public static string FormatLiteralArgument(string value)
    {
        if (string.IsNullOrEmpty(value))
        {
            return "''";
        }

        var ast = Parser.ParseInput($"_ {value}", out _, out var errors);
        if (errors.Length == 0 &&
            ast.EndBlock.Statements.Count == 1 &&
            ast.EndBlock.Statements[0] is PipelineAst { PipelineElements.Count: 1 } pipeline &&
            pipeline.PipelineElements[0] is CommandAst { CommandElements.Count: 2, Redirections.Count: 0 } command &&
            ((command.CommandElements[1] is StringConstantExpressionAst { StringConstantType: StringConstantType.BareWord } literal &&
              string.Equals(literal.Value, value, StringComparison.Ordinal)) ||
             (command.CommandElements[1] is ConstantExpressionAst num &&
              string.Equals(num.Extent.Text, value, StringComparison.Ordinal) &&
              value.All(char.IsAsciiDigit))))
        {
            return value;
        }

        return $"'{CodeGeneration.EscapeSingleQuotedStringContent(value)}'";
    }

    public static List<T> FilterAndRank<T>(
        IEnumerable<T> items,
        Func<T, string> keySelector,
        string filter,
        bool allowSubstring)
    {
        var prefixMatches = new List<T>();
        var substringMatches = new List<T>();

        foreach (var item in items)
        {
            var key = keySelector(item);
            if (string.IsNullOrEmpty(filter))
            {
                prefixMatches.Add(item);
            }
            else if (key.StartsWith(filter, StringComparison.OrdinalIgnoreCase))
            {
                prefixMatches.Add(item);
            }
            else if (allowSubstring && key.Contains(filter, StringComparison.OrdinalIgnoreCase))
            {
                substringMatches.Add(item);
            }
        }

        if (substringMatches.Count > 0)
        {
            prefixMatches.AddRange(substringMatches);
        }

        return prefixMatches;
    }

    public static IReadOnlyList<CliCandidate> CompleteFlags(
        IEnumerable<FlagSpec> flags,
        string activeToken,
        bool isTabCompletion)
    {
        var matches = FilterAndRank(flags, f => f.Name, activeToken, allowSubstring: !isTabCompletion);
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

    public static IReadOnlyList<CliCandidate> CompleteLocalPaths(
        string activeToken,
        string currentDirectory,
        bool directoriesOnly = false)
    {
        try
        {
            var baseDir = string.IsNullOrWhiteSpace(currentDirectory)
                ? Environment.CurrentDirectory
                : currentDirectory;

            string searchDir;
            string namePrefix;
            string displayDirPrefix;

            if (string.IsNullOrEmpty(activeToken))
            {
                searchDir = baseDir;
                namePrefix = string.Empty;
                displayDirPrefix = string.Empty;
            }
            else
            {
                var lastSep = activeToken.LastIndexOfAny(['\\', '/']);
                if (lastSep >= 0)
                {
                    var dirPart = activeToken[..(lastSep + 1)];
                    namePrefix = activeToken[(lastSep + 1)..];
                    searchDir = Path.IsPathRooted(dirPart)
                        ? dirPart
                        : Path.GetFullPath(Path.Combine(baseDir, dirPart));
                    displayDirPrefix = dirPart;
                }
                else
                {
                    searchDir = baseDir;
                    namePrefix = activeToken;
                    displayDirPrefix = string.Empty;
                }
            }

            if (!Directory.Exists(searchDir))
            {
                return [];
            }

            var separator = displayDirPrefix.Contains('/') ? '/' : Path.DirectorySeparatorChar;
            var entries = new List<(string Display, bool IsDirectory)>();
            const int maxEntries = 64;

            foreach (var entryPath in Directory.EnumerateFileSystemEntries(searchDir))
            {
                var entryName = Path.GetFileName(entryPath);
                if (string.IsNullOrEmpty(entryName))
                {
                    continue;
                }

                if (!string.IsNullOrEmpty(namePrefix) &&
                    !entryName.StartsWith(namePrefix, StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                var isDir = Directory.Exists(entryPath);
                if (directoriesOnly && !isDir)
                {
                    continue;
                }

                var display = isDir
                    ? $"{displayDirPrefix}{entryName}{separator}"
                    : $"{displayDirPrefix}{entryName}";
                entries.Add((display, isDir));
                if (entries.Count >= maxEntries)
                {
                    break;
                }
            }

            entries.Sort((a, b) =>
            {
                var dirCmp = b.IsDirectory.CompareTo(a.IsDirectory);
                return dirCmp != 0 ? dirCmp : StringComparer.OrdinalIgnoreCase.Compare(a.Display, b.Display);
            });

            var results = new List<CliCandidate>(entries.Count);
            foreach (var entry in entries)
            {
                results.Add(new CliCandidate(
                    CompletionText: entry.Display,
                    ListItemText: Path.GetFileName(entry.Display.TrimEnd('\\', '/')),
                    ToolTip: entry.IsDirectory ? "Directory" : "File",
                    ResultType: entry.IsDirectory
                        ? CompletionResultType.ProviderContainer
                        : CompletionResultType.ProviderItem));
            }

            return results;
        }
        catch
        {
            return [];
        }
    }
}
