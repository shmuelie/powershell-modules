using System.Diagnostics;
using System.Text.Json;

namespace WindowsCliPredictor;

internal sealed record WindowsTerminalSnapshot(string[] ProfileNames, string[] ColorSchemes);

internal sealed class WindowsTerminalLocalDiscovery
{
    private static readonly string[] SettingsPackages =
    [
        "Microsoft.WindowsTerminal_8wekyb3d8bbwe",
        "Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe"
    ];

    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);
    private static readonly JsonDocumentOptions JsonOptions = new()
    {
        AllowTrailingCommas = true,
        CommentHandling = JsonCommentHandling.Skip
    };

    private volatile WindowsTerminalSnapshot? _cached;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    public void Invalidate()
    {
        _cached = null;
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public WindowsTerminalSnapshot GetSnapshot(bool synchronousIfEmpty, CancellationToken cancellationToken)
    {
        if (!OperatingSystem.IsWindows())
        {
            return new WindowsTerminalSnapshot([], []);
        }

        var current = _cached;
        if (current is null && synchronousIfEmpty && !cancellationToken.IsCancellationRequested)
        {
            var fresh = FetchSnapshot();
            _cached = fresh;
            Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
            return fresh;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            TriggerBackgroundRefreshIfNeeded();
        }

        return _cached ?? new WindowsTerminalSnapshot([], []);
    }

    private void TriggerBackgroundRefreshIfNeeded()
    {
        if (!IsRefreshNeeded())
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
                    _cached = FetchSnapshot();
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"WindowsCliPredictor Windows Terminal discovery failed: {ex}");
                    _cached ??= new WindowsTerminalSnapshot([], []);
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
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

    private bool IsRefreshNeeded()
    {
        if (_cached is null)
        {
            return true;
        }

        var timestamp = new DateTime(Interlocked.Read(ref _cacheTimeTicks), DateTimeKind.Utc);
        return DateTime.UtcNow - timestamp > CacheDuration;
    }

    internal static WindowsTerminalSnapshot FetchSnapshot()
    {
        if (!OperatingSystem.IsWindows())
        {
            return new WindowsTerminalSnapshot([], []);
        }

        var profiles = new List<string>();
        var schemes = new List<string>();

        var settingsPath = TryGetSettingsPath();
        if (settingsPath is not null)
        {
            using var doc = ParseJsonFile(settingsPath);
            if (doc is not null)
            {
                if (doc.RootElement.TryGetProperty("profiles", out var profilesEl) &&
                    profilesEl.ValueKind == JsonValueKind.Object &&
                    profilesEl.TryGetProperty("list", out var listEl) &&
                    listEl.ValueKind == JsonValueKind.Array)
                {
                    ReadNames(listEl, profiles);
                }

                if (doc.RootElement.TryGetProperty("schemes", out var schemesEl) &&
                    schemesEl.ValueKind == JsonValueKind.Array)
                {
                    ReadNames(schemesEl, schemes);
                }
            }
        }

        foreach (var fragmentDir in GetFragmentDirectories())
        {
            if (!Directory.Exists(fragmentDir))
            {
                continue;
            }

            IEnumerable<string> files;
            try
            {
                files = Directory.EnumerateFiles(fragmentDir, "*.json", SearchOption.AllDirectories);
            }
            catch
            {
                continue;
            }

            foreach (var fragmentFile in files)
            {
                using var doc = ParseJsonFile(fragmentFile);
                if (doc is null)
                {
                    continue;
                }

                if (doc.RootElement.TryGetProperty("profiles", out var fragmentProfiles) &&
                    fragmentProfiles.ValueKind == JsonValueKind.Array)
                {
                    ReadNames(fragmentProfiles, profiles);
                }

                if (doc.RootElement.TryGetProperty("schemes", out var fragmentSchemes) &&
                    fragmentSchemes.ValueKind == JsonValueKind.Array)
                {
                    ReadNames(fragmentSchemes, schemes);
                }
            }
        }

        return new WindowsTerminalSnapshot(Distinct(profiles), Distinct(schemes));
    }

    private static string? TryGetSettingsPath()
    {
        var localAppData = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (string.IsNullOrWhiteSpace(localAppData))
        {
            return null;
        }

        foreach (var package in SettingsPackages)
        {
            var candidate = Path.Combine(localAppData, "Packages", package, "LocalState", "settings.json");
            if (File.Exists(candidate))
            {
                return candidate;
            }
        }

        return null;
    }

    private static IEnumerable<string> GetFragmentDirectories()
    {
        var localAppData = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (!string.IsNullOrWhiteSpace(localAppData))
        {
            yield return Path.Combine(localAppData, "Microsoft", "Windows Terminal", "Fragments");
        }

        var programData = Environment.GetEnvironmentVariable("ProgramData");
        if (!string.IsNullOrWhiteSpace(programData))
        {
            yield return Path.Combine(programData, "Microsoft", "Windows Terminal", "Fragments");
        }
    }

    private static JsonDocument? ParseJsonFile(string path)
    {
        try
        {
            using var stream = File.OpenRead(path);
            return JsonDocument.Parse(stream, JsonOptions);
        }
        catch
        {
            return null;
        }
    }

    private static void ReadNames(JsonElement arrayElement, List<string> target)
    {
        foreach (var item in arrayElement.EnumerateArray())
        {
            if (item.ValueKind == JsonValueKind.Object &&
                item.TryGetProperty("name", out var nameElement) &&
                nameElement.ValueKind == JsonValueKind.String)
            {
                var name = nameElement.GetString();
                if (!string.IsNullOrWhiteSpace(name))
                {
                    target.Add(name);
                }
            }
        }
    }

    private static string[] Distinct(IEnumerable<string> values)
    {
        var list = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var value in values)
        {
            if (seen.Add(value))
            {
                list.Add(value);
            }
        }

        return list.ToArray();
    }
}
