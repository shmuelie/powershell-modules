using System.Management.Automation;
using System.Reflection;
using System.Runtime.Loader;

namespace Shmuelie.Tui.Spectre;

/// <summary>
/// Isolated <see cref="AssemblyLoadContext"/> hosting
/// <c>Shmuelie.Tui.Spectre.Engine.dll</c>, <c>Spectre.Console.dll</c>, and
/// <c>Spectre.Console.Ansi.dll</c> from <c>bin/lib/</c> so bundled Spectre
/// assemblies never conflict with other PowerShell modules in
/// <see cref="AssemblyLoadContext.Default"/>.
/// </summary>
internal sealed class SpectreModuleLoadContext : AssemblyLoadContext
{
    private static readonly string CmdletsAssemblyName = typeof(SpectreModuleLoadContext).Assembly.GetName().Name!;
    private readonly string _libDirectory;
    private readonly AssemblyDependencyResolver _resolver;

    public SpectreModuleLoadContext(string engineAssemblyPath)
        : base("Shmuelie.Tui.Spectre", isCollectible: false)
    {
        _libDirectory = Path.GetDirectoryName(engineAssemblyPath) ?? string.Empty;
        _resolver = new AssemblyDependencyResolver(engineAssemblyPath);
    }

    protected override Assembly? Load(AssemblyName assemblyName)
    {
        string? simpleName = assemblyName.Name;
        if (string.IsNullOrEmpty(simpleName))
        {
            return null;
        }

        // Keep the cmdlets facade and PowerShell SDK bound to Default ALC so
        // ISpectreEngine and contract types share identity across the boundary.
        if (string.Equals(simpleName, CmdletsAssemblyName, StringComparison.OrdinalIgnoreCase) ||
            string.Equals(simpleName, "System.Management.Automation", StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }

        string? resolved = _resolver.ResolveAssemblyToPath(assemblyName);
        if (!string.IsNullOrEmpty(resolved) && File.Exists(resolved))
        {
            return LoadFromAssemblyPath(resolved);
        }

        if (!string.IsNullOrEmpty(_libDirectory))
        {
            string candidate = Path.Combine(_libDirectory, simpleName + ".dll");
            if (File.Exists(candidate))
            {
                return LoadFromAssemblyPath(candidate);
            }
        }

        return null;
    }
}

/// <summary>
/// Bootstraps and caches the isolated <see cref="ISpectreEngine"/> instance on
/// module import and exposes deterministic test hooks.
/// </summary>
public sealed class SpectreModuleInitializer : IModuleAssemblyInitializer
{
    private static readonly object SyncRoot = new();
    private static SpectreModuleLoadContext? _loadContext;
    private static ISpectreEngine? _engine;

    public void OnImport()
    {
        // Eagerly validate that the isolated ALC can be initialized when lib/
        // is present without leaking Spectre.Console into Default ALC.
        _ = EnsureEngine();
    }

    internal static ISpectreEngine EnsureEngine()
    {
        if (_engine is not null)
        {
            return _engine;
        }

        lock (SyncRoot)
        {
            if (_engine is not null)
            {
                return _engine;
            }

            string cmdletsDir = Path.GetDirectoryName(typeof(SpectreModuleInitializer).Assembly.Location)
                ?? AppContext.BaseDirectory;
            string enginePath = Path.Combine(cmdletsDir, "lib", "Shmuelie.Tui.Spectre.Engine.dll");
            if (!File.Exists(enginePath))
            {
                throw new FileNotFoundException(
                    $"Isolated Spectre engine assembly was not found at '{enginePath}'. Build or stage the module before importing.",
                    enginePath);
            }

            _loadContext = new SpectreModuleLoadContext(enginePath);
            Assembly engineAssembly = _loadContext.LoadFromAssemblyPath(Path.GetFullPath(enginePath));
            Type engineType = engineAssembly.GetType("Shmuelie.Tui.Spectre.Engine.SpectreEngine", throwOnError: true)!;
            _engine = (ISpectreEngine)Activator.CreateInstance(engineType)!;
            return _engine;
        }
    }

    /// <summary>
    /// Loads a test assembly (such as <c>Spectre.Console.Testing.dll</c>) into
    /// the isolated Spectre <see cref="AssemblyLoadContext"/> so deterministic
    /// Pester tests can construct and inject a real <c>TestConsole</c> without
    /// loading <c>Spectre.Console</c> into <see cref="AssemblyLoadContext.Default"/>.
    /// </summary>
    public static Assembly LoadAssemblyInSpectreContext(string assemblyPath)
    {
        _ = EnsureEngine();
        if (_loadContext is null)
        {
            throw new InvalidOperationException("Spectre module load context is not initialized.");
        }

        return _loadContext.LoadFromAssemblyPath(Path.GetFullPath(assemblyPath));
    }

    /// <summary>
    /// Overrides the active Spectre console for deterministic testing. Pass
    /// <c>null</c> to restore the live terminal console.
    /// </summary>
    public static void SetConsoleOverride(object? testConsole)
    {
        EnsureEngine().SetConsoleOverride(testConsole);
    }

    /// <summary>
    /// Returns the name of the <see cref="AssemblyLoadContext"/> hosting
    /// <c>Spectre.Console</c> for isolation diagnostics and tests.
    /// </summary>
    public static string GetEngineLoadContextName()
    {
        ISpectreEngine engine = EnsureEngine();
        return AssemblyLoadContext.GetLoadContext(engine.GetType().Assembly)?.Name ?? "Default";
    }
}
