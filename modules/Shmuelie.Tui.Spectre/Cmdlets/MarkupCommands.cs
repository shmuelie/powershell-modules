using System.Management.Automation;

namespace Shmuelie.Tui.Spectre;

[Cmdlet(VerbsCommunications.Write, "SpectreHost", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Write-SpectreHost.html")]
public sealed class WriteSpectreHostCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [AllowNull]
    public object? InputObject { get; set; }

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void ProcessRecord()
    {
        try
        {
            SpectreModuleInitializer.EnsureEngine().WriteHost(InputObject, AllowMarkup.IsPresent);
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreWriteHostFailed", ErrorCategory.WriteError, InputObject));
        }
    }
}

[Cmdlet(VerbsCommunications.Write, "SpectreMarkup", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Write-SpectreMarkup.html")]
public sealed class WriteSpectreMarkupCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [AllowEmptyString]
    public string Text { get; set; } = string.Empty;

    [Parameter]
    public string? Style { get; set; }

    [Parameter]
    public SwitchParameter Escape { get; set; }

    [Parameter]
    public SwitchParameter NoNewline { get; set; }

    protected override void ProcessRecord()
    {
        try
        {
            SpectreModuleInitializer.EnsureEngine().WriteMarkup(Text, Style, Escape.IsPresent, NoNewline.IsPresent);
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreWriteMarkupFailed", ErrorCategory.InvalidArgument, Text));
        }
    }
}

[Cmdlet(VerbsData.ConvertTo, "SpectreEscapedMarkup", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/ConvertTo-SpectreEscapedMarkup.html")]
[OutputType(typeof(string))]
public sealed class ConvertToSpectreEscapedMarkupCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [AllowEmptyString]
    public string Text { get; set; } = string.Empty;

    [Parameter]
    public SwitchParameter KeepAnsi { get; set; }

    protected override void ProcessRecord()
    {
        WriteObject(SpectreModuleInitializer.EnsureEngine().EscapeMarkup(Text, stripAnsi: !KeepAnsi.IsPresent));
    }
}

[Cmdlet(VerbsCommunications.Write, "SpectreException", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Write-SpectreException.html")]
public sealed class WriteSpectreExceptionCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [ValidateNotNull]
    public object InputObject { get; set; } = null!;

    [Parameter]
    [ValidateSet("Default", "ShortenPaths", "ShortenTypes", "ShortenMethods", "ShortenEverything", "ShowLinks")]
    public string Format { get; set; } = "Default";

    protected override void ProcessRecord()
    {
        object target = InputObject is PSObject pso ? pso.BaseObject : InputObject;
        Exception? ex = target switch
        {
            Exception direct => direct,
            ErrorRecord er => er.Exception,
            _ => null
        };

        if (ex is null)
        {
            WriteError(new ErrorRecord(
                new ArgumentException($"InputObject of type '{target.GetType().FullName}' is neither an Exception nor an ErrorRecord.", nameof(InputObject)),
                "InvalidExceptionInput",
                ErrorCategory.InvalidArgument,
                InputObject));
            return;
        }

        try
        {
            SpectreModuleInitializer.EnsureEngine().WriteException(ex, Format);
        }
        catch (Exception writeEx)
        {
            WriteError(new ErrorRecord(writeEx, "SpectreWriteExceptionFailed", ErrorCategory.WriteError, InputObject));
        }
    }
}

[Cmdlet(VerbsCommon.Get, "SpectreCapabilities", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Get-SpectreCapabilities.html")]
[OutputType(typeof(SpectreCapabilitiesInfo))]
public sealed class GetSpectreCapabilitiesCommand : PSCmdlet
{
    protected override void EndProcessing()
    {
        WriteObject(SpectreModuleInitializer.EnsureEngine().GetCapabilities());
    }
}
