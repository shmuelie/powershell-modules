namespace Shmuelie.Tui;

/// <summary>
/// Incremental substring + subsequence fuzzy filter over candidates.
/// </summary>
public static class TuiFilterEngine
{
    public static IReadOnlyList<TuiCandidate> Filter(IReadOnlyList<TuiCandidate> candidates, string? query)
    {
        if (string.IsNullOrWhiteSpace(query))
        {
            return candidates;
        }

        string trimmed = query.Trim();
        var scored = new List<(TuiCandidate Candidate, int Score)>(candidates.Count);

        foreach (TuiCandidate candidate in candidates)
        {
            int labelScore = ScoreText(candidate.Label, trimmed);
            int searchScore = ScoreText(candidate.SearchText, trimmed);
            int best = Math.Max(labelScore, searchScore > 0 ? searchScore - 5 : 0);
            if (best > 0)
            {
                scored.Add((candidate, best));
            }
        }

        // Sort descending by match quality, preserving original order on ties.
        scored.Sort(static (a, b) =>
        {
            int cmp = b.Score.CompareTo(a.Score);
            return cmp != 0 ? cmp : a.Candidate.OriginalIndex.CompareTo(b.Candidate.OriginalIndex);
        });

        var result = new List<TuiCandidate>(scored.Count);
        foreach ((TuiCandidate candidate, _) in scored)
        {
            result.Add(candidate);
        }

        return result;
    }

    internal static int ScoreText(string text, string query)
    {
        if (string.IsNullOrEmpty(text) || string.IsNullOrEmpty(query))
        {
            return 0;
        }

        if (string.Equals(text, query, StringComparison.OrdinalIgnoreCase))
        {
            return 1000;
        }

        if (text.StartsWith(query, StringComparison.OrdinalIgnoreCase))
        {
            return 800;
        }

        int substringIndex = text.IndexOf(query, StringComparison.OrdinalIgnoreCase);
        if (substringIndex >= 0)
        {
            // Prefer word-boundary and earlier substring matches.
            int bonus = substringIndex == 0 || !char.IsLetterOrDigit(text[substringIndex - 1]) ? 50 : 0;
            return 600 + bonus - Math.Min(substringIndex, 100);
        }

        // Multi-token AND match (space-separated tokens all present).
        string[] tokens = query.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (tokens.Length > 1)
        {
            bool allFound = true;
            foreach (string token in tokens)
            {
                if (text.IndexOf(token, StringComparison.OrdinalIgnoreCase) < 0)
                {
                    allFound = false;
                    break;
                }
            }

            if (allFound)
            {
                return 450;
            }
        }

        // Case-insensitive fuzzy subsequence match.
        int qi = 0;
        int consecutive = 0;
        int score = 0;
        for (int ti = 0; ti < text.Length && qi < query.Length; ti++)
        {
            if (char.ToUpperInvariant(text[ti]) == char.ToUpperInvariant(query[qi]))
            {
                qi++;
                consecutive++;
                score += 10 + (consecutive * 3);
                if (ti == 0 || !char.IsLetterOrDigit(text[ti - 1]))
                {
                    score += 8;
                }
            }
            else
            {
                consecutive = 0;
            }
        }

        return qi == query.Length ? Math.Min(400, score) : 0;
    }
}
