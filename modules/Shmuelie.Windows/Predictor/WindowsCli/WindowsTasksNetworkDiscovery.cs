using System.Diagnostics;
using System.Net.NetworkInformation;

namespace WindowsCliPredictor;

internal sealed class ScheduledTasksLocalDiscovery
{
    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);
    private const int MaxTasks = 512;

    private volatile string[]? _cached;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static string[]? TasksOverride { get; set; }

    public void Invalidate()
    {
        _cached = null;
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public string[] GetTasks(bool synchronousIfEmpty, CancellationToken cancellationToken)
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var current = _cached;
        if (current is null && synchronousIfEmpty && !cancellationToken.IsCancellationRequested)
        {
            var fresh = FetchTasks();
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
                    _cached = FetchTasks();
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"WindowsCliPredictor scheduled task discovery failed: {ex}");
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

    internal static string[] FetchTasks()
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var overrideTasks = TasksOverride;
        if (overrideTasks is not null)
        {
            return Normalize(overrideTasks);
        }

        var systemRoot = Environment.GetEnvironmentVariable("SystemRoot");
        if (string.IsNullOrWhiteSpace(systemRoot))
        {
            systemRoot = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        }

        if (string.IsNullOrWhiteSpace(systemRoot))
        {
            return [];
        }

        var tasksRoot = Path.Combine(systemRoot, "System32", "Tasks");
        return EnumerateTasksDirectory(tasksRoot);
    }

    internal static string[] EnumerateTasksDirectory(string tasksRoot)
    {
        if (string.IsNullOrWhiteSpace(tasksRoot) || !Directory.Exists(tasksRoot))
        {
            return [];
        }

        var results = new List<string>();
        var pendingDirs = new Stack<string>();
        pendingDirs.Push(tasksRoot);

        while (pendingDirs.Count > 0 && results.Count < MaxTasks)
        {
            var currentDir = pendingDirs.Pop();
            IEnumerable<string> files;
            try
            {
                files = Directory.EnumerateFiles(currentDir);
            }
            catch
            {
                files = [];
            }

            foreach (var file in files)
            {
                if (results.Count >= MaxTasks)
                {
                    break;
                }

                var relative = Path.GetRelativePath(tasksRoot, file);
                if (!string.IsNullOrWhiteSpace(relative))
                {
                    results.Add("\\" + relative.Replace('/', '\\'));
                }
            }

            IEnumerable<string> subDirs;
            try
            {
                subDirs = Directory.EnumerateDirectories(currentDir);
            }
            catch
            {
                subDirs = [];
            }

            foreach (var subDir in subDirs)
            {
                pendingDirs.Push(subDir);
            }
        }

        return Normalize(results);
    }

    private static string[] Normalize(IEnumerable<string> entries)
    {
        var list = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var raw in entries)
        {
            var trimmed = raw?.Trim();
            if (!string.IsNullOrWhiteSpace(trimmed) && seen.Add(trimmed))
            {
                list.Add(trimmed);
            }
        }

        list.Sort(StringComparer.OrdinalIgnoreCase);
        return list.ToArray();
    }
}

internal sealed class NetworkInterfaceLocalDiscovery
{
    private static readonly TimeSpan CacheDuration = TimeSpan.FromSeconds(30);

    private volatile string[]? _cached;
    private long _cacheTimeTicks = DateTime.MinValue.Ticks;
    private int _refreshing;

    internal static string[]? InterfacesOverride { get; set; }

    public void Invalidate()
    {
        _cached = null;
        Interlocked.Exchange(ref _cacheTimeTicks, DateTime.MinValue.Ticks);
    }

    public string[] GetInterfaces(bool synchronousIfEmpty, CancellationToken cancellationToken)
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var current = _cached;
        if (current is null && synchronousIfEmpty && !cancellationToken.IsCancellationRequested)
        {
            var fresh = FetchInterfaces();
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
                    _cached = FetchInterfaces();
                    Interlocked.Exchange(ref _cacheTimeTicks, DateTime.UtcNow.Ticks);
                }
                catch (Exception ex)
                {
                    Debug.WriteLine($"WindowsCliPredictor network interface discovery failed: {ex}");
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

    internal static string[] FetchInterfaces()
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        var overrideNames = InterfacesOverride;
        if (overrideNames is not null)
        {
            return Normalize(overrideNames);
        }

        try
        {
            var names = NetworkInterface.GetAllNetworkInterfaces()
                .Select(n => n.Name)
                .Where(n => !string.IsNullOrWhiteSpace(n));
            return Normalize(names);
        }
        catch
        {
            return [];
        }
    }

    private static string[] Normalize(IEnumerable<string> rawNames)
    {
        var list = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var raw in rawNames)
        {
            var trimmed = raw?.Trim();
            if (!string.IsNullOrWhiteSpace(trimmed) && seen.Add(trimmed))
            {
                list.Add(trimmed);
            }
        }

        list.Sort(StringComparer.OrdinalIgnoreCase);
        return list.ToArray();
    }
}
