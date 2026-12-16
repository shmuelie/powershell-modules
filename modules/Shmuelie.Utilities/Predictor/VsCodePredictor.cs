using System.Diagnostics;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem;
using System.Management.Automation.Subsystem.Prediction;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace VsCodePredictor;

internal enum VsCodePredictionKind
{
    Profiles,
    Extensions
}

internal sealed record VsCodePredictionRequest(
    VsCodePredictionKind Kind,
    string Prefix,
    string Partial,
    string? Profile);

public sealed class VsCodeCommandPredictor : ICommandPredictor
{
    internal static readonly Guid PredictorId = new("c6f47c82-5d7e-4d03-9d8f-92854f9f09f1");

    private static readonly string[] ProfileCommands =
    [
        "Start-VsCode",
        "Start-VsCodeChat"
    ];

    private static readonly string[] ExtensionCommands =
    [
        "Uninstall-VsCodeExtension",
        "Update-VsCodeExtension"
    ];

    private volatile string[]? _cachedProfiles;
    private volatile Dictionary<string, string[]>? _cachedExtensionsByProfile;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;
    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);

    internal static VsCodeCommandPredictor? Instance { get; set; }

    public Guid Id => PredictorId;
    public string Name => "VsCode";
    public string Description => "Suggests VS Code profiles and extension IDs";

    public static void InvalidateCache()
    {
        if (Instance is not { } instance)
        {
            return;
        }

        instance._cachedProfiles = null;
        instance._cachedExtensionsByProfile = null;
        Interlocked.Exchange(ref instance._cacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken cancellationToken)
    {
        var input = context.InputAst?.Extent.Text;
        if (string.IsNullOrWhiteSpace(input))
        {
            return default;
        }

        if (context.InputAst is not ScriptBlockAst scriptBlockAst ||
            !TryGetPredictionRequest(scriptBlockAst, input, out var request))
        {
            return default;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            RefreshCache(request.Profile);
        }

        IReadOnlyList<string> values = request.Kind switch
        {
            VsCodePredictionKind.Profiles => _cachedProfiles ?? [],
            VsCodePredictionKind.Extensions => GetExtensionsForProfile(request.Profile),
            _ => []
        };

        if (values.Count == 0)
        {
            return default;
        }

        var suggestions = new List<PredictiveSuggestion>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var value in values)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                break;
            }

            if (!string.IsNullOrEmpty(request.Partial) &&
                value.IndexOf(request.Partial, StringComparison.OrdinalIgnoreCase) < 0)
            {
                continue;
            }

            if (!seen.Add(value))
            {
                continue;
            }

            suggestions.Add(new PredictiveSuggestion($"{request.Prefix}{FormatLiteralArgument(value)}"));
        }

        return suggestions.Count > 0
            ? new SuggestionPackage(suggestions)
            : default;
    }

    private IReadOnlyList<string> GetExtensionsForProfile(string? profile)
    {
        var cache = _cachedExtensionsByProfile;
        if (cache is null)
        {
            return [];
        }

        var key = profile ?? string.Empty;
        if (cache.TryGetValue(key, out var ids))
        {
            return ids;
        }

        if (cache.TryGetValue(string.Empty, out var fallback))
        {
            return fallback;
        }

        return [];
    }

    private void RefreshCache(string? profileToPrime)
    {
        var cacheTicks = Interlocked.Read(ref _cacheTimeTicks);
        var cacheTime = new DateTime(cacheTicks, DateTimeKind.Utc);
        var isExpired = DateTime.UtcNow - cacheTime > CacheDuration;
        var hasCache = _cachedProfiles is not null && _cachedExtensionsByProfile is not null;
        var hasProfile = string.IsNullOrWhiteSpace(profileToPrime) ||
            (_cachedExtensionsByProfile?.ContainsKey(profileToPrime) ?? false);

        if (hasCache && !isExpired && hasProfile)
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
                    var profiles = LoadProfiles();
                    var extensions = new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase)
                    {
                        [string.Empty] = LoadExtensionIds(null)
                    };

                    foreach (var profile in profiles)
                    {
                        if (!extensions.ContainsKey(profile))
                        {
                            extensions[profile] = LoadExtensionIds(profile);
                        }
                    }

                    if (!string.IsNullOrWhiteSpace(profileToPrime) && !extensions.ContainsKey(profileToPrime))
                    {
                        extensions[profileToPrime] = LoadExtensionIds(profileToPrime);
                    }

                    _cachedProfiles = profiles;
                    _cachedExtensionsByProfile = extensions;
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"VsCodePredictor refresh failed: {ex}");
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

    private static string[] LoadProfiles()
    {
        try
        {
            var storageFile = GetStorageFilePath();
            if (storageFile is null || !File.Exists(storageFile))
            {
                return [];
            }

            using var stream = File.OpenRead(storageFile);
            using var document = JsonDocument.Parse(stream);
            if (!document.RootElement.TryGetProperty("userDataProfiles", out var profilesNode))
            {
                return [];
            }

            JsonElement profilesArray;
            switch (profilesNode.ValueKind)
            {
                case JsonValueKind.Array:
                    profilesArray = profilesNode;
                    break;
                case JsonValueKind.Object when profilesNode.TryGetProperty("profiles", out var nestedProfiles) &&
                                               nestedProfiles.ValueKind == JsonValueKind.Array:
                    profilesArray = nestedProfiles;
                    break;
                default:
                    return [];
            }

            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var profile in profilesArray.EnumerateArray())
            {
                if (profile.ValueKind != JsonValueKind.Object ||
                    !profile.TryGetProperty("name", out var nameNode) ||
                    nameNode.ValueKind != JsonValueKind.String)
                {
                    continue;
                }

                var name = nameNode.GetString();
                if (!string.IsNullOrWhiteSpace(name))
                {
                    names.Add(name);
                }
            }

            var ordered = names.ToArray();
            Array.Sort(ordered, StringComparer.OrdinalIgnoreCase);
            return ordered;
        }
        catch
        {
            return [];
        }
    }

    private static string[] LoadExtensionIds(string? profile)
    {
        try
        {
            var lines = RunCode(
            [
                "--list-extensions",
                "--show-versions"
            ],
            profile);

            if (lines.Length == 0)
            {
                return [];
            }

            var ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var line in lines)
            {
                var trimmed = line.Trim();
                if (trimmed.Length == 0)
                {
                    continue;
                }

                var atIndex = trimmed.IndexOf('@');
                if (atIndex > 0)
                {
                    trimmed = trimmed[..atIndex];
                }

                if (trimmed.Contains('.', StringComparison.Ordinal))
                {
                    ids.Add(trimmed);
                }
            }

            var ordered = ids.ToArray();
            Array.Sort(ordered, StringComparer.OrdinalIgnoreCase);
            return ordered;
        }
        catch
        {
            return [];
        }
    }

    private static string[] RunCode(string[] arguments, string? profile)
    {
        var executable = ResolveCodeExecutablePath();
        if (string.IsNullOrWhiteSpace(executable))
        {
            return [];
        }

        var psi = new ProcessStartInfo(executable)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true
        };

        foreach (var argument in arguments)
        {
            psi.ArgumentList.Add(argument);
        }

        if (!string.IsNullOrWhiteSpace(profile))
        {
            psi.ArgumentList.Add("--profile");
            psi.ArgumentList.Add(profile);
        }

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
                // Ignore kill errors and return no predictions.
            }

            _ = Task.WaitAll([outputTask, errorTask], 5000);
            return [];
        }

        if (!Task.WaitAll([outputTask, errorTask], 5000))
        {
            return [];
        }

        if (process.ExitCode != 0)
        {
            return [];
        }

        return outputTask.Result.Split('\n', StringSplitOptions.RemoveEmptyEntries);
    }

    private static string? ResolveCodeExecutablePath()
    {
        var path = Environment.GetEnvironmentVariable("PATH");
        if (string.IsNullOrWhiteSpace(path))
        {
            return null;
        }

        var candidates = RuntimeInformation.IsOSPlatform(OSPlatform.Windows)
            ? new[] { "code.exe", "code.cmd", "code.bat", "code.com", "code" }
            : new[] { "code" };

        foreach (var directory in path.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            var trimmedDirectory = directory.Trim();
            if (trimmedDirectory.Length == 0)
            {
                continue;
            }

            foreach (var candidate in candidates)
            {
                string candidatePath;
                try
                {
                    candidatePath = Path.Combine(trimmedDirectory, candidate);
                }
                catch
                {
                    continue;
                }

                if (File.Exists(candidatePath))
                {
                    return candidatePath;
                }
            }
        }

        return null;
    }

    private static string? GetStorageFilePath()
    {
        if (RuntimeInformation.IsOSPlatform(OSPlatform.Windows))
        {
            var appData = Environment.GetEnvironmentVariable("APPDATA");
            if (string.IsNullOrWhiteSpace(appData))
            {
                appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            }

            return string.IsNullOrWhiteSpace(appData)
                ? null
                : Path.Combine(appData, "Code", "User", "globalStorage", "storage.json");
        }

        var home = Environment.GetEnvironmentVariable("HOME");
        if (string.IsNullOrWhiteSpace(home))
        {
            home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        }

        if (string.IsNullOrWhiteSpace(home))
        {
            return null;
        }

        if (RuntimeInformation.IsOSPlatform(OSPlatform.OSX))
        {
            return Path.Combine(home, "Library", "Application Support", "Code", "User", "globalStorage", "storage.json");
        }

        var configHome = Environment.GetEnvironmentVariable("XDG_CONFIG_HOME");
        if (string.IsNullOrWhiteSpace(configHome))
        {
            configHome = Path.Combine(home, ".config");
        }

        return Path.Combine(configHome, "Code", "User", "globalStorage", "storage.json");
    }

    private static bool TryGetPredictionRequest(ScriptBlockAst inputAst, string input, out VsCodePredictionRequest request)
    {
        request = null!;

        if (inputAst.EndBlock.Statements.Count != 1 ||
            inputAst.EndBlock.Statements[0] is not PipelineAst { PipelineElements.Count: 1 } pipeline ||
            pipeline.PipelineElements[0] is not CommandAst commandAst ||
            commandAst.CommandElements.Count == 0 ||
            commandAst.CommandElements[0] is not StringConstantExpressionAst commandNameAst)
        {
            return false;
        }

        var commandName = commandNameAst.Value;
        var predictsProfiles =
            ProfileCommands.Contains(commandName, StringComparer.OrdinalIgnoreCase) ||
            string.Equals(commandName, "Update-VsCodeExtension", StringComparison.OrdinalIgnoreCase);
        var predictsExtensions = ExtensionCommands.Contains(commandName, StringComparer.OrdinalIgnoreCase);
        if (!predictsProfiles && !predictsExtensions)
        {
            return false;
        }

        var elements = commandAst.CommandElements.Skip(1).ToList();
        var endsWithWhitespace = input.Length > 0 && char.IsWhiteSpace(input[^1]);
        var positionalExtensionSupported = string.Equals(commandName, "Uninstall-VsCodeExtension", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(commandName, "Update-VsCodeExtension", StringComparison.OrdinalIgnoreCase);

        if (endsWithWhitespace)
        {
            if (elements.Count == 0)
            {
                if (!positionalExtensionSupported)
                {
                    return false;
                }

                if (!TryGetLiteralProfile(elements, activeElementIndex: -1, out var profile))
                {
                    return false;
                }

                request = new VsCodePredictionRequest(VsCodePredictionKind.Extensions, input, string.Empty, profile);
                return true;
            }

            if (elements[^1] is not CommandParameterAst parameterAst)
            {
                return false;
            }

            if (predictsProfiles && IsProfileParameter(parameterAst))
            {
                request = new VsCodePredictionRequest(VsCodePredictionKind.Profiles, input, string.Empty, Profile: null);
                return true;
            }

            if (!predictsExtensions || !IsExtensionParameter(parameterAst))
            {
                return false;
            }

            if (!TryGetLiteralProfile(elements, activeElementIndex: elements.Count - 1, out var profileForExtensions))
            {
                return false;
            }

            request = new VsCodePredictionRequest(VsCodePredictionKind.Extensions, input, string.Empty, profileForExtensions);
            return true;
        }

        if (elements.Count == 0)
        {
            return false;
        }

        var activeElementIndex = elements.Count - 1;
        var activeElement = elements[activeElementIndex];
        if (activeElement is CommandParameterAst)
        {
            return false;
        }

        if (activeElement is not StringConstantExpressionAst literal)
        {
            return false;
        }

        var prefix = input[..literal.Extent.StartOffset];
        var partial = literal.Value;
        if (elements.Count >= 2 && elements[^2] is CommandParameterAst namedParameter)
        {
            if (predictsProfiles && IsProfileParameter(namedParameter))
            {
                request = new VsCodePredictionRequest(VsCodePredictionKind.Profiles, prefix, partial, Profile: null);
                return true;
            }

            if (!predictsExtensions || !IsExtensionParameter(namedParameter))
            {
                return false;
            }

            if (!TryGetLiteralProfile(elements, activeElementIndex, out var scopedProfile))
            {
                return false;
            }

            request = new VsCodePredictionRequest(VsCodePredictionKind.Extensions, prefix, partial, scopedProfile);
            return true;
        }

        if (!predictsExtensions || !positionalExtensionSupported ||
            !IsFirstPositionalArgument(elements, activeElementIndex))
        {
            return false;
        }

        if (!TryGetLiteralProfile(elements, activeElementIndex, out var profileForPositional))
        {
            return false;
        }

        request = new VsCodePredictionRequest(VsCodePredictionKind.Extensions, prefix, partial, profileForPositional);
        return true;
    }

    private static bool IsFirstPositionalArgument(IReadOnlyList<CommandElementAst> elements, int activeElementIndex)
    {
        var positionalCount = 0;
        for (var index = 0; index <= activeElementIndex; index++)
        {
            var element = elements[index];
            if (element is CommandParameterAst)
            {
                if (index + 1 <= activeElementIndex && elements[index + 1] is not CommandParameterAst)
                {
                    index++;
                }

                continue;
            }

            positionalCount++;
            if (index == activeElementIndex)
            {
                return positionalCount == 1;
            }
        }

        return false;
    }

    private static bool TryGetLiteralProfile(IReadOnlyList<CommandElementAst> elements, int activeElementIndex, out string? profile)
    {
        profile = null;
        for (var index = 0; index < elements.Count; index++)
        {
            if (elements[index] is not CommandParameterAst parameterAst || !IsProfileParameter(parameterAst))
            {
                continue;
            }

            var valueIndex = index + 1;
            if (valueIndex >= elements.Count || elements[valueIndex] is CommandParameterAst)
            {
                if (index == activeElementIndex)
                {
                    continue;
                }

                return false;
            }

            if (valueIndex == activeElementIndex)
            {
                return false;
            }

            if (elements[valueIndex] is not StringConstantExpressionAst profileLiteral)
            {
                return false;
            }

            profile = profileLiteral.Value;
            index = valueIndex;
        }

        return true;
    }

    private static bool IsProfileParameter(CommandParameterAst parameter) =>
        string.Equals(parameter.ParameterName, "Profile", StringComparison.OrdinalIgnoreCase);

    private static bool IsExtensionParameter(CommandParameterAst parameter) =>
        string.Equals(parameter.ParameterName, "Id", StringComparison.OrdinalIgnoreCase) ||
        string.Equals(parameter.ParameterName, "Name", StringComparison.OrdinalIgnoreCase);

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
}

public sealed class Init : IModuleAssemblyInitializer, IModuleAssemblyCleanup
{
    public void OnImport()
    {
        var predictor = new VsCodeCommandPredictor();
        VsCodeCommandPredictor.Instance = predictor;
        SubsystemManager.RegisterSubsystem(SubsystemKind.CommandPredictor, predictor);
    }

    public void OnRemove(PSModuleInfo psModuleInfo)
    {
        VsCodeCommandPredictor.Instance = null;
        SubsystemManager.UnregisterSubsystem(SubsystemKind.CommandPredictor, VsCodeCommandPredictor.PredictorId);
    }
}
