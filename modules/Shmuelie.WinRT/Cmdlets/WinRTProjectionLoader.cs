using System.Management.Automation;
using System.Reflection;
using System.Runtime.Loader;
using System.Runtime.Versioning;

namespace Shmuelie.WinRT.Cmdlets;

/// <summary>
/// Custom <see cref="AssemblyLoadContext"/> for caller-supplied CsWinRT
/// projection assemblies. Delegates shared WinRT runtime and Windows SDK
/// assemblies to <see cref="AssemblyLoadContext.Default"/> so WinRT interfaces
/// retain identical runtime type identity across modules (e.g.
/// <c>Shmuelie.WinRT</c> and <c>Shmuelie.Windows</c>), while resolving
/// projection-private dependencies from the projection directory.
/// </summary>
[SupportedOSPlatform("windows10.0.19041.0")]
internal sealed class WinRTProjectionLoadContext : AssemblyLoadContext
{
    private static readonly HashSet<string> SharedDefaultAssemblies = new(StringComparer.OrdinalIgnoreCase)
    {
        "WinRT.Runtime",
        "Microsoft.Windows.SDK.NET",
        "System.Management.Automation"
    };

    private readonly AssemblyDependencyResolver _resolver;
    private readonly string _baseDirectory;

    public WinRTProjectionLoadContext(string projectionAssemblyPath)
        : base($"Shmuelie.WinRT.Projection:{Path.GetFileNameWithoutExtension(projectionAssemblyPath)}", isCollectible: false)
    {
        _resolver = new AssemblyDependencyResolver(projectionAssemblyPath);
        _baseDirectory = Path.GetDirectoryName(projectionAssemblyPath) ?? string.Empty;
    }

    protected override Assembly? Load(AssemblyName assemblyName)
    {
        string? simpleName = assemblyName.Name;
        if (string.IsNullOrEmpty(simpleName))
        {
            return null;
        }

        if (SharedDefaultAssemblies.Contains(simpleName) || IsLoadedInDefaultContext(simpleName))
        {
            return null;
        }

        string? resolvedPath = _resolver.ResolveAssemblyToPath(assemblyName);
        if (!string.IsNullOrEmpty(resolvedPath) && File.Exists(resolvedPath))
        {
            return LoadFromAssemblyPath(resolvedPath);
        }

        if (!string.IsNullOrEmpty(_baseDirectory))
        {
            string siblingPath = Path.Combine(_baseDirectory, simpleName + ".dll");
            if (File.Exists(siblingPath))
            {
                return LoadFromAssemblyPath(siblingPath);
            }
        }

        return null;
    }

    protected override nint LoadUnmanagedDll(string unmanagedDllName)
    {
        string? libraryPath = _resolver.ResolveUnmanagedDllToPath(unmanagedDllName);
        if (!string.IsNullOrEmpty(libraryPath) && File.Exists(libraryPath))
        {
            return LoadUnmanagedDllFromPath(libraryPath);
        }

        return nint.Zero;
    }

