using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Management.Automation;
using System.Text;

namespace Shmuelie.Copilot
{
    public sealed class WorkspaceMetadata
    {
        public string Cwd;
        public string UpdatedAt;
        public string Summary;
        public string Branch;
        public string Repository;
        public string CreatedAt;
        public string Name;
    }

    public sealed class ScannedResumeCandidate
    {
        public string Id;
        public string Path;
        public string Name;
        public string Summary;
        public string Cwd;
        public string Branch;
        public string Repository;
        public DateTimeOffset? UpdatedAt;
        public bool NeedsIdentityRecovery;
    }

    public sealed class ScannedSessionEntry
    {
        public string Id;
        public string Path;
        public string DisplayName;
        public string Cwd;
        public string Branch;
        public string Repository;
        public DateTimeOffset? CreatedAt;
        public DateTimeOffset? UpdatedAt;
        public bool HasCreatedAt;
        public bool HasUpdatedAt;
        public string TimestampErrorField;
        public string TimestampErrorPath;
        public bool NeedsIdentityRecovery;
    }

    public static class SessionStoreScanner
    {
        private readonly struct LineSpan
        {
            public readonly int Start;
            public readonly int Length;
            public LineSpan(int start, int length) { Start = start; Length = length; }
        }

        public static WorkspaceMetadata ParseWorkspaceFields(string content)
        {
            var result = new WorkspaceMetadata();
            if (string.IsNullOrEmpty(content))
                return result;

            var lines = SplitLineSpans(content);
            bool hasCwd = false, hasUpdatedAt = false, hasSummary = false, hasBranch = false,
                hasRepository = false, hasCreatedAt = false, hasName = false;

            ReadOnlySpan<char> span = content.AsSpan();
            for (int i = 0; i < lines.Count; i++)
            {
                ReadOnlySpan<char> line = span.Slice(lines[i].Start, lines[i].Length);
                if (!TryParseMapping(line, out int baseIndent, out ReadOnlySpan<char> field, out ReadOnlySpan<char> valueTrimmed))
                    continue;

                bool isBlock = false;
                char blockStyle = '\0';
                char blockChomp = '\0';
                int blockEnd = -1;

                if (valueTrimmed.Length > 0 && (valueTrimmed[0] == '|' || valueTrimmed[0] == '>'))
                {
                    if (TryParseBlockHeader(valueTrimmed, out blockStyle, out blockChomp))
                    {
                        isBlock = true;
                        blockEnd = FindBlockEnd(span, lines, i, baseIndent);
                    }
                }

                if (!hasName && field.Equals("name", StringComparison.InvariantCultureIgnoreCase))
                {
                    hasName = true;
                    result.Name = isBlock
                        ? DecodeBlockScalar(span, lines, i, blockEnd, blockStyle, blockChomp)
                        : DecodeFlowScalar(valueTrimmed);
                }
                else if (!hasSummary && field.Equals("summary", StringComparison.InvariantCultureIgnoreCase))
                {
                    hasSummary = true;
                    result.Summary = isBlock
                        ? DecodeBlockScalar(span, lines, i, blockEnd, blockStyle, blockChomp)
                        : DecodeFlowScalar(valueTrimmed);
                }
                else if (!hasBranch && field.Equals("branch", StringComparison.InvariantCultureIgnoreCase))
                {
                    hasBranch = true;
                    result.Branch = isBlock
                        ? DecodeBlockScalar(span, lines, i, blockEnd, blockStyle, blockChomp)
                        : DecodeFlowScalar(valueTrimmed);
                }
                else if (!hasCwd && field.Equals("cwd", StringComparison.InvariantCultureIgnoreCase))
                {
                    hasCwd = true;
                    result.Cwd = isBlock
                        ? DecodeBlockScalar(span, lines, i, blockEnd, blockStyle, blockChomp)
                        : DecodeFlowScalar(valueTrimmed);
                }
                else if (!hasRepository && field.Equals("repository", StringComparison.InvariantCultureIgnoreCase))
                {
                    hasRepository = true;
                    result.Repository = isBlock
                        ? DecodeBlockScalar(span, lines, i, blockEnd, blockStyle, blockChomp)
                        : DecodeFlowScalar(valueTrimmed);
                }
                else if (!hasUpdatedAt && field.Equals("updated_at", StringComparison.InvariantCultureIgnoreCase))
                {
                    hasUpdatedAt = true;
                    result.UpdatedAt = isBlock
                        ? DecodeBlockScalar(span, lines, i, blockEnd, blockStyle, blockChomp)
                        : DecodeFlowScalar(valueTrimmed);
                }
                else if (!hasCreatedAt && field.Equals("created_at", StringComparison.InvariantCultureIgnoreCase))
                {
                    hasCreatedAt = true;
                    result.CreatedAt = isBlock
                        ? DecodeBlockScalar(span, lines, i, blockEnd, blockStyle, blockChomp)
                        : DecodeFlowScalar(valueTrimmed);
                }

                if (hasName && hasSummary && hasBranch && hasCwd && hasRepository && hasUpdatedAt && hasCreatedAt)
                    break;

                if (isBlock)
                    i = blockEnd - 1;
            }

            return result;
        }

