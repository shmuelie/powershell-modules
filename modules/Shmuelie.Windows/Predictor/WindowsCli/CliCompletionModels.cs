using System.Management.Automation;

namespace WindowsCliPredictor;

internal sealed record CliArgumentToken(
    string Value,
    string RawText,
    bool IsQuoted,
    bool IsParameter);

internal sealed record CliCommandContext(
    string CommandName,
    string RawInput,
    string Prefix,
    string ActiveToken,
    string ActiveTokenRaw,
    bool EndsWithWhitespace,
    IReadOnlyList<CliArgumentToken> PrecedingTokens,
    bool IsTabCompletion,
    string CurrentDirectory);

internal sealed record CliCandidate(
    string CompletionText,
    string? ListItemText = null,
    string? ToolTip = null,
    CompletionResultType ResultType = CompletionResultType.ParameterValue,
    bool AlreadyFormatted = false);

internal sealed record FlagSpec(string Name, string ToolTip, bool TakesValue);

internal interface ICliCommandHandler
{
    IReadOnlyList<string> CommandNames { get; }
    IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken);
}
