using System.Collections.ObjectModel;
using System.Management.Automation;
using System.Runtime.Versioning;

namespace Shmuelie.WinRT.Cmdlets;

/// <summary>
/// Loads the bundled Windows SDK WinRT projection
/// (<c>Microsoft.Windows.SDK.NET.dll</c> / <c>WinRT.Runtime.dll</c>) or
/// caller-supplied CsWinRT projection assemblies safely into PowerShell 7.4+.
/// </summary>
[Cmdlet(
    VerbsData.Import,
    "WinRTProjection",
    DefaultParameterSetName = WindowsSdkParameterSet,
    HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.WinRT/Import-WinRTProjection.html")]
[OutputType(typeof(WinRTProjectionInfo))]
[SupportedOSPlatform("windows10.0.19041.0")]
public sealed class ImportWinRTProjectionCommand : WinRTCommandBase
{
    private const string WindowsSdkParameterSet = "WindowsSdk";
    private const string PathParameterSet = "Path";
    private const string LiteralPathParameterSet = "LiteralPath";

    /// <summary>
    /// One or more filesystem paths (supporting wildcards) to CsWinRT
    /// projection assemblies (<c>.dll</c>) to load.
    /// </summary>
    [Parameter(
        Mandatory = true,
        Position = 0,
        ParameterSetName = PathParameterSet,
        ValueFromPipeline = true,
        ValueFromPipelineByPropertyName = true)]
    [ValidateNotNullOrEmpty]
    [SupportsWildcards]
    public string[] Path { get; set; } = Array.Empty<string>();

    /// <summary>
    /// One or more literal filesystem paths to CsWinRT projection assemblies
    /// (<c>.dll</c>) to load without wildcard expansion.
    /// </summary>
    [Parameter(
        Mandatory = true,
        ParameterSetName = LiteralPathParameterSet,
        ValueFromPipelineByPropertyName = true)]
    [ValidateNotNullOrEmpty]
    [Alias("PSPath", "LP")]
    public string[] LiteralPath { get; set; } = Array.Empty<string>();

    /// <inheritdoc/>
    protected override void BeginProcessing()
    {
        EnsureSupportedWindows();
    }

    /// <inheritdoc/>
    protected override void ProcessRecord()
    {
        if (string.Equals(ParameterSetName, WindowsSdkParameterSet, StringComparison.Ordinal))
        {
            try
            {
                WriteObject(WinRTProjectionLoader.ImportWindowsSdkProjection());
            }
            catch (Exception ex)
            {
                WriteError(CreateLoadError(ex, "WindowsSdk"));
            }

            return;
        }

        if (string.Equals(ParameterSetName, PathParameterSet, StringComparison.Ordinal))
        {
            foreach (string input in Path)
            {
                Collection<string> resolvedPaths;
                try
                {
                    resolvedPaths = GetResolvedProviderPathFromPSPath(input, out ProviderInfo provider);
                    if (!string.Equals(provider.Name, "FileSystem", StringComparison.OrdinalIgnoreCase))
                    {
                        throw new ArgumentException($"Projection path must refer to the FileSystem provider: '{input}'.", nameof(Path));
                    }
                }
                catch (Exception ex)
                {
                    WriteError(CreateLoadError(ex, input));
                    continue;
                }

                foreach (string resolved in resolvedPaths)
                {
                    ImportSinglePath(resolved);
                }
            }

            return;
        }

        foreach (string input in LiteralPath)
        {
            string resolved;
            try
            {
                resolved = SessionState.Path.GetUnresolvedProviderPathFromPSPath(input, out ProviderInfo provider, out _);
                if (!string.Equals(provider.Name, "FileSystem", StringComparison.OrdinalIgnoreCase))
                {
                    throw new ArgumentException($"Projection path must refer to the FileSystem provider: '{input}'.", nameof(LiteralPath));
                }
            }
            catch (Exception ex)
            {
                WriteError(CreateLoadError(ex, input));
                continue;
            }

            ImportSinglePath(resolved);
        }
    }

    private void ImportSinglePath(string resolvedPath)
    {
        try
        {
            WriteObject(WinRTProjectionLoader.ImportCustomProjection(resolvedPath));
        }
        catch (Exception ex)
        {
            WriteError(CreateLoadError(ex, resolvedPath));
        }
    }

    private static ErrorRecord CreateLoadError(Exception ex, object? target)
    {
        ErrorCategory category = ex switch
        {
            FileNotFoundException or ItemNotFoundException => ErrorCategory.ObjectNotFound,
            BadImageFormatException or ArgumentException => ErrorCategory.InvalidArgument,
            PlatformNotSupportedException => ErrorCategory.NotImplemented,
            _ => ErrorCategory.OpenError
        };

        return new ErrorRecord(ex, "WinRTProjectionLoadFailed", category, target);
    }
}