        public static List<ScannedResumeCandidate> ScanResumeCandidates(
            string sessionStateDir,
            string scopeCwd,
            string scopeRepository,
            string scopeBranch,
            string[] ignoredSessionNames,
            string prefix,
            bool requireUpdatedAt)
        {
            var results = new List<ScannedResumeCandidate>();
            if (string.IsNullOrEmpty(sessionStateDir) || !Directory.Exists(sessionStateDir))
                return results;

            string rootFull = EnsureTrailingSeparator(Path.GetFullPath(sessionStateDir));
            StringComparison pathComparison = Path.DirectorySeparatorChar == '\\'
                ? StringComparison.OrdinalIgnoreCase
                : StringComparison.Ordinal;

            HashSet<string> ignored = (ignoredSessionNames != null && ignoredSessionNames.Length > 0)
                ? new HashSet<string>(ignoredSessionNames, StringComparer.OrdinalIgnoreCase)
                : null;
            bool hasPrefix = !string.IsNullOrEmpty(prefix);
            bool hasRepoAndBranchScope = !string.IsNullOrEmpty(scopeRepository) && !string.IsNullOrEmpty(scopeBranch);
            bool adoScope = hasRepoAndBranchScope && IsAdoScope(scopeRepository);

            foreach (string dirPath in Directory.EnumerateDirectories(sessionStateDir))
            {
                string id = Path.GetFileName(dirPath);
                if (hasPrefix && !id.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                    continue;
                if (!IsValidDirectChild(rootFull, dirPath, id, pathComparison))
                    throw new InvalidOperationException($"Invalid Copilot session directory '{id}'.");

                string wsFile = Path.Combine(dirPath, "workspace.yaml");
                if (!File.Exists(wsFile))
                    continue;

                string content = File.ReadAllText(wsFile);
                WorkspaceMetadata ws = ParseWorkspaceFields(content);
                if (requireUpdatedAt && string.IsNullOrEmpty(ws.UpdatedAt))
                    continue;

                string firstNameLine = GetFirstLineTrimmed(ws.Name);
                if (ignored != null && !string.IsNullOrEmpty(firstNameLine) && ignored.Contains(firstNameLine))
                    continue;

                string displayName = firstNameLine ?? ws.Summary ?? "(no summary)";
                bool needsRecovery = false;
                if (hasRepoAndBranchScope)
                {
                    if (!string.IsNullOrEmpty(ws.Branch) && !string.Equals(ws.Branch, scopeBranch, StringComparison.Ordinal))
                        continue;
                    if (!string.IsNullOrEmpty(ws.Repository) && !IsRepositoryCompatible(ws.Repository, scopeRepository))
                        continue;

                    bool legacy = adoScope && IsLegacyAdoRepository(ws.Repository);
                    if (!string.IsNullOrEmpty(ws.Repository) && !string.IsNullOrEmpty(ws.Branch) && !legacy)
                    {
                        if (!string.Equals(ws.Repository, scopeRepository, StringComparison.OrdinalIgnoreCase) ||
                            !string.Equals(ws.Branch, scopeBranch, StringComparison.Ordinal))
                            continue;
                    }
                    else
                    {
                        needsRecovery = true;
                    }
                }
                else
                {
                    if (!string.Equals(ws.Cwd, scopeCwd, StringComparison.OrdinalIgnoreCase))
                        continue;
                }

                DateTimeOffset? updatedAt = string.IsNullOrEmpty(ws.UpdatedAt)
                    ? (DateTimeOffset?)null
                    : DateTimeOffset.Parse(ws.UpdatedAt);
                results.Add(new ScannedResumeCandidate
                {
                    Id = id,
                    Path = dirPath,
                    Name = displayName,
                    Summary = displayName,
                    Cwd = ws.Cwd,
                    Branch = ws.Branch,
                    Repository = ws.Repository,
                    UpdatedAt = updatedAt,
                    NeedsIdentityRecovery = needsRecovery
                });
            }

            return results;
        }

        public static List<ScannedSessionEntry> ScanSessions(
            string sessionStateDir,
            string singleTargetDir,
            string filterRepository,
            string filterBranch,
            string filterCwd,
            string filterSummary,
            DateTimeOffset? cutoff,
            string scopeCwd,
            string scopeRepository,
            string scopeBranch,
            bool useScope)
        {
            var results = new List<ScannedSessionEntry>();
            IEnumerable<string> dirs;
            if (!string.IsNullOrEmpty(singleTargetDir))
            {
                dirs = new[] { singleTargetDir };
            }
            else
            {
                if (string.IsNullOrEmpty(sessionStateDir) || !Directory.Exists(sessionStateDir))
                    return results;
                string rootFull = EnsureTrailingSeparator(Path.GetFullPath(sessionStateDir));
                StringComparison pathComparison = Path.DirectorySeparatorChar == '\\'
                    ? StringComparison.OrdinalIgnoreCase
                    : StringComparison.Ordinal;
                var dirList = new List<string>();
                foreach (string candidate in Directory.EnumerateDirectories(sessionStateDir))
                {
                    string id = Path.GetFileName(candidate);
                    if (!IsValidDirectChild(rootFull, candidate, id, pathComparison))
                        throw new InvalidOperationException($"Invalid Copilot session directory '{id}'.");
                    dirList.Add(candidate);
                }
                dirs = dirList;
            }

            WildcardPattern repoPattern = CreateWildcard(filterRepository);
            WildcardPattern branchPattern = CreateWildcard(filterBranch);
            WildcardPattern cwdPattern = CreateWildcard(filterCwd);
            WildcardPattern summaryPattern = CreateWildcard(filterSummary);

            bool hasRepoAndBranchScope = useScope && !string.IsNullOrEmpty(scopeRepository) && !string.IsNullOrEmpty(scopeBranch);
            bool adoScope = hasRepoAndBranchScope && IsAdoScope(scopeRepository);

            foreach (string dirPath in dirs)
            {
                string id = Path.GetFileName(dirPath);
                string wsFile = Path.Combine(dirPath, "workspace.yaml");
                if (!File.Exists(wsFile))
                    continue;

                string content = File.ReadAllText(wsFile);
                WorkspaceMetadata ws = ParseWorkspaceFields(content);
                string firstNameLine = GetFirstLineTrimmed(ws.Name);

                DateTimeOffset parsedCreatedAt = default;
                bool hasCreatedAt = false;
                if (!string.IsNullOrEmpty(ws.CreatedAt))
                {
                    if (!DateTimeOffset.TryParse(ws.CreatedAt, out parsedCreatedAt))
                    {
                        results.Add(new ScannedSessionEntry
                        {
                            Id = id,
                            Path = dirPath,
                            TimestampErrorField = "created_at",
                            TimestampErrorPath = wsFile
                        });
                        continue;
                    }
                    hasCreatedAt = true;
                }

                DateTimeOffset parsedUpdatedAt = default;
                bool hasUpdatedAt = false;
                if (!string.IsNullOrEmpty(ws.UpdatedAt))
                {
                    if (!DateTimeOffset.TryParse(ws.UpdatedAt, out parsedUpdatedAt))
                    {
                        results.Add(new ScannedSessionEntry
                        {
                            Id = id,
                            Path = dirPath,
                            TimestampErrorField = "updated_at",
                            TimestampErrorPath = wsFile
                        });
                        continue;
                    }
                    hasUpdatedAt = true;
                }

                string displayName = firstNameLine ?? ws.Summary ?? "(no summary)";

                if (repoPattern != null && (string.IsNullOrEmpty(ws.Repository) || !repoPattern.IsMatch(ws.Repository)))
                    continue;
                if (branchPattern != null && (string.IsNullOrEmpty(ws.Branch) || !branchPattern.IsMatch(ws.Branch)))
                    continue;
                if (cwdPattern != null && (string.IsNullOrEmpty(ws.Cwd) || !cwdPattern.IsMatch(ws.Cwd)))
                    continue;
                if (summaryPattern != null && (string.IsNullOrEmpty(displayName) || !summaryPattern.IsMatch(displayName)))
                    continue;
                if (cutoff.HasValue && (!hasUpdatedAt || parsedUpdatedAt >= cutoff.Value))
                    continue;

                bool needsRecovery = false;
                if (useScope)
                {
                    if (hasRepoAndBranchScope)
                    {
                        if (!string.IsNullOrEmpty(ws.Branch) && !string.Equals(ws.Branch, scopeBranch, StringComparison.Ordinal))
                            continue;
                        if (!string.IsNullOrEmpty(ws.Repository) && !IsRepositoryCompatible(ws.Repository, scopeRepository))
                            continue;

                        bool legacy = adoScope && IsLegacyAdoRepository(ws.Repository);
                        if (!string.IsNullOrEmpty(ws.Repository) && !string.IsNullOrEmpty(ws.Branch) && !legacy)
                        {
                            if (!string.Equals(ws.Repository, scopeRepository, StringComparison.OrdinalIgnoreCase) ||
                                !string.Equals(ws.Branch, scopeBranch, StringComparison.Ordinal))
                                continue;
                        }
                        else
                        {
                            needsRecovery = true;
                        }
                    }
                    else
                    {
                        if (!string.Equals(ws.Cwd, scopeCwd, StringComparison.OrdinalIgnoreCase))
                            continue;
                    }
                }

                results.Add(new ScannedSessionEntry
                {
                    Id = id,
                    Path = dirPath,
                    DisplayName = displayName,
                    Cwd = ws.Cwd,
                    Branch = ws.Branch,
                    Repository = ws.Repository,
                    CreatedAt = hasCreatedAt ? parsedCreatedAt : (DateTimeOffset?)null,
                    UpdatedAt = hasUpdatedAt ? parsedUpdatedAt : (DateTimeOffset?)null,
                    HasCreatedAt = hasCreatedAt,
                    HasUpdatedAt = hasUpdatedAt,
                    NeedsIdentityRecovery = needsRecovery
                });
            }

            return results;
        }

        public static int CountLines(string path)
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 65536);
            var buffer = new byte[65536];
            int firstRead = stream.Read(buffer, 0, buffer.Length);
            if (firstRead == 0)
                return 0;

