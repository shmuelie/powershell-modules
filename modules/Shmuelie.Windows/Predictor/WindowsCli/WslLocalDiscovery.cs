using System.Diagnostics;
using System.Runtime.Versioning;
using Microsoft.Win32;

namespace WindowsCliPredictor;

internal sealed class WslLocalDiscovery
{
    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);
    private const string LxssRegistryPath = @"Software\Microsoft\Windows\CurrentVersion\Lxss";

    private volatile string[]? _cached;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    // Test hook allowing deterministic distribution fixtures without modifying HKCU.
    internal static string[]? DistributionsOverride { get; set; }

    public void Invalidate()
    {
        _cached = null;
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public string[] GetDistributions(bool synchronousIfEmpty, CancellationToken cancellationToken)
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var current = _cached;
        if (current is null && synchronousIfEmpty && !cancellationToken.IsCancellationRequested)
        {
            var fresh = FetchDistributions();
            _cached = fresh;
            Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
            return fresh;
        }

        if (!cancellationToken.IsCancellationRequested)
        {
            TriggerBackgroundRefreshIfNeeded();
        }

        return _cached ?? [];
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
                    _cached = FetchDistributions();
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"WindowsCliPredictor WSL discovery failed: {ex}");
                    _cached ??= [];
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

    internal static string[] FetchDistributions()
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var overrideDistros = DistributionsOverride;
        if (overrideDistros is not null)
        {
            return NormalizeNames(overrideDistros);
        }

        return FetchDistributionsFromRegistry();
    }

    [SupportedOSPlatform("windows")]
    private static string[] FetchDistributionsFromRegistry()
    {
        try
        {
            using var lxss = Registry.CurrentUser.OpenSubKey(LxssRegistryPath, writable: false);
            if (lxss is null)
            {
                return [];
            }

            var names = new List<string>();
            foreach (var subKeyName in lxss.GetSubKeyNames())
            {
                try
                {
                    using var distroKey = lxss.OpenSubKey(subKeyName, writable: false);
                    var name = distroKey?.GetValue("DistributionName") as string;
                    if (!string.IsNullOrWhiteSpace(name))
                    {
                        names.Add(name.Trim());
                    }
                }
                catch
                {
                    // Skip unreadable subkeys.
                }
            }

            return NormalizeNames(names);
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"WindowsCliPredictor Lxss registry read failed: {ex}");
            return [];
        }
    }

    private static string[] NormalizeNames(IEnumerable<string> rawNames)
    {
        var results = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var raw in rawNames)
        {
            var trimmed = raw?.Trim();
            if (!string.IsNullOrWhiteSpace(trimmed) && seen.Add(trimmed))
            {
                results.Add(trimmed);
            }
        }

        results.Sort(StringComparer.OrdinalIgnoreCase);
        return results.ToArray();
    }
}
