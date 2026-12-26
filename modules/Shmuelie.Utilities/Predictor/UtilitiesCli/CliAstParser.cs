using System.Management.Automation.Language;

namespace UtilitiesCliPredictor;

internal static class CliAstParser
{
    public static bool TryParsePrediction(
        Ast? inputAst,
        string? rawInput,
        string? currentDirectory,
        out CliCommandContext context)
    {
        context = null!;
        if (string.IsNullOrWhiteSpace(rawInput) ||
            inputAst is not ScriptBlockAst { EndBlock.Statements.Count: 1 } scriptBlock ||
            scriptBlock.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipeline ||
            pipeline.PipelineElements[0] is not CommandAst commandAst ||
            commandAst.Redirections.Count != 0 ||
            commandAst.CommandElements.Count == 0)
        {
            return false;
        }

        if (!TryExtractCommandName(commandAst.CommandElements[0], out var commandName))
        {
            return false;
        }

        var endsWithWhitespace = rawInput.Length > 0 && char.IsWhiteSpace(rawInput[^1]);
        var elements = commandAst.CommandElements;
        var preceding = new List<CliArgumentToken>();

        if (endsWithWhitespace)
        {
            for (var index = 1; index < elements.Count; index++)
            {
                if (!TryExtractArgumentTokens(elements[index], preceding))
                {
                    return false;
                }
            }

            context = new CliCommandContext(
                CommandName: commandName,
                RawInput: rawInput,
                Prefix: rawInput,
                ActiveToken: string.Empty,
                ActiveTokenRaw: string.Empty,
                EndsWithWhitespace: true,
                PrecedingTokens: preceding,
                IsTabCompletion: false,
                CurrentDirectory: ResolveCurrentDirectory(currentDirectory));
            return true;
        }

        if (elements.Count < 2)
        {
            return false;
        }

        for (var index = 1; index < elements.Count - 1; index++)
        {
            if (!TryExtractArgumentTokens(elements[index], preceding))
            {
                return false;
            }
        }

        var activeElement = elements[^1];
        if (!TryExtractActiveElement(activeElement, rawInput, preceding, out var prefix, out var activeValue, out var activeRaw))
        {
            return false;
        }

        context = new CliCommandContext(
            CommandName: commandName,
            RawInput: rawInput,
            Prefix: prefix,
            ActiveToken: activeValue,
            ActiveTokenRaw: activeRaw,
            EndsWithWhitespace: false,
            PrecedingTokens: preceding,
            IsTabCompletion: false,
            CurrentDirectory: ResolveCurrentDirectory(currentDirectory));
        return true;
    }

    public static bool TryParseTabCompletion(
        string? commandName,
        string? wordToComplete,
        CommandAst? commandAst,
        int cursorPosition,
        string? currentDirectory,
        out CliCommandContext context)
    {
        context = null!;

        var resolvedCommandName = !string.IsNullOrWhiteSpace(commandName)
            ? CliFormatting.NormalizeCommandName(commandName)
            : (commandAst is not null && commandAst.CommandElements.Count > 0 &&
                TryExtractCommandName(commandAst.CommandElements[0], out var astName)
                ? astName
                : string.Empty);

        if (string.IsNullOrEmpty(resolvedCommandName))
        {
            return false;
        }

        var rawWord = wordToComplete ?? string.Empty;
        var unquotedWord = UnquoteWord(rawWord);
        var preceding = new List<CliArgumentToken>();

        if (commandAst is not null && commandAst.CommandElements.Count > 1)
        {
            var elements = commandAst.CommandElements;
            var activeIndex = FindActiveElementIndex(elements, cursorPosition, rawWord);

            for (var index = 1; index < elements.Count; index++)
            {
                if (index == activeIndex)
                {
                    break;
                }

                var element = elements[index];
                if (cursorPosition > 0 && element.Extent.StartOffset >= cursorPosition)
                {
                    break;
                }

                if (!TryExtractArgumentTokens(element, preceding))
                {
                    // Preserve preceding token count with an opaque placeholder so positional slot tracking stays accurate.
                    preceding.Add(new CliArgumentToken(
                        Value: string.Empty,
                        RawText: element.Extent.Text,
                        IsQuoted: false,
                        IsParameter: false));
                }
            }
        }

        var rawInput = commandAst?.Extent.Text ?? resolvedCommandName;
        context = new CliCommandContext(
            CommandName: resolvedCommandName,
            RawInput: rawInput,
            Prefix: string.Empty,
            ActiveToken: unquotedWord,
            ActiveTokenRaw: rawWord,
            EndsWithWhitespace: string.IsNullOrEmpty(rawWord),
            PrecedingTokens: preceding,
            IsTabCompletion: true,
            CurrentDirectory: ResolveCurrentDirectory(currentDirectory));
        return true;
    }

    private static int FindActiveElementIndex(
        IReadOnlyList<CommandElementAst> elements,
        int cursorPosition,
        string rawWord)
    {
        if (cursorPosition > 0)
        {
            for (var index = 1; index < elements.Count; index++)
            {
                var extent = elements[index].Extent;
                if (cursorPosition >= extent.StartOffset && cursorPosition <= extent.EndOffset)
                {
                    return index;
                }
            }
        }

        if (!string.IsNullOrEmpty(rawWord) && elements.Count > 1)
        {
            var last = elements[^1];
            if (string.Equals(last.Extent.Text, rawWord, StringComparison.Ordinal) ||
                (last is StringConstantExpressionAst literal &&
                 string.Equals(literal.Value, UnquoteWord(rawWord), StringComparison.Ordinal)))
            {
                return elements.Count - 1;
            }
        }

        return -1;
    }