            if (firstRead >= 2 && ((buffer[0] == 0xFF && buffer[1] == 0xFE) || (buffer[0] == 0xFE && buffer[1] == 0xFF)))
            {
                stream.Seek(0, SeekOrigin.Begin);
                using var reader = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true, bufferSize: 16384, leaveOpen: true);
                int count = 0;
                while (reader.ReadLine() != null)
                    count++;
                return count;
            }

            int startIdx = 0;
            if (firstRead >= 3 && buffer[0] == 0xEF && buffer[1] == 0xBB && buffer[2] == 0xBF)
            {
                startIdx = 3;
            }

            int lines = 0;
            bool prevWasCr = false;
            bool hasCharsOnCurrentLine = false;
            int read = firstRead;

            while (true)
            {
                for (int i = startIdx; i < read; i++)
                {
                    byte b = buffer[i];
                    if (b == (byte)'\n')
                    {
                        if (!prevWasCr)
                            lines++;
                        prevWasCr = false;
                        hasCharsOnCurrentLine = false;
                    }
                    else if (b == (byte)'\r')
                    {
                        lines++;
                        prevWasCr = true;
                        hasCharsOnCurrentLine = false;
                    }
                    else
                    {
                        prevWasCr = false;
                        hasCharsOnCurrentLine = true;
                    }
                }

                startIdx = 0;
                read = stream.Read(buffer, 0, buffer.Length);
                if (read == 0)
                    break;
            }

