using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Shmuelie.Tui;

/// <summary>
/// Sanitization, display-width measurement, and grapheme-safe truncation helpers
/// for untrusted terminal text.
/// </summary>
public static partial class TerminalSafety
{
    // Strip CSI, OSC, DCS/APC/PM/SOS, and 2-byte ESC sequences.
    private static readonly Regex AnsiEscapeRegex = new(
        @"\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[PX^_][^\x1B]*\x1B\\|[@-Z\\-_])",
        RegexOptions.Compiled);

    /// <summary>
    /// Removes ANSI/VT escape sequences, C0/C1 control characters, and directional
    /// override characters from single-line terminal text.
    /// </summary>
    public static string SanitizeSingleLine(string? text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return string.Empty;
        }

        string stripped = AnsiEscapeRegex.Replace(text, string.Empty);
        var sb = new StringBuilder(stripped.Length);
        foreach (Rune rune in stripped.EnumerateRunes())
        {
            int val = rune.Value;
            if (val == '\r' || val == '\n' || val == '\t')
            {
                sb.Append(' ');
                continue;
            }

            if (IsUnsafeControlRune(val))
            {
                continue;
            }

            sb.Append(rune.ToString());
        }

        return sb.ToString();
    }

    /// <summary>
    /// Sanitizes multi-line text by splitting on line breaks and sanitizing each line.
    /// </summary>
    public static IReadOnlyList<string> SanitizeLines(string? text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return Array.Empty<string>();
        }

        string normalized = text.Replace("\r\n", "\n").Replace('\r', '\n');
        string[] rawLines = normalized.Split('\n');
        var result = new List<string>(rawLines.Length);
        foreach (string line in rawLines)
        {
            result.Add(SanitizeSingleLine(line));
        }

        return result;
    }

    /// <summary>
    /// Measures terminal cell width using grapheme clusters (handling combining
    /// marks, East Asian wide characters, and emoji).
    /// </summary>
    public static int MeasureDisplayWidth(string? text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return 0;
        }

        int total = 0;
        TextElementEnumerator enumerator = StringInfo.GetTextElementEnumerator(text);
        while (enumerator.MoveNext())
        {
            total += MeasureGraphemeWidth(enumerator.GetTextElement());
        }

        return total;
    }

    /// <summary>
    /// Truncates sanitized text to fit within <paramref name="maxColumns"/> terminal
    /// cells without splitting grapheme clusters or surrogate pairs.
    /// </summary>
    public static string TruncateToWidth(string? text, int maxColumns)
    {
        if (maxColumns <= 0 || string.IsNullOrEmpty(text))
        {
            return string.Empty;
        }

        string clean = SanitizeSingleLine(text);
        if (MeasureDisplayWidth(clean) <= maxColumns)
        {
            return clean;
        }

        if (maxColumns <= 3)
        {
            return new string('.', maxColumns);
        }

        int budget = maxColumns - 3;
        var sb = new StringBuilder(clean.Length);
        int used = 0;
        TextElementEnumerator enumerator = StringInfo.GetTextElementEnumerator(clean);
        while (enumerator.MoveNext())
        {
            string element = enumerator.GetTextElement();
            int w = MeasureGraphemeWidth(element);
            if (used + w > budget)
            {
                break;
            }

            sb.Append(element);
            used += w;
        }

        sb.Append("...");
        return sb.ToString();
    }

    /// <summary>
    /// Pads sanitized and truncated text to exact <paramref name="width"/> columns.
    /// </summary>
    public static string FitToWidth(string? text, int width)
    {
        if (width <= 0)
        {
            return string.Empty;
        }

        string truncated = TruncateToWidth(text, width);
        int used = MeasureDisplayWidth(truncated);
        int pad = width - used;
        return pad > 0 ? truncated + new string(' ', pad) : truncated;
    }

    private static bool IsUnsafeControlRune(int val)
    {
        if (val <= 0x1F || (val >= 0x7F && val <= 0x9F))
        {
            return true;
        }

        // BiDi override / isolate controls that can spoof terminal output.
        if ((val >= 0x202A && val <= 0x202E) || (val >= 0x2066 && val <= 0x2069))
        {
            return true;
        }

        return false;
    }

    private static int MeasureGraphemeWidth(string grapheme)
    {
        if (string.IsNullOrEmpty(grapheme))
        {
            return 0;
        }

        // Emoji ZWJ sequences and variation-selector emoji render as 2 cells.
        bool hasEmojiPresentation = false;
        int baseWidth = 0;

        foreach (Rune rune in grapheme.EnumerateRunes())
        {
            int val = rune.Value;
            if (val == 0x200D) // ZWJ
            {
                hasEmojiPresentation = true;
                continue;
            }

            if (val == 0xFE0F) // Emoji presentation selector
            {
                hasEmojiPresentation = true;
                continue;
            }

            if (val == 0xFE0E) // Text presentation selector
            {
                continue;
            }

            UnicodeCategory cat = Rune.GetUnicodeCategory(rune);
            if (cat is UnicodeCategory.NonSpacingMark or UnicodeCategory.EnclosingMark or UnicodeCategory.Format)
            {
                continue;
            }

            int w = GetRuneCellWidth(val);
            if (w > baseWidth)
            {
                baseWidth = w;
            }
        }

        if (hasEmojiPresentation && baseWidth < 2)
        {
            return 2;
        }

        return baseWidth;
    }

    private static int GetRuneCellWidth(int val)
    {
        if (val == 0)
        {
            return 0;
        }

        // East Asian Wide / Fullwidth & common emoji blocks.
        if (val >= 0x1100 && (
            val <= 0x115F ||
            val == 0x2329 || val == 0x232A ||
            (val >= 0x2E80 && val <= 0xA4CF && val != 0x303F) ||
            (val >= 0xAC00 && val <= 0xD7A3) ||
            (val >= 0xF900 && val <= 0xFAFF) ||
            (val >= 0xFE10 && val <= 0xFE19) ||
            (val >= 0xFE30 && val <= 0xFE6F) ||
            (val >= 0xFF00 && val <= 0xFF60) ||
            (val >= 0xFFE0 && val <= 0xFFE6) ||
            (val >= 0x1F300 && val <= 0x1FAFF) ||
            (val >= 0x20000 && val <= 0x2FFFD) ||
            (val >= 0x30000 && val <= 0x3FFFD)))
        {
            return 2;
        }

        return 1;
    }
}