    private static bool IsLoadedInDefaultContext(string simpleName)
    {
        foreach (Assembly loaded in Default.Assemblies)
        {
            if (string.Equals(loaded.GetName().Name, simpleName, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
        }

        return false;
    }
}

/// <summary>
/// Thread-safe loader and registry for Windows SDK and custom CsWinRT
/// projection assemblies.
/// </summary>
[SupportedOSPlatform("windows10.0.19041.0")]
internal static class WinRTProjectionLoader
{
    private const string WinRTRuntimeSimpleName = "WinRT.Runtime";
    private const string WindowsSdkSimpleName = "Microsoft.Windows.SDK.NET";

    private static readonly object SyncRoot = new();
    private static readonly Dictionary<string, Assembly> CustomProjectionsByPath = new(StringComparer.OrdinalIgnoreCase);
    private static readonly Dictionary<string, Assembly> TrackedProjectionsByName = new(StringComparer.OrdinalIgnoreCase);

    internal static string? ModuleBinDirectoryOverride;

    /// <summary>
    /// Ensures <c>WinRT.Runtime.dll</c> and <c>Microsoft.Windows.SDK.NET.dll</c>
    /// are loaded into <see cref="AssemblyLoadContext.Default"/>, reusing any
    /// already-loaded compatible assemblies (e.g., from <c>Shmuelie.Windows</c>).
    /// </summary>
    public static WinRTProjectionInfo ImportWindowsSdkProjection()
    {
        lock (SyncRoot)
        {
            string binDir = ResolveModuleBinDirectory();
            _ = EnsureDefaultAssembly(WinRTRuntimeSimpleName, Path.Combine(binDir, WinRTRuntimeSimpleName + ".dll"));
            (Assembly sdkAssembly, bool alreadyLoaded) = EnsureDefaultAssembly(
                WindowsSdkSimpleName,
                Path.Combine(binDir, WindowsSdkSimpleName + ".dll"));

            TrackAssembly(sdkAssembly);
            return CreateInfo(sdkAssembly, source: "WindowsSdk", alreadyLoaded);
        }
    }

    /// <summary>
    /// Loads a caller-supplied CsWinRT projection assembly from disk with
    /// dependency isolation and shared <c>WinRT.Runtime</c> / Windows SDK
    /// identity in <see cref="AssemblyLoadContext.Default"/>.
    /// </summary>
    public static WinRTProjectionInfo ImportCustomProjection(string filePath)
    {
        if (string.IsNullOrWhiteSpace(filePath))
        {
            throw new ArgumentException("Projection assembly path cannot be empty.", nameof(filePath));
        }

        string fullPath = Path.GetFullPath(filePath);
        if (!File.Exists(fullPath))
        {
            throw new FileNotFoundException($"WinRT projection assembly was not found: '{fullPath}'.", fullPath);
        }

        lock (SyncRoot)
        {
            string binDir = ResolveModuleBinDirectory();
            string runtimePath = Path.Combine(binDir, WinRTRuntimeSimpleName + ".dll");
            if (File.Exists(runtimePath))
            {
                _ = EnsureDefaultAssembly(WinRTRuntimeSimpleName, runtimePath);
            }

            string sdkPath = Path.Combine(binDir, WindowsSdkSimpleName + ".dll");
            if (File.Exists(sdkPath))
            {
                (Assembly sdk, _) = EnsureDefaultAssembly(WindowsSdkSimpleName, sdkPath);
                TrackAssembly(sdk);
            }

            // Read the assembly name before loading so we never create a
            // duplicate copy of an assembly already hosted in Default ALC.
            AssemblyName requestedName = AssemblyName.GetAssemblyName(fullPath);
            string simpleName = requestedName.Name ?? Path.GetFileNameWithoutExtension(fullPath);

            Assembly? existingDefault = FindInDefaultContext(simpleName);
            if (existingDefault is not null)
            {
                TrackAssembly(existingDefault);
                string source = string.Equals(simpleName, WindowsSdkSimpleName, StringComparison.OrdinalIgnoreCase)
                    ? "WindowsSdk"
                    : "Custom";
                return CreateInfo(existingDefault, source, alreadyLoaded: true);
            }

            if (CustomProjectionsByPath.TryGetValue(fullPath, out Assembly? cachedByPath))
            {
                TrackAssembly(cachedByPath);
                return CreateInfo(cachedByPath, source: "Custom", alreadyLoaded: true);
            }

            if (TrackedProjectionsByName.TryGetValue(simpleName, out Assembly? cachedByName))
            {
                return CreateInfo(cachedByName, source: "Custom", alreadyLoaded: true);
            }

            var context = new WinRTProjectionLoadContext(fullPath);
            Assembly loaded = context.LoadFromAssemblyPath(fullPath);
            CustomProjectionsByPath[fullPath] = loaded;
            TrackAssembly(loaded);
            return CreateInfo(loaded, source: "Custom", alreadyLoaded: false);
        }
    }

    /// <summary>
    /// Queries publicly exported types from loaded WinRT projection assemblies
    /// (auto-loading the bundled Windows SDK projection when no projections
    /// have been loaded yet).
    /// </summary>
    public static IReadOnlyList<Type> GetProjectedTypes(
        string? namePattern,
        string? namespacePattern,
        string? projectionPattern)
    {
        List<Assembly> assemblies;
        lock (SyncRoot)
        {
            if (TrackedProjectionsByName.Count == 0)
            {
                _ = ImportWindowsSdkProjection();
            }

            assemblies = TrackedProjectionsByName.Values.ToList();
        }

        WildcardPattern? projWildcard = CreateWildcard(projectionPattern);
        WildcardPattern? nsWildcard = CreateWildcard(namespacePattern);
        WildcardPattern? nameWildcard = CreateWildcard(namePattern);
        bool matchFullNameOnly = !string.IsNullOrEmpty(namePattern) && namePattern.Contains('.');

        var matches = new List<Type>();
        foreach (Assembly assembly in assemblies)
        {
            string asmName = assembly.GetName().Name ?? string.Empty;
            if (projWildcard is not null && !projWildcard.IsMatch(asmName))
            {
                continue;
            }

            foreach (Type type in GetSafeExportedTypes(assembly))
            {
                if (!type.IsPublic)
                {
                    continue;
                }

                if (nsWildcard is not null && !nsWildcard.IsMatch(type.Namespace ?? string.Empty))
                {
                    continue;
                }

                if (nameWildcard is not null)
                {
                    string fullName = type.FullName ?? type.Name;
                    bool matched = matchFullNameOnly
                        ? nameWildcard.IsMatch(fullName)
                        : nameWildcard.IsMatch(type.Name) || nameWildcard.IsMatch(fullName);
                    if (!matched)
                    {
                        continue;
                    }
                }

                matches.Add(type);
            }
        }

        matches.Sort(static (left, right) =>
            StringComparer.OrdinalIgnoreCase.Compare(left.FullName ?? left.Name, right.FullName ?? right.Name));
        return matches;
    }

    private static string ResolveModuleBinDirectory()
    {
        if (!string.IsNullOrWhiteSpace(ModuleBinDirectoryOverride))
        {
            return ModuleBinDirectoryOverride;
        }

        return Path.GetDirectoryName(typeof(WinRTProjectionLoader).Assembly.Location)
            ?? AppContext.BaseDirectory;
    }

    private static (Assembly Assembly, bool AlreadyLoaded) EnsureDefaultAssembly(string simpleName, string fallbackPath)
    {
        Assembly? existing = FindInDefaultContext(simpleName);
        if (existing is not null)
        {
            return (existing, true);
        }

        if (!File.Exists(fallbackPath))
        {
            throw new FileNotFoundException(
                $"Bundled WinRT runtime assembly '{simpleName}.dll' was not found at '{fallbackPath}'.",
                fallbackPath);
        }

        Assembly loaded = AssemblyLoadContext.Default.LoadFromAssemblyPath(Path.GetFullPath(fallbackPath));
        return (loaded, false);
    }

    private static Assembly? FindInDefaultContext(string simpleName)
    {
        foreach (Assembly assembly in AssemblyLoadContext.Default.Assemblies)
        {
            if (string.Equals(assembly.GetName().Name, simpleName, StringComparison.OrdinalIgnoreCase))
            {
                return assembly;
            }
        }

        return null;
    }

    private static void TrackAssembly(Assembly assembly)
    {
        string? name = assembly.GetName().Name;
        if (!string.IsNullOrEmpty(name) && !TrackedProjectionsByName.ContainsKey(name))
        {
            TrackedProjectionsByName[name] = assembly;
        }
    }

    private static WinRTProjectionInfo CreateInfo(Assembly assembly, string source, bool alreadyLoaded)
    {
        AssemblyName asmName = assembly.GetName();
        AssemblyLoadContext? alc = AssemblyLoadContext.GetLoadContext(assembly);
        int exportedTypeCount = GetSafeExportedTypes(assembly).Count(static t => t.IsPublic);

        return new WinRTProjectionInfo(
            assemblyName: asmName.Name ?? string.Empty,
            version: asmName.Version,
            location: assembly.Location,
            source: source,
            alreadyLoaded: alreadyLoaded,
            loadContextName: alc?.Name ?? "Default",
            exportedTypeCount: exportedTypeCount,
            assembly: assembly);
    }

    private static IEnumerable<Type> GetSafeExportedTypes(Assembly assembly)
    {
        try
        {
            return assembly.GetExportedTypes();
        }
        catch (ReflectionTypeLoadException ex)
        {
            return ex.Types.Where(static t => t is not null)!;
        }
    }

    private static WildcardPattern? CreateWildcard(string? pattern)
    {
        if (string.IsNullOrWhiteSpace(pattern))
        {
            return null;
        }

        return new WildcardPattern(pattern, WildcardOptions.IgnoreCase);
    }
}