            if (hasCharsOnCurrentLine)
                lines++;

            return lines;
        }

        private static WildcardPattern CreateWildcard(string pattern)
        {
            return string.IsNullOrEmpty(pattern) ? null : new WildcardPattern(pattern, WildcardOptions.IgnoreCase);
        }

        private static bool IsAdoScope(string scopeRepository)
        {
            int firstSlash = scopeRepository.IndexOf('/');
            if (firstSlash < 0) return false;
            return scopeRepository.IndexOf('/', firstSlash + 1) >= 0;
        }

        private static bool IsLegacyAdoRepository(string repository)
        {
            if (string.IsNullOrEmpty(repository)) return false;
            if (repository.StartsWith("DefaultCollection/", StringComparison.OrdinalIgnoreCase))
                return true;
            int firstSlash = repository.IndexOf('/');
            if (firstSlash < 0) return false;
            return repository.IndexOf('/', firstSlash + 1) < 0;
        }

        private static bool IsRepositoryCompatible(string recorded, string canonical)
        {
            if (string.IsNullOrEmpty(recorded) || string.Equals(recorded, canonical, StringComparison.OrdinalIgnoreCase))
                return true;

            int first = canonical.IndexOf('/');
            if (first < 0) return false;
            int second = canonical.IndexOf('/', first + 1);
            if (second < 0 || canonical.IndexOf('/', second + 1) >= 0) return false;

            ReadOnlySpan<char> projectAndRepo = canonical.AsSpan(first + 1);
            if (recorded.AsSpan().Equals(projectAndRepo, StringComparison.OrdinalIgnoreCase))
                return true;

            const string prefix = "DefaultCollection/";
            if (recorded.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) &&
                recorded.AsSpan(prefix.Length).Equals(projectAndRepo, StringComparison.OrdinalIgnoreCase))
                return true;

            return false;
        }

        private static string GetFirstLineTrimmed(string name)
        {
            if (string.IsNullOrEmpty(name))
                return name;

            int nl = name.IndexOfAny(new[] { '\r', '\n' });
            return (nl >= 0 ? name.Substring(0, nl) : name).Trim();
        }

        private static string EnsureTrailingSeparator(string path)
        {
            char sep = Path.DirectorySeparatorChar;
            return path.EndsWith(sep) ? path : path + sep;
        }

        private static bool IsValidDirectChild(string rootFullWithSep, string candidatePath, string id, StringComparison comparison)
        {
            if (string.IsNullOrWhiteSpace(id) ||
                id == "." || id == ".." ||
                id.IndexOf('/') >= 0 || id.IndexOf('\\') >= 0 ||
                id.IndexOf(Path.VolumeSeparatorChar) >= 0 ||
                Path.IsPathRooted(id))
            {
                return false;
            }

            string candidateFull = Path.GetFullPath(candidatePath);
            string dir = Path.GetDirectoryName(candidateFull);
            if (dir == null) return false;
            string parentFull = EnsureTrailingSeparator(Path.GetFullPath(dir));
            return parentFull.Equals(rootFullWithSep, comparison);
        }

        private static List<LineSpan> SplitLineSpans(string content)
        {
            var lines = new List<LineSpan>();
            int start = 0;
            int len = content.Length;
            for (int i = 0; i < len; i++)
            {
                char c = content[i];
                if (c == '\r')
                {
                    lines.Add(new LineSpan(start, i - start));
                    if (i + 1 < len && content[i + 1] == '\n')
                        i++;
                    start = i + 1;
                }
                else if (c == '\n')
                {
                    lines.Add(new LineSpan(start, i - start));
                    start = i + 1;
                }
            }
            lines.Add(new LineSpan(start, len - start));
            return lines;
        }

        private static bool TryParseMapping(
            ReadOnlySpan<char> line,
            out int baseIndent,
            out ReadOnlySpan<char> field,
            out ReadOnlySpan<char> valueTrimmed)
        {
            baseIndent = 0;
            while (baseIndent < line.Length && (line[baseIndent] == ' ' || line[baseIndent] == '\t'))
                baseIndent++;

            int colonIdx = -1;
            for (int i = baseIndent; i < line.Length; i++)
            {
                char c = line[i];
                if (c == '#')
                    break;
                if (c == ':')
                {
                    colonIdx = i;
                    break;
                }
            }

            if (colonIdx <= baseIndent)
            {
                field = default;
                valueTrimmed = default;
                return false;
            }

            int fieldEnd = colonIdx;
            while (fieldEnd > baseIndent && char.IsWhiteSpace(line[fieldEnd - 1]))
                fieldEnd--;

            if (fieldEnd <= baseIndent)
            {
                field = default;
                valueTrimmed = default;
                return false;
            }

            field = line.Slice(baseIndent, fieldEnd - baseIndent);
            valueTrimmed = line.Slice(colonIdx + 1).Trim();
            return true;
        }

        private static bool TryParseBlockHeader(ReadOnlySpan<char> valueTrimmed, out char style, out char chomp)
        {
            style = valueTrimmed[0];
            chomp = '\0';
            int idx = 1;
            if (idx < valueTrimmed.Length && (valueTrimmed[idx] == '-' || valueTrimmed[idx] == '+'))
            {
                chomp = valueTrimmed[idx];
                idx++;
            }

            while (idx < valueTrimmed.Length && char.IsWhiteSpace(valueTrimmed[idx]))
                idx++;

            if (idx < valueTrimmed.Length && valueTrimmed[idx] != '#')
                return false;

            return true;
        }

        private static int FindBlockEnd(ReadOnlySpan<char> content, List<LineSpan> lines, int startIndex, int baseIndent)
        {
            int end = startIndex + 1;
            for (; end < lines.Count; end++)
            {
                ReadOnlySpan<char> line = content.Slice(lines[end].Start, lines[end].Length);
                int indent = 0;
                while (indent < line.Length && (line[indent] == ' ' || line[indent] == '\t'))
                    indent++;
                if (indent == line.Length)
                    continue;
                if (indent <= baseIndent)
                    break;
            }
            return end;
        }

        private static string DecodeBlockScalar(
            ReadOnlySpan<char> content,
            List<LineSpan> lines,
            int startIndex,
            int endIndex,
            char style,
            char chomp)
        {
            var blockLines = new List<string>();
            int blockIndent = -1;

            for (int i = startIndex + 1; i < endIndex; i++)
            {
                ReadOnlySpan<char> line = content.Slice(lines[i].Start, lines[i].Length);
                int indent = 0;
                while (indent < line.Length && (line[indent] == ' ' || line[indent] == '\t'))
                    indent++;

                if (indent == line.Length)
                {
                    blockLines.Add(string.Empty);
                    continue;
                }

                if (blockIndent < 0)
                    blockIndent = indent;

                int remove = Math.Min(blockIndent, line.Length);
                blockLines.Add(line.Slice(remove).ToString());
            }

            string text;
            if (style == '|')
            {
                text = string.Join("\n", blockLines);
            }
            else
            {
                var foldedLines = new List<string>();
                var paragraph = new List<string>();
                foreach (string line in blockLines)
                {
                    if (line.Length == 0)
                    {
                        if (paragraph.Count > 0)
                        {
                            foldedLines.Add(string.Join(" ", paragraph));
                            paragraph.Clear();
                        }
                        foldedLines.Add(string.Empty);
                    }
                    else
                    {
                        paragraph.Add(line.TrimEnd());
                    }
                }
                if (paragraph.Count > 0)
                    foldedLines.Add(string.Join(" ", paragraph));
                text = string.Join("\n", foldedLines);
            }

            if (chomp != '-')
                text += "\n";
            return text;
        }

        private static string DecodeFlowScalar(ReadOnlySpan<char> trimmed)
        {
            if (trimmed.Length == 0)
                return string.Empty;

            if (trimmed[0] == '\'')
            {
                var sb = new StringBuilder(trimmed.Length);
                for (int i = 1; i < trimmed.Length; i++)
                {
                    if (trimmed[i] == '\'')
                    {
                        if (i + 1 < trimmed.Length && trimmed[i + 1] == '\'')
                        {
                            sb.Append('\'');
                            i++;
                            continue;
                        }
                        return sb.ToString();
                    }
                    sb.Append(trimmed[i]);
                }
                return sb.ToString();
            }

            if (trimmed[0] == '"')
            {
                var sb = new StringBuilder(trimmed.Length);
                for (int i = 1; i < trimmed.Length; i++)
                {
                    char c = trimmed[i];
                    if (c == '"')
                        return sb.ToString();
                    if (c == '\\' && i + 1 < trimmed.Length)
                    {
                        i++;
                        switch (trimmed[i])
                        {
                            case 'n': sb.Append('\n'); break;
                            case 'r': sb.Append('\r'); break;
                            case 't': sb.Append('\t'); break;
                            case '"': sb.Append('"'); break;
                            case '\\': sb.Append('\\'); break;
                            default: sb.Append(trimmed[i]); break;
                        }
                        continue;
                    }
                    sb.Append(c);
                }
                return sb.ToString();
            }

            int hashIdx = trimmed.IndexOf('#');
            if (hashIdx >= 0)
            {
                for (int i = 1; i < trimmed.Length; i++)
                {
                    if (trimmed[i] == '#' && char.IsWhiteSpace(trimmed[i - 1]))
                        return trimmed.Slice(0, i).TrimEnd().ToString();
                }
            }

            return trimmed.ToString();
        }
    }
}
