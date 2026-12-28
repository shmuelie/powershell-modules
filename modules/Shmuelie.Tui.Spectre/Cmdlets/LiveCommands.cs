using System.Collections.ObjectModel;
using System.Management.Automation;

namespace Shmuelie.Tui.Spectre;

[Cmdlet(VerbsLifecycle.Invoke, "SpectreStatus", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Invoke-SpectreStatus.html")]
public sealed class InvokeSpectreStatusCommand : PSCmdlet, IDisposable
{
    private readonly CancellationTokenSource _cts = new();

    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNullOrEmpty]
    public string Status { get; set; } = string.Empty;

    [Parameter(Mandatory = true, Position = 1)]
    [ValidateNotNull]
    public ScriptBlock ScriptBlock { get; set; } = null!;

    [Parameter]
    [ValidateSet("Default", "Dots", "Dots2", "Line", "Arc", "Star", "BouncingBar", "Clock", "Ascii")]
    public string Spinner { get; set; } = "Default";

    [Parameter]
    public string? SpinnerStyle { get; set; }

    [Parameter]
    public SwitchParameter NoAutoRefresh { get; set; }

    protected override void StopProcessing()
    {
        _cts.Cancel();
    }

    protected override void EndProcessing()
    {
        Collection<PSObject>? output = null;
        try
        {
            SpectreModuleInitializer.EnsureEngine().RunStatus(
                Status,
                Spinner,
                SpinnerStyle,
                autoRefresh: !NoAutoRefresh.IsPresent,
                _cts.Token,
                ctx => output = ScriptBlock.Invoke(ctx));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreStatusFailed", ErrorCategory.OperationStopped, Status));
            return;
        }

        if (output is not null)
        {
            WriteObject(output, enumerateCollection: true);
        }
    }

    public void Dispose() => _cts.Dispose();
}

[Cmdlet(VerbsLifecycle.Invoke, "SpectreProgress", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Invoke-SpectreProgress.html")]
public sealed class InvokeSpectreProgressCommand : PSCmdlet, IDisposable
{
    private readonly CancellationTokenSource _cts = new();

    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNull]
    public ScriptBlock ScriptBlock { get; set; } = null!;

    [Parameter]
    public SwitchParameter AutoClear { get; set; }

    [Parameter]
    public SwitchParameter HideCompleted { get; set; }

    [Parameter]
    [ValidateSet("TaskDescription", "ProgressBar", "Percentage", "RemainingTime", "ElapsedTime", "Spinner", "Downloaded", "TransferSpeed")]
    public string[]? Columns { get; set; }

    protected override void StopProcessing()
    {
        _cts.Cancel();
    }

    protected override void EndProcessing()
    {
        Collection<PSObject>? output = null;
        try
        {
            SpectreModuleInitializer.EnsureEngine().RunProgress(
                AutoClear.IsPresent,
                HideCompleted.IsPresent,
                Columns,
                _cts.Token,
                ctx => output = ScriptBlock.Invoke(ctx));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreProgressFailed", ErrorCategory.OperationStopped, null));
            return;
        }

        if (output is not null)
        {
            WriteObject(output, enumerateCollection: true);
        }
    }

    public void Dispose() => _cts.Dispose();
}

[Cmdlet(VerbsLifecycle.Invoke, "SpectreLive", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Invoke-SpectreLive.html")]
public sealed class InvokeSpectreLiveCommand : PSCmdlet, IDisposable
{
    private readonly CancellationTokenSource _cts = new();

    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNull]
    public ScriptBlock ScriptBlock { get; set; } = null!;

    [Parameter]
    public object? InitialTarget { get; set; }

    [Parameter]
    public SwitchParameter AutoClear { get; set; }

    [Parameter]
    [ValidateSet("Ellipsis", "Crop", "Visible")]
    public string Overflow { get; set; } = "Ellipsis";

    [Parameter]
    public SwitchParameter AllowMarkup { get; set; }

    protected override void StopProcessing()
    {
        _cts.Cancel();
    }

    protected override void EndProcessing()
    {
        Collection<PSObject>? output = null;
        try
        {
            SpectreModuleInitializer.EnsureEngine().RunLive(
                InitialTarget,
                AutoClear.IsPresent,
                Overflow,
                AllowMarkup.IsPresent,
                _cts.Token,
                ctx => output = ScriptBlock.Invoke(ctx));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreLiveFailed", ErrorCategory.OperationStopped, null));
            return;
        }

        if (output is not null)
        {
            WriteObject(output, enumerateCollection: true);
        }
    }

    public void Dispose() => _cts.Dispose();
}
