using System.Management.Automation;
using System.Management.Automation.Language;

namespace UtilitiesCliPredictor;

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
            command.CommandElements[1] is StringConstantExpressionAst { StringConstantType: StringConstantType.BareWord } literal &&
            string.Equals(literal.Value, value, StringComparison.Ordinal))
        {
            return value;
        }

        return $"'{CodeGeneration.EscapeSingleQuotedStringContent(value)}'";
    }

    public static string FormatFlagArgument(string flag) => flag;

    public static bool IsWindowsDrivePath(string value) =>
        value.Length >= 2 &&
        char.IsAsciiLetter(value[0]) &&
        value[1] == ':' &&
        (value.Length == 2 || value[2] is '\\' or '/');

    public static bool LooksLikeLocalPath(string value)
    {
        if (string.IsNullOrEmpty(value))
        {
            return false;
        }

        if (IsWindowsDrivePath(value))
        {
            return true;
        }

        if (value.StartsWith("./", StringComparison.Ordinal) ||
            value.StartsWith(".\\", StringComparison.Ordinal) ||
            value.StartsWith("../", StringComparison.Ordinal) ||
            value.StartsWith("..\\", StringComparison.Ordinal) ||
            value.StartsWith("~/", StringComparison.Ordinal) ||
            value.StartsWith("~\\", StringComparison.Ordinal) ||
            value.StartsWith("/", StringComparison.Ordinal) ||
            value.StartsWith("\\", StringComparison.Ordinal) ||
            value is "." or ".." or "~")
        {
            return true;
        }

        return value.Contains(Path.DirectorySeparatorChar) || value.Contains(Path.AltDirectorySeparatorChar);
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

    public static IReadOnlyList<CliCandidate> CompleteLocalPaths(
        string activeToken,
        string currentDirectory,
        bool directoriesOnly = false,
        IReadOnlyCollection<string>? preferredExtensions = null)
    {
        try
        {
            var expanded = ExpandTildePath(activeToken, out var usedTildePrefix);
            string searchDir;
            string namePrefix;
            string displayDirPrefix;

            if (string.IsNullOrEmpty(expanded))
            {
                searchDir = string.IsNullOrWhiteSpace(currentDirectory)
                    ? Environment.CurrentDirectory
                    : currentDirectory;
                namePrefix = string.Empty;
                displayDirPrefix = string.Empty;
            }
            else
            {
                var lastSep = expanded.LastIndexOfAny(['\\', '/']);
                if (lastSep >= 0)
                {
                    var dirPart = expanded[..(lastSep + 1)];
                    namePrefix = expanded[(lastSep + 1)..];
                    searchDir = Path.IsPathRooted(dirPart)
                        ? dirPart
                        : Path.GetFullPath(Path.Combine(
                            string.IsNullOrWhiteSpace(currentDirectory) ? Environment.CurrentDirectory : currentDirectory,
                            dirPart));

                    if (usedTildePrefix)
                    {
                        var rawLastSep = activeToken.LastIndexOfAny(['\\', '/']);
                        displayDirPrefix = rawLastSep >= 0 ? activeToken[..(rawLastSep + 1)] : "~/";
                    }
                    else
                    {
                        displayDirPrefix = dirPart;
                    }
                }
                else
                {
                    searchDir = string.IsNullOrWhiteSpace(currentDirectory)
                        ? Environment.CurrentDirectory
                        : currentDirectory;
                    namePrefix = expanded;
                    displayDirPrefix = string.Empty;
                }
            }

            if (!Directory.Exists(searchDir))
            {
                return [];
            }

            var separator = displayDirPrefix.Contains('/')
                ? '/'
                : Path.DirectorySeparatorChar;
            var entries = new List<(string Display, bool IsDirectory, bool Preferred)>();
            var maxEntries = 64;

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

                var preferred = !isDir && preferredExtensions is not null &&
                    preferredExtensions.Any(ext => entryName.EndsWith(ext, StringComparison.OrdinalIgnoreCase));
                var display = isDir
                    ? $"{displayDirPrefix}{entryName}{separator}"
                    : $"{displayDirPrefix}{entryName}";
                entries.Add((display, isDir, preferred));

                if (entries.Count >= maxEntries)
                {
                    break;
                }
            }

            entries.Sort((a, b) =>
            {
                var prefCmp = b.Preferred.CompareTo(a.Preferred);
                if (prefCmp != 0)
                {
                    return prefCmp;
                }

                var dirCmp = b.IsDirectory.CompareTo(a.IsDirectory);
                if (dirCmp != 0)
                {
                    return dirCmp;
                }

                return StringComparer.OrdinalIgnoreCase.Compare(a.Display, b.Display);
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

    internal static string? GetUserHomeDirectory()
    {
        if (OperatingSystem.IsWindows())
        {
            var userProfile = Environment.GetEnvironmentVariable("USERPROFILE");
            if (!string.IsNullOrWhiteSpace(userProfile))
            {
                return userProfile;
            }
        }
        else
        {
            var home = Environment.GetEnvironmentVariable("HOME");
            if (!string.IsNullOrWhiteSpace(home))
            {
                return home;
            }
        }

        var fallback = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        return string.IsNullOrWhiteSpace(fallback) ? null : fallback;
    }

    internal static string ExpandTildePath(string path, out bool usedTilde)
    {
        usedTilde = false;
        if (string.IsNullOrEmpty(path) || path[0] != '~')
        {
            return path;
        }

        if (path.Length > 1 && path[1] is not ('/' or '\\'))
        {
            return path;
        }

        var home = GetUserHomeDirectory();
        if (string.IsNullOrWhiteSpace(home))
        {
            return path;
        }

        usedTilde = true;
        if (path.Length == 1)
        {
            return home;
        }

        var rest = path[2..];
        return Path.Combine(home, rest);
    }
}
