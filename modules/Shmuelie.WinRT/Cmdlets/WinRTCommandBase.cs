using System.Management.Automation;
using System.Runtime.Versioning;

namespace Shmuelie.WinRT.Cmdlets;

/// <summary>
/// Shared platform guard and helpers for <c>Shmuelie.WinRT</c> cmdlets.
/// </summary>
[SupportedOSPlatform("windows10.0.19041.0")]
public abstract class WinRTCommandBase : PSCmdlet
{
    internal static Func<bool>? PlatformCheckOverride;

    /// <summary>
    /// Ensures the current host is Windows 10 build 19041 or later, throwing a
    /// terminating <see cref="PlatformNotSupportedException"/> otherwise.
    /// </summary>
    protected void EnsureSupportedWindows()
    {
        bool supported = PlatformCheckOverride is not null
            ? PlatformCheckOverride()
            : OperatingSystem.IsWindowsVersionAtLeast(10, 0, 19041);

        if (!supported)
        {
            ThrowTerminatingError(new ErrorRecord(
                new PlatformNotSupportedException("Shmuelie.WinRT requires Windows 10 (build 19041 or later) with PowerShell 7.4+."),
                "UnsupportedPlatform",
                ErrorCategory.NotImplemented,
                targetObject: null));
        }
    }
}
