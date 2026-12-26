using System.Diagnostics;
using System.Runtime.Versioning;
using System.ServiceProcess;

namespace WindowsCliPredictor;

internal sealed record ServiceEntry(string Name, string DisplayName);

internal sealed class WindowsServiceDiscovery
{
    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);

    private volatile ServiceEntry[]? _cached;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static ServiceEntry[]? ServicesOverride { get; set; }

    public void Invalidate()
    {
        _cached = null;
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public ServiceEntry[] GetServices(bool synchronousIfEmpty, CancellationToken cancellationToken)
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var current = _cached;
        if (current is null && synchronousIfEmpty && !cancellationToken.IsCancellationRequested)
        {
            var fresh = FetchServices();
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
                    _cached = FetchServices();
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"WindowsCliPredictor service discovery failed: {ex}");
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

    internal static ServiceEntry[] FetchServices()
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var overrideEntries = ServicesOverride;
        if (overrideEntries is not null)
        {
            return Normalize(overrideEntries);
        }

        return FetchServicesFromScm();
    }

    [SupportedOSPlatform("windows")]
    private static ServiceEntry[] FetchServicesFromScm()
    {
        ServiceController[]? services = null;
        try
        {
            services = ServiceController.GetServices();
            var list = new List<ServiceEntry>(services.Length);
            foreach (var svc in services)
            {
                if (!string.IsNullOrWhiteSpace(svc.ServiceName))
                {
                    list.Add(new ServiceEntry(svc.ServiceName, svc.DisplayName ?? svc.ServiceName));
                }
            }

            return Normalize(list);
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"WindowsCliPredictor ServiceController.GetServices failed: {ex}");
            return [];
        }
        finally
        {
            if (services is not null)
            {
                foreach (var svc in services)
                {
                    svc.Dispose();
                }
            }
        }
    }

    private static ServiceEntry[] Normalize(IEnumerable<ServiceEntry> entries)
    {
        var results = new List<ServiceEntry>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var entry in entries)
        {
            if (!string.IsNullOrWhiteSpace(entry.Name) && seen.Add(entry.Name))
            {
                results.Add(new ServiceEntry(entry.Name.Trim(), string.IsNullOrWhiteSpace(entry.DisplayName) ? entry.Name.Trim() : entry.DisplayName.Trim()));
            }
        }

        results.Sort((a, b) => StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name));
        return results.ToArray();
    }
}