    private static bool TryExtractCommandName(CommandElementAst element, out string commandName)
    {
        commandName = string.Empty;
        if (element is not StringConstantExpressionAst nameAst ||
            string.IsNullOrWhiteSpace(nameAst.Value))
        {
            return false;
        }

        commandName = CliFormatting.NormalizeCommandName(nameAst.Value);
        return !string.IsNullOrEmpty(commandName);
    }

    private static bool TryExtractArgumentTokens(CommandElementAst element, List<CliArgumentToken> destination)
    {
        switch (element)
        {
            case StringConstantExpressionAst literal:
                destination.Add(new CliArgumentToken(
                    Value: literal.Value,
                    RawText: literal.Extent.Text,
                    IsQuoted: literal.StringConstantType != StringConstantType.BareWord,
                    IsParameter: literal.StringConstantType == StringConstantType.BareWord &&
                                 literal.Value.StartsWith("-", StringComparison.Ordinal)));
                return true;

            case ConstantExpressionAst constant when constant.Value is not null:
                destination.Add(new CliArgumentToken(
                    Value: constant.Extent.Text,
                    RawText: constant.Extent.Text,
                    IsQuoted: false,
                    IsParameter: false));
                return true;

            case CommandParameterAst paramAst:
                var paramRaw = paramAst.Extent.Text;
                if (paramAst.Argument is not null)
                {
                    var colonIndex = paramRaw.IndexOf(':');
                    var flagPart = colonIndex > 0 ? paramRaw[..colonIndex] : $"-{paramAst.ParameterName}";
                    destination.Add(new CliArgumentToken(flagPart, flagPart, IsQuoted: false, IsParameter: true));
                    return TryExtractArgumentTokens(paramAst.Argument, destination);
                }

                destination.Add(new CliArgumentToken(paramRaw, paramRaw, IsQuoted: false, IsParameter: true));
                return true;

            case ArrayLiteralAst arrayAst when TryJoinLiteralArray(arrayAst, out var joinedValue):
                destination.Add(new CliArgumentToken(
                    Value: joinedValue,
                    RawText: arrayAst.Extent.Text,
                    IsQuoted: false,
                    IsParameter: false));
                return true;

            default:
                return false;
        }
    }

    private static bool TryExtractActiveElement(
        CommandElementAst element,
        string rawInput,
        List<CliArgumentToken> preceding,
        out string prefix,
        out string activeValue,
        out string activeRaw)
    {
        prefix = string.Empty;
        activeValue = string.Empty;
        activeRaw = string.Empty;

        switch (element)
        {
            case StringConstantExpressionAst literal:
                if (literal.Extent.StartOffset < 0 || literal.Extent.StartOffset > rawInput.Length)
                {
                    return false;
                }

                prefix = rawInput[..literal.Extent.StartOffset];
                activeValue = literal.Value;
                activeRaw = literal.Extent.Text;
                return true;

            case ConstantExpressionAst constant when constant.Value is not null:
                if (constant.Extent.StartOffset < 0 || constant.Extent.StartOffset > rawInput.Length)
                {
                    return false;
                }

                prefix = rawInput[..constant.Extent.StartOffset];
                activeValue = constant.Extent.Text;
                activeRaw = constant.Extent.Text;
                return true;

            case CommandParameterAst paramAst:
                if (paramAst.Argument is not null)
                {
                    var paramRaw = paramAst.Extent.Text;
                    var colonIndex = paramRaw.IndexOf(':');
                    var flagPart = colonIndex > 0 ? paramRaw[..colonIndex] : $"-{paramAst.ParameterName}";
                    preceding.Add(new CliArgumentToken(flagPart, flagPart, IsQuoted: false, IsParameter: true));
                    return TryExtractActiveElement(paramAst.Argument, rawInput, preceding, out prefix, out activeValue, out activeRaw);
                }

                if (paramAst.Extent.StartOffset < 0 || paramAst.Extent.StartOffset > rawInput.Length)
                {
                    return false;
                }

                prefix = rawInput[..paramAst.Extent.StartOffset];
                activeValue = paramAst.Extent.Text;
                activeRaw = paramAst.Extent.Text;
                return true;

            case ArrayLiteralAst arrayAst when TryJoinLiteralArray(arrayAst, out var joinedValue):
                if (arrayAst.Extent.StartOffset < 0 || arrayAst.Extent.StartOffset > rawInput.Length)
                {
                    return false;
                }

                prefix = rawInput[..arrayAst.Extent.StartOffset];
                activeValue = joinedValue;
                activeRaw = arrayAst.Extent.Text;
                return true;

            default:
                return false;
        }
    }

    private static bool TryJoinLiteralArray(ArrayLiteralAst arrayAst, out string joined)
    {
        joined = string.Empty;
        if (arrayAst.Elements.Count == 0)
        {
            return false;
        }

        var parts = new string[arrayAst.Elements.Count];
        for (var i = 0; i < arrayAst.Elements.Count; i++)
        {
            if (arrayAst.Elements[i] is not StringConstantExpressionAst literal)
            {
                return false;
            }

            parts[i] = literal.Value;
        }

        joined = string.Join(',', parts);
        return true;
    }

    private static string UnquoteWord(string word)
    {
        if (word.Length >= 2)
        {
            if (word[0] == '\'' && word[^1] == '\'')
            {
                return word[1..^1].Replace("''", "'", StringComparison.Ordinal);
            }

            if (word[0] == '"' && word[^1] == '"')
            {
                return word[1..^1];
            }
        }

        if (word.Length >= 1 && word[0] is '\'' or '"')
        {
            return word[1..];
        }

        return word;
    }

    private static string ResolveCurrentDirectory(string? currentDirectory) =>
        string.IsNullOrWhiteSpace(currentDirectory) ? Environment.CurrentDirectory : currentDirectory;
}
