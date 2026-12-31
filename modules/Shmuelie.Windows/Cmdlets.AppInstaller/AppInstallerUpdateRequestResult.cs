namespace Shmuelie.Windows.Cmdlets;

/// <summary>
/// Evidence that an App Installer update-check request completed without a
/// service error. Does not report an installed version or a version change.
/// </summary>
public sealed class AppInstallerUpdateRequestResult
{
    internal AppInstallerUpdateRequestResult(AppInstallerApplication application)
        : this(
            application.Name,
            application.PackageFullName,
            application.PackageFamilyName,
            application.AppInstallerUri,
            status: "Completed",
            requestCompleted: true,
            error: null)
    {
    }

    internal AppInstallerUpdateRequestResult(
        string? name,
        string? packageFullName,
        string? packageFamilyName,
        string? appInstallerUri,
        string status,
        bool requestCompleted,
        string? error)
    {
        Name = name;
        PackageFullName = packageFullName;
        PackageFamilyName = packageFamilyName;
        AppInstallerUri = appInstallerUri;
        Status = status;
        RequestCompleted = requestCompleted;
        Error = error;
    }

    /// <summary>Gets the package identity name.</summary>
    public string? Name { get; }

    /// <summary>Gets the package full name observed before the request.</summary>
    public string? PackageFullName { get; }

    /// <summary>Gets the package family name.</summary>
    public string? PackageFamilyName { get; }

    /// <summary>Gets the App Installer URI used for the request.</summary>
    public string? AppInstallerUri { get; }

    /// <summary>Gets the App Installer URI used for the request.</summary>
    public string? Uri => AppInstallerUri;

    /// <summary>Gets the operation represented by this result.</summary>
    public string Operation => "UpdateCheck";

    /// <summary>Gets whether the request completed without a service error.</summary>
    public bool RequestCompleted { get; }

    /// <summary>Gets the request status (<c>Completed</c>, <c>Failed</c>, or <c>Skipped</c>).</summary>
    public string Status { get; }

    /// <summary>Gets the request failure detail, or <see langword="null"/> when no error occurred.</summary>
    public string? Error { get; }
}
