using System.Reflection;

namespace Shmuelie.WinRT.Cmdlets;

/// <summary>
/// Metadata describing a loaded Windows Runtime (WinRT) projection assembly.
/// </summary>
public sealed class WinRTProjectionInfo
{
    /// <summary>
    /// Initializes a new <see cref="WinRTProjectionInfo"/> instance.
    /// </summary>
    public WinRTProjectionInfo(
        string assemblyName,
        Version? version,
        string location,
        string source,
        bool alreadyLoaded,
        string loadContextName,
        int exportedTypeCount,
        Assembly assembly)
    {
        AssemblyName = assemblyName;
        Version = version;
        Location = location;
        Source = source;
        AlreadyLoaded = alreadyLoaded;
        LoadContextName = loadContextName;
        ExportedTypeCount = exportedTypeCount;
        Assembly = assembly;
    }

    /// <summary>Simple name of the projection assembly.</summary>
    public string AssemblyName { get; }

    /// <summary>Version of the loaded projection assembly, if available.</summary>
    public Version? Version { get; }

    /// <summary>Filesystem path of the loaded projection assembly.</summary>
    public string Location { get; }

    /// <summary>Origin of the projection (<c>WindowsSdk</c> or <c>Custom</c>).</summary>
    public string Source { get; }

    /// <summary>True when an already-loaded assembly was reused instead of loading a new copy.</summary>
    public bool AlreadyLoaded { get; }

    /// <summary>Name of the <see cref="System.Runtime.Loader.AssemblyLoadContext"/> hosting the assembly.</summary>
    public string LoadContextName { get; }

    /// <summary>Number of publicly exported types discovered in the projection assembly.</summary>
    public int ExportedTypeCount { get; }

    /// <summary>The loaded <see cref="System.Reflection.Assembly"/> instance.</summary>
    public Assembly Assembly { get; }
}
