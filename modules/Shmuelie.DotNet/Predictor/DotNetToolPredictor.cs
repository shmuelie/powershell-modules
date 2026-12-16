using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;

namespace DotNetToolPredictor;

public sealed class DotNetToolCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("5cce4c17-7d54-4f4f-a490-f64f5c6333bf");

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);
    private static readonly StringComparer OrdinalIgnoreCase = StringComparer.OrdinalIgnoreCase;

    private static readonly string[] PackageParameterNames = ["Name"];
    private static readonly string[] LocalParameterNames = ["Local"];
    private static readonly string[] InputObjectParameterNames = ["InputObject"];
    private static readonly string[] CommonSwitchParameterNames = ["Verbose", "Debug", "WhatIf"];
    private static readonly string[] CommonBooleanParameterNames = ["Confirm"];
    private static readonly string[] CommonValueParameterNames =
    [
        "ErrorAction", "WarningAction", "InformationAction", "ProgressAction",
        "ErrorVariable", "WarningVariable", "InformationVariable", "OutVariable",
        "OutBuffer", "PipelineVariable"
    ];

    internal static DotNetToolCommandPredictor? Instance { get; set; }

    private volatile string[]? _globalPackageIds;
    private volatile string[]? _localPackageIds;
    private volatile string? _localCacheDirectory;
    private volatile string? _targetCwd;
    private volatile string? _cachedWorkingDirectory;
    private long _globalCacheTimeTicks = DateTime.MinValue.Ticks;
    private long _localCacheTimeTicks = DateTime.MinValue.Ticks;
    private int _globalRefreshing;
    private int _localRefreshing;

    public Guid Id => PredictorId;
    public string Name => "DotNetTool";
    public string Description => "Suggests installed .NET tool package IDs for update and uninstall commands";

    public static void UpdateWorkingDirectory(string path)
    {
        if (Instance is not { } instance || string.IsNullOrWhiteSpace(path))
        {
            return;
        }

        instance._targetCwd = path;
        instance._cachedWorkingDirectory = path;
        instance.EnsureCache(localScope: true, cwd: path);
    }

    public static void InvalidateCache()
    {
        if (Instance is not { } instance)
        {
            return;
        }

        Interlocked.Exchange(ref instance._globalCacheTimeTicks, DateTime.MinValue.Ticks);
        Interlocked.Exchange(ref instance._localCacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        if (context.InputAst is null)
        {
            return default;
        }

        var input = context.InputAst.Extent.Text;
        if (string.IsNullOrWhiteSpace(input))
        {
            return default;
        }

        if (!TryBuildRequest(input, out var request))
        {
            return default;
        }

        var cwd = _targetCwd ?? _cachedWorkingDirectory;
        EnsureCache(request.LocalScope, cwd);
        var packageIds = request.LocalScope ? _localPackageIds : _globalPackageIds;
        if (packageIds is null || packageIds.Length == 0)
        {
            return default;
        }

        var suggestions = new List<PredictiveSuggestion>();
        foreach (var packageId in packageIds)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (request.Partial.Length == 0 || packageId.Contains(request.Partial, StringComparison.OrdinalIgnoreCase))
            {
                suggestions.Add(new PredictiveSuggestion($"{request.Prefix}{FormatLiteralArgument(packageId)}"));
            }
        }

        return suggestions.Count > 0 ? new SuggestionPackage(suggestions) : default;
    }

    private bool TryBuildRequest(string input, out SuggestionRequest request)
    {
        request = default;
        var parsedAst = Parser.ParseInput(input, out _, out var errors);
        if (errors.Length > 0)
        {
            return false;
        }

        if (!TryGetCommandAst(parsedAst, out var commandAst) ||
            !TryGetCommandKind(commandAst.GetCommandName(), out var commandKind))
        {
            return false;
        }

        var trailingWhitespace = char.IsWhiteSpace(input[^1]);
        var scope = Scope.Global;
        var pendingValue = PendingValue.None;
        var hasPackageLiteral = false;
        StringConstantType packageLiteralType = StringConstantType.BareWord;
        var packageLiteral = string.Empty;
        var packageStart = -1;
        var packageEnd = -1;

        var elements = commandAst.CommandElements;
        for (var index = 1; index < elements.Count; index++)
        {
            var element = elements[index];
            if (element is CommandParameterAst parameterAst)
            {
                if (pendingValue != PendingValue.None)
                {
                    return false;
                }

                var parameterKind = ResolveParameterKind(commandKind, parameterAst.ParameterName);
                switch (parameterKind)
                {
                    case ParameterKind.PackageId:
                        if (hasPackageLiteral)
                        {
                            return false;
                        }

                        if (parameterAst.Argument is not null)
                        {
                            if (!TryGetLiteralArgument(parameterAst.Argument, out packageLiteral, out packageLiteralType))
                            {
                                return false;
                            }

                            hasPackageLiteral = true;
                            packageStart = parameterAst.Argument.Extent.StartOffset;
                            packageEnd = parameterAst.Argument.Extent.EndOffset;
                        }
                        else
                        {
                            pendingValue = PendingValue.PackageId;
                        }

                        break;
                    case ParameterKind.LocalScope:
                        if (commandKind != CommandKind.Update)
                        {
                            return false;
                        }

                        if (parameterAst.Argument is null)
                        {
                            scope = Scope.Local;
                        }
                        else if (TryGetBooleanLiteral(parameterAst.Argument, out var localScope))
                        {
                            scope = localScope ? Scope.Local : Scope.Global;
                        }
                        else
                        {
                            return false;
                        }

                        break;
                    case ParameterKind.InputObject:
                    case ParameterKind.Unknown:
                        return false;
                    case ParameterKind.CommonSwitch:
                        if (parameterAst.Argument is not null &&
                            !TryGetBooleanLiteral(parameterAst.Argument, out _))
                        {
                            return false;
                        }

                        break;
                    case ParameterKind.CommonBoolean:
                        if (parameterAst.Argument is not null &&
                            !TryGetBooleanLiteral(parameterAst.Argument, out _))
                        {
                            return false;
                        }

                        break;
                    case ParameterKind.CommonValue:
                        if (parameterAst.Argument is null)
                        {
                            pendingValue = PendingValue.OtherParameter;
                        }

                        break;
                    default:
                        return false;
                }

                continue;
            }

            if (pendingValue == PendingValue.PackageId)
            {
                if (hasPackageLiteral ||
                    !TryGetLiteralArgument(element, out packageLiteral, out packageLiteralType))
                {
                    return false;
                }

                hasPackageLiteral = true;
                packageStart = element.Extent.StartOffset;
                packageEnd = element.Extent.EndOffset;
                pendingValue = PendingValue.None;
                continue;
            }

            if (pendingValue == PendingValue.OtherParameter)
            {
                pendingValue = PendingValue.None;
                continue;
            }

            if (hasPackageLiteral || !TryGetLiteralArgument(element, out packageLiteral, out packageLiteralType))
            {
                return false;
            }

            hasPackageLiteral = true;
            packageStart = element.Extent.StartOffset;
            packageEnd = element.Extent.EndOffset;
        }

        if (pendingValue == PendingValue.OtherParameter)
        {
            return false;
        }

        if (trailingWhitespace)
        {
            if (pendingValue == PendingValue.PackageId || !hasPackageLiteral)
            {
                request = new SuggestionRequest(input, string.Empty, scope == Scope.Local);
                return true;
            }

            return false;
        }

        if (!hasPackageLiteral || pendingValue != PendingValue.None || packageEnd != input.Length)
        {
            return false;
        }

        if (packageLiteralType is not StringConstantType.BareWord and not StringConstantType.SingleQuoted)
        {
            return false;
        }

        request = new SuggestionRequest(input[..packageStart], packageLiteral, scope == Scope.Local);
        return true;
    }

    private static bool TryGetCommandAst(Ast ast, out CommandAst commandAst)
    {
        commandAst = default!;
        if (ast is not ScriptBlockAst scriptBlockAst ||
            scriptBlockAst.EndBlock.Statements.Count != 1 ||
            scriptBlockAst.EndBlock.Statements[0] is not PipelineAst pipelineAst ||
            pipelineAst.PipelineElements.Count != 1 ||
            pipelineAst.PipelineElements[0] is not CommandAst parsedCommandAst ||
            parsedCommandAst.Redirections.Count != 0)
        {
            return false;
        }

        commandAst = parsedCommandAst;
        return true;
    }

    private static bool TryGetCommandKind(string? commandName, out CommandKind commandKind)
    {
        commandKind = default;
        if (string.IsNullOrWhiteSpace(commandName))
        {
            return false;
        }

        var leafName = commandName[(commandName.LastIndexOf('\\') + 1)..];
        if (leafName.Equals("Update-DotNetTool", StringComparison.OrdinalIgnoreCase))
        {
            commandKind = CommandKind.Update;
            return true;
        }

        if (leafName.Equals("Uninstall-DotNetTool", StringComparison.OrdinalIgnoreCase))
        {
            commandKind = CommandKind.Uninstall;
            return true;
        }

        return false;
    }

    private static ParameterKind ResolveParameterKind(CommandKind commandKind, string name)
    {
        var names = new List<(string Name, ParameterKind Kind)>();
        names.AddRange(PackageParameterNames.Select(value => (value, ParameterKind.PackageId)));
        names.AddRange(InputObjectParameterNames.Select(value => (value, ParameterKind.InputObject)));
        names.AddRange(CommonSwitchParameterNames.Select(value => (value, ParameterKind.CommonSwitch)));
        names.AddRange(CommonBooleanParameterNames.Select(value => (value, ParameterKind.CommonBoolean)));
        names.AddRange(CommonValueParameterNames.Select(value => (value, ParameterKind.CommonValue)));

        if (commandKind == CommandKind.Update)
        {
            names.AddRange(LocalParameterNames.Select(value => (value, ParameterKind.LocalScope)));
        }

        var exactMatch = names.FirstOrDefault(entry => entry.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
        if (!string.IsNullOrEmpty(exactMatch.Name))
        {
            return exactMatch.Kind;
        }

        var matches = names
            .Where(entry => entry.Name.StartsWith(name, StringComparison.OrdinalIgnoreCase))
            .Select(entry => entry.Kind)
            .Distinct()
            .ToArray();

        return matches.Length == 1 ? matches[0] : ParameterKind.Unknown;
    }

    private static bool TryGetLiteralArgument(CommandElementAst argument, out string value, out StringConstantType literalType)
    {
        value = string.Empty;
        literalType = StringConstantType.BareWord;

        if (argument is not StringConstantExpressionAst literal ||
            literal.StringConstantType is not StringConstantType.BareWord and not StringConstantType.SingleQuoted)
        {
            return false;
        }

        value = literal.Value;
        literalType = literal.StringConstantType;
        return true;
    }

    private static bool TryGetBooleanLiteral(CommandElementAst argument, out bool value)
    {
        value = false;
        if (argument is VariableExpressionAst variableExpression &&
            variableExpression.Splatted == false)
        {
            if (variableExpression.VariablePath.UserPath.Equals("true", StringComparison.OrdinalIgnoreCase))
            {
                value = true;
                return true;
            }

            if (variableExpression.VariablePath.UserPath.Equals("false", StringComparison.OrdinalIgnoreCase))
            {
                value = false;
                return true;
            }
        }

        if (argument is StringConstantExpressionAst literal &&
            literal.StringConstantType is StringConstantType.BareWord or StringConstantType.SingleQuoted)
        {
            if (literal.Value.Equals("true", StringComparison.OrdinalIgnoreCase))
            {
                value = true;
                return true;
            }

            if (literal.Value.Equals("false", StringComparison.OrdinalIgnoreCase))
            {
                value = false;
                return true;
            }
        }

        return false;
    }

    private void EnsureCache(bool localScope, string? cwd)
    {
        if (localScope)
        {
            if (string.IsNullOrWhiteSpace(cwd))
            {
                return;
            }

            var sameDirectory = string.Equals(_localCacheDirectory, cwd, StringComparison.OrdinalIgnoreCase);
            var localCacheExpired = DateTime.UtcNow - new DateTime(Interlocked.Read(ref _localCacheTimeTicks), DateTimeKind.Utc) > CacheDuration;
            if (sameDirectory && !localCacheExpired)
            {
                return;
            }

            if (Interlocked.CompareExchange(ref _localRefreshing, 1, 0) != 0)
            {
                return;
            }

            _ = Task.Run(() =>
            {
                try
                {
                    var currentDirectory = cwd;
                    while (!string.IsNullOrWhiteSpace(currentDirectory))
                    {
                        _localPackageIds = QueryToolPackageIds(localScope: true, currentDirectory);
                        _localCacheDirectory = currentDirectory;
                        Interlocked.Exchange(ref _localCacheTimeTicks, DateTime.UtcNow.Ticks);

                        var latestDirectory = _targetCwd;
                        if (string.IsNullOrWhiteSpace(latestDirectory) ||
                            string.Equals(latestDirectory, currentDirectory, StringComparison.OrdinalIgnoreCase))
                        {
                            break;
                        }

                        currentDirectory = latestDirectory;
                    }
                }
                catch (Exception exception)
                {
                    Debug.WriteLine($"DotNetToolPredictor local refresh failed: {exception}");
                }
                finally
                {
                    Interlocked.Exchange(ref _localRefreshing, 0);
                }
            });

            return;
        }

        var globalCacheExpired = DateTime.UtcNow - new DateTime(Interlocked.Read(ref _globalCacheTimeTicks), DateTimeKind.Utc) > CacheDuration;
        if (!globalCacheExpired)
        {
            return;
        }

        if (Interlocked.CompareExchange(ref _globalRefreshing, 1, 0) != 0)
        {
            return;
        }

        _ = Task.Run(() =>
        {
            try
            {
                _globalPackageIds = QueryToolPackageIds(localScope: false, null);
                Interlocked.Exchange(ref _globalCacheTimeTicks, DateTime.UtcNow.Ticks);
            }
            catch (Exception exception)
            {
                Debug.WriteLine($"DotNetToolPredictor global refresh failed: {exception}");
            }
            finally
            {
                Interlocked.Exchange(ref _globalRefreshing, 0);
            }
        });
    }

    private static string[] QueryToolPackageIds(bool localScope, string? cwd)
    {
        var arguments = localScope ? "tool list --local" : "tool list -g";
        var startInfo = new ProcessStartInfo("dotnet", arguments)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true
        };

        if (localScope && !string.IsNullOrWhiteSpace(cwd))
        {
            startInfo.WorkingDirectory = cwd;
        }

        Process? process = null;
        try
        {
            process = Process.Start(startInfo);
            if (process is null)
            {
                return [];
            }

            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();
            if (!process.WaitForExit(5000))
            {
                try
                {
                    process.Kill(entireProcessTree: true);
                }
                catch
                {
                }

                _ = Task.WaitAll([stdoutTask, stderrTask], 5000);
                return [];
            }

            if (!Task.WaitAll([stdoutTask, stderrTask], 5000) || process.ExitCode != 0)
            {
                return [];
            }

            return ParsePackageIds(stdoutTask.Result);
        }
        catch
        {
            return [];
        }
        finally
        {
            process?.Dispose();
        }
    }

    private static string[] ParsePackageIds(string output)
    {
        var packageIds = new HashSet<string>(OrdinalIgnoreCase);
        var lines = output.Split('\n', StringSplitOptions.RemoveEmptyEntries);
        foreach (var line in lines.Skip(2))
        {
            var parts = line.Split(["  "], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
            if (parts.Length >= 3 && !string.IsNullOrWhiteSpace(parts[0]))
            {
                packageIds.Add(parts[0]);
            }
        }

        return packageIds.ToArray();
    }

    private static string FormatLiteralArgument(string value)
    {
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

    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) => false;
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }

    private enum CommandKind
    {
        Update,
        Uninstall
    }

    private enum ParameterKind
    {
        Unknown,
        PackageId,
        LocalScope,
        InputObject,
        CommonSwitch,
        CommonBoolean,
        CommonValue
    }

    private enum PendingValue
    {
        None,
        PackageId,
        OtherParameter
    }

    private enum Scope
    {
        Global,
        Local
    }

    private readonly record struct SuggestionRequest(string Prefix, string Partial, bool LocalScope);
}

public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new DotNetToolCommandPredictor();
        DotNetToolCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo module)
    {
        DotNetToolCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, DotNetToolCommandPredictor.PredictorId);
    }
}
