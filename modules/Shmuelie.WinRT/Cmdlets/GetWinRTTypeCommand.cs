using System.Management.Automation;
using System.Runtime.Versioning;

namespace Shmuelie.WinRT.Cmdlets;

/// <summary>
/// Discovers and resolves projected Windows Runtime (WinRT) .NET types from
/// loaded CsWinRT projection assemblies.
/// </summary>
[Cmdlet(
    VerbsCommon.Get,
    "WinRTType",
    HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.WinRT/Get-WinRTType.html")]
[OutputType(typeof(Type))]
[SupportedOSPlatform("windows10.0.19041.0")]
public sealed class GetWinRTTypeCommand : WinRTCommandBase
{
    /// <summary>
    /// Optional type name or full type name filter (supports wildcards).
    /// </summary>
    [Parameter(Position = 0, ValueFromPipeline = true)]
    [SupportsWildcards]
    public string? Name { get; set; }

    /// <summary>
    /// Optional WinRT namespace filter (supports wildcards, e.g.
    /// <c>Windows.Management.Deployment</c> or <c>Windows.Storage*</c>).
    /// </summary>
    [Parameter(Position = 1)]
    [SupportsWildcards]
    public string? Namespace { get; set; }

    /// <summary>
    /// Optional projection assembly simple-name filter (supports wildcards,
    /// e.g. <c>Microsoft.Windows.SDK.NET</c>).
    /// </summary>
    [Parameter]
    [SupportsWildcards]
    public string? Projection { get; set; }

    /// <inheritdoc/>
    protected override void BeginProcessing()
    {
        EnsureSupportedWindows();
    }

    /// <inheritdoc/>
    protected override void ProcessRecord()
    {
        try
        {
            IReadOnlyList<Type> types = WinRTProjectionLoader.GetProjectedTypes(Name, Namespace, Projection);
            WriteObject(types, enumerateCollection: true);
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "WinRTTypeLookupFailed", ErrorCategory.OpenError, Name ?? Namespace ?? Projection));
        }
    }
}
