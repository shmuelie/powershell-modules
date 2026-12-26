using System.Diagnostics;

namespace WindowsCliPredictor;

internal sealed record ProcessEntry(int Pid, string ImageName);

internal sealed record ProcessSnapshot(string[] UniqueImageNames, ProcessEntry[] Processes);

internal sealed class WindowsProcessDiscovery
{
    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(5);

    private volatile ProcessSnapshot? _cached;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static ProcessEntry[]? ProcessesOverride { get; set; }

    public void Invalidate()
    {
        _cached = null;
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public ProcessSnapshot GetSnapshot(bool synchronousIfEmpty, CancellationToken cancellationToken)
    {
        if (!OperatingSystem.IsWindows())
        {
            return new ProcessSnapshot([], []);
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

        return _cached ?? new ProcessSnapshot([], []);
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
                    Debug.WriteLine($"WindowsCliPredictor process discovery failed: {ex}");
                    _cached ??= new ProcessSnapshot([], []);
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

    internal static ProcessSnapshot FetchSnapshot()
    {
        if (!OperatingSystem.IsWindows())
        {
            return new ProcessSnapshot([], []);
        }

        var overrideEntries = ProcessesOverride;
        if (overrideEntries is not null)
        {
            return BuildSnapshot(overrideEntries);
        }

        Process[]? processes = null;
        try
        {
            processes = Process.GetProcesses();
            var list = new List<ProcessEntry>(processes.Length);
            foreach (var proc in processes)
            {
                try
                {
                    var name = proc.ProcessName;
                    if (!string.IsNullOrWhiteSpace(name))
                    {
                        var image = name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? name : $"{name}.exe";
                        list.Add(new ProcessEntry(proc.Id, image));
                    }
                }
                catch
                {
                    // Skip processes that exited or deny access.
                }
            }

            return BuildSnapshot(list);
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"WindowsCliPredictor Process.GetProcesses failed: {ex}");
            return new ProcessSnapshot([], []);
        }
        finally
        {
            if (processes is not null)
            {
                foreach (var proc in processes)
                {
                    proc.Dispose();
                }
            }
        }
    }

    private static ProcessSnapshot BuildSnapshot(IEnumerable<ProcessEntry> entries)
    {
        var imageSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var imageList = new List<string>();
        var processList = new List<ProcessEntry>();

        foreach (var entry in entries)
        {
            if (string.IsNullOrWhiteSpace(entry.ImageName))
            {
                continue;
            }

            var normalized = entry.ImageName.Trim();
            processList.Add(new ProcessEntry(entry.Pid, normalized));
            if (imageSet.Add(normalized))
            {
                imageList.Add(normalized);
            }
        }

        imageList.Sort(StringComparer.OrdinalIgnoreCase);
        processList.Sort((a, b) => a.Pid.CompareTo(b.Pid));
        return new ProcessSnapshot(imageList.ToArray(), processList.ToArray());
    }
}
