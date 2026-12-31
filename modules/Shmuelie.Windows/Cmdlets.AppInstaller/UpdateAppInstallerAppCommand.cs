using System;
using System.Collections.Generic;
using System.Management.Automation;
using System.Runtime.Versioning;

namespace Shmuelie.Windows.Cmdlets;

/// <summary>
/// Triggers update checks for apps installed from App Installer files.
/// </summary>
/// <remarks>
/// Discovers apps installed from <c>.appinstaller</c> files and re-registers
/// their App Installer URI through the in-process WinRT <c>PackageManager</c>
/// API to trigger an update check. All supported builds use
/// AddPackageByAppInstallerFileAsync with AddPackageByAppInstallerOptions.None
/// and the original App Installer URI. In-use errors remain explicit; the
/// command does not request deferred registration. No application is implicitly
/// force-closed or restarted, and failed requests are not retried with other options.
/// Pass one or more package names, full names, or family names
/// to update specific apps. A standalone invocation without a name updates
/// every discovered App Installer app. An empty pipeline updates nothing.
/// Objects from <c>Get-AppInstallerApp</c> can be piped in by property name;
/// null, empty, and whitespace-only identities are rejected. Windows only.
/// The <c>ByUri</c> parameter set accepts absolute App Installer URIs by value
/// or property name and does not require package discovery. URI values must be
/// absolute and use <c>http</c>, <c>https</c>, <c>file</c>, or UNC.
/// With <c>-PassThru</c>, emits a request-completion result only after the
/// App Installer operation completes. Failed requests emit a non-terminating
/// error and, with <c>-PassThru</c>, a failed request result object. This does
/// not establish that an installed package version changed or that
/// registration was deferred. Completion does not mean the running app was
/// upgraded. Without <c>-PassThru</c>, emits nothing.
/// </remarks>
[Cmdlet(
    VerbsData.Update,
    "AppInstallerApp",
    DefaultParameterSetName = ParameterSetByName,
    SupportsShouldProcess = true,
    HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Update-AppInstallerApp.html")]
[OutputType(typeof(AppInstallerUpdateRequestResult))]
[SupportedOSPlatform("windows10.0.19041.0")]
public sealed class UpdateAppInstallerAppCommand : AppInstallerCommandBase
{
    private const string ParameterSetByName = "ByName";
    private const string ParameterSetByUri = "ByUri";

    /// <summary>
    /// Package identity name, package full name, or package family name to
    /// update. Accepts pipeline input by property name. When omitted from a
    /// standalone invocation, every discovered App Installer app is updated.
    /// Empty pipelines do not select any apps. Supplied identities must not be
    /// null, empty, or whitespace-only.
    /// </summary>
    [Parameter(Position = 0, ValueFromPipelineByPropertyName = true, ParameterSetName = ParameterSetByName)]
    [Parameter(ValueFromPipelineByPropertyName = true, ParameterSetName = ParameterSetByUri)]
    [Alias("PackageName", "PackageFullName", "PackageFamilyName")]
    [ValidateNotNullOrWhiteSpace]
    public string[]? Name { get; set; }

    /// <summary>
    /// App Installer URI to update. Accepts pipeline input by value or by
    /// property name in the <c>ByUri</c> parameter set.
    /// </summary>
    [Parameter(Mandatory = true, ValueFromPipeline = true, ValueFromPipelineByPropertyName = true, ParameterSetName = ParameterSetByUri)]
    [AppInstallerUriPipelineInput]
    [ValidateNotNullOrWhiteSpace]
    public string[]? Uri { get; set; }

    /// <summary>
    /// Emits package identity and update-check request completion, not an
    /// installation or version-change result.
    /// </summary>
    [Parameter]
    public SwitchParameter PassThru { get; set; }

    private readonly List<string> _requestedNames = new();
    private readonly List<string> _requestedUris = new();
    private readonly List<string?> _requestedUriDisplayNames = new();
    private bool _updateAll;
    private readonly Func<IReadOnlyList<AppInstallerApplication>> _getApplications;
    private readonly Action<string> _update;

    /// <summary>
    /// Creates the cmdlet using the in-process App Installer service.
    /// </summary>
    public UpdateAppInstallerAppCommand()
        : this(AppInstallerService.GetApplications, AppInstallerService.Update)
    {
    }

    internal UpdateAppInstallerAppCommand(
        Func<IReadOnlyList<AppInstallerApplication>> getApplications,
        Action<string> update)
    {
        _getApplications = getApplications;
        _update = update;
    }

    /// <inheritdoc/>
    protected override void BeginProcessing()
    {
        EnsureWindows();
    }

    /// <inheritdoc/>
    protected override void ProcessRecord()
    {
        if (ParameterSetName.Equals(ParameterSetByUri, StringComparison.Ordinal))
        {
            ProcessUriRecord();
            return;
        }

        if (Name is null)
        {
            _updateAll = !MyInvocation.ExpectingInput;
            return;
        }

        _requestedNames.AddRange(Name);
    }

    /// <inheritdoc/>
    protected override void EndProcessing()
    {
        if (ParameterSetName.Equals(ParameterSetByUri, StringComparison.Ordinal))
        {
            ProcessUriUpdates();
            return;
        }

        // EndProcessing also runs after an empty pipeline or failed input binding.
        if (!_updateAll && _requestedNames.Count == 0)
        {
            return;
        }

        IReadOnlyList<AppInstallerApplication> apps = _getApplications();

        foreach (AppInstallerApplication app in AppInstallerHelpers.FilterByNames(apps, _requestedNames))
        {
            string? uri = app.AppInstallerUri;
            if (string.IsNullOrWhiteSpace(uri))
            {
                continue;
            }

            string target = string.IsNullOrWhiteSpace(app.Name) ? uri : app.Name!;
            InvokeUpdate(uri, target, app.Name, app.PackageFullName, app.PackageFamilyName, app.AppInstallerUri);
        }
    }

    private void ProcessUriRecord()
    {
        string[] uriValues = Uri ?? Array.Empty<string>();
        if (uriValues.Length == 0)
        {
            return;
        }

        string[] displayNames = Name ?? Array.Empty<string>();
        if (displayNames.Length > 0 &&
            displayNames.Length != 1 &&
            displayNames.Length != uriValues.Length)
        {
            ThrowTerminatingError(new ErrorRecord(
                new PSArgumentException("When -Uri specifies multiple values, -Name must be omitted, a single value, or one value per URI."),
                "InvalidUriNameMapping",
                ErrorCategory.InvalidArgument,
                Name));
        }

        for (int i = 0; i < uriValues.Length; i++)
        {
            _requestedUris.Add(uriValues[i]);
            string? displayName = displayNames.Length switch
            {
                0 => null,
                1 => displayNames[0],
                _ => displayNames[i],
            };
            _requestedUriDisplayNames.Add(displayName);
        }
    }

    private void ProcessUriUpdates()
    {
        for (int i = 0; i < _requestedUris.Count; i++)
        {
            string rawUri = _requestedUris[i];
            string? displayName = _requestedUriDisplayNames[i];
            if (!TryValidateAbsoluteUri(rawUri, out string normalizedUri))
            {
                string message = $"The Uri value '{rawUri}' must be an absolute URI using http, https, file, or UNC.";
                HandleFailure(
                    rawUri,
                    displayName,
                    packageFullName: null,
                    packageFamilyName: null,
                    appInstallerUri: rawUri,
                    new PSArgumentException(message),
                    "InvalidAppInstallerUri",
                    ErrorCategory.InvalidArgument);
                continue;
            }

            string target = string.IsNullOrWhiteSpace(displayName) ? rawUri : displayName!;
            InvokeUpdate(normalizedUri, target, displayName, packageFullName: null, packageFamilyName: null, normalizedUri);
        }
    }

    private void InvokeUpdate(
        string uri,
        string shouldProcessTarget,
        string? name,
        string? packageFullName,
        string? packageFamilyName,
        string? appInstallerUri)
    {
        if (!ShouldProcess(shouldProcessTarget, $"Add-AppxPackage -AppInstallerFile {uri}"))
        {
            return;
        }

        try
        {
            _update(uri);
        }
        catch (Exception exception)
        {
            HandleFailure(
                shouldProcessTarget,
                name,
                packageFullName,
                packageFamilyName,
                appInstallerUri,
                exception,
                "AppInstallerUpdateFailed",
                ErrorCategory.InvalidOperation);
            return;
        }

        if (PassThru)
        {
            WriteResult(new AppInstallerUpdateRequestResult(
                name,
                packageFullName,
                packageFamilyName,
                appInstallerUri,
                status: "Completed",
                requestCompleted: true,
                error: null));
        }
    }

    private void HandleFailure(
        string target,
        string? name,
        string? packageFullName,
        string? packageFamilyName,
        string? appInstallerUri,
        Exception exception,
        string errorId,
        ErrorCategory category)
    {
        WriteError(new ErrorRecord(exception, errorId, category, target));

        if (PassThru)
        {
            WriteResult(new AppInstallerUpdateRequestResult(
                name,
                packageFullName,
                packageFamilyName,
                appInstallerUri,
                status: "Failed",
                requestCompleted: false,
                error: exception.Message));
        }
    }

    private void WriteResult(AppInstallerUpdateRequestResult result)
    {
        PSObject output = PSObject.AsPSObject(result);
        output.TypeNames.Insert(0, "Shmuelie.Windows.AppInstallerUpdateRequestResult");
        WriteObject(output);
    }

    private static bool TryValidateAbsoluteUri(string value, out string normalizedUri)
    {
        normalizedUri = value;

        if (!System.Uri.TryCreate(value, UriKind.Absolute, out System.Uri? parsed) || parsed is null)
        {
            return false;
        }

        if (parsed.IsUnc ||
            parsed.Scheme.Equals(System.Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) ||
            parsed.Scheme.Equals(System.Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase) ||
            parsed.Scheme.Equals(System.Uri.UriSchemeFile, StringComparison.OrdinalIgnoreCase))
        {
            normalizedUri = parsed.AbsoluteUri;
            return true;
        }

        return false;
    }
}
