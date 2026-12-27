using System.Globalization;
using System.Management.Automation;
using System.Runtime.Versioning;

namespace Shmuelie.WinRT.Cmdlets;

/// <summary>
/// Awaits one or more Windows Runtime (WinRT) asynchronous actions or operations
/// safely on the PowerShell pipeline thread.
/// </summary>
[Cmdlet(VerbsLifecycle.Wait, "WinRTAsync", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.WinRT/Wait-WinRTAsync.html")]
[SupportedOSPlatform("windows10.0.19041.0")]
public sealed class WaitWinRTAsyncCommand : WinRTCommandBase, IDisposable
{
    private readonly CancellationTokenSource _stopCts = new();
    private bool _disposed;

    /// <summary>
    /// A WinRT async object implementing <c>IAsyncAction</c>,
    /// <c>IAsyncActionWithProgress&lt;TProgress&gt;</c>,
    /// <c>IAsyncOperation&lt;TResult&gt;</c>, or
    /// <c>IAsyncOperationWithProgress&lt;TResult, TProgress&gt;</c>.
    /// </summary>
    [Parameter(Mandatory = true, Position = 0, ValueFromPipeline = true)]
    [ValidateNotNull]
    public object InputObject { get; set; } = null!;

    /// <summary>
    /// Optional positive timeout after which <c>IAsyncInfo.Cancel()</c> is
    /// invoked and a timeout error is reported.
    /// </summary>
    [Parameter]
    public TimeSpan? Timeout { get; set; }

    /// <summary>
    /// Optional external <see cref="CancellationToken"/> propagated to
    /// <c>IAsyncInfo.Cancel()</c>.
    /// </summary>
    [Parameter]
    public CancellationToken CancellationToken { get; set; }

    /// <summary>
    /// Optional activity title that enables native <c>Write-Progress</c>
    /// reporting on the pipeline thread for <c>*WithProgress</c> operations.
    /// </summary>
    [Parameter]
    [ValidateNotNullOrEmpty]
    public string? ProgressActivity { get; set; }

    /// <summary>
    /// Progress record identifier used with <see cref="ProgressActivity"/>.
    /// Defaults to <c>1</c>.
    /// </summary>
    [Parameter]
    [ValidateRange(0, int.MaxValue)]
    public int ProgressId { get; set; } = 1;

    /// <summary>
    /// Optional scriptblock invoked on the PowerShell pipeline thread whenever
    /// a <c>*WithProgress</c> operation reports progress. Receives the progress
    /// payload as <c>$args[0]</c>.
    /// </summary>
    [Parameter]
    public ScriptBlock? OnProgress { get; set; }

    /// <summary>
    /// Skips calling <c>IAsyncInfo.Close()</c> after the operation completes or
    /// terminates.
    /// </summary>
    [Parameter]
    public SwitchParameter NoClose { get; set; }

    /// <inheritdoc/>
    protected override void BeginProcessing()
    {
        EnsureSupportedWindows();

        if (Timeout.HasValue && Timeout.Value <= TimeSpan.Zero)
        {
            ThrowTerminatingError(new ErrorRecord(
                new ArgumentOutOfRangeException(nameof(Timeout), Timeout.Value, "Timeout must be a positive TimeSpan."),
                "InvalidTimeout",
                ErrorCategory.InvalidArgument,
                Timeout.Value));
        }
    }

    /// <inheritdoc/>
    protected override void StopProcessing()
    {
        try
        {
            _stopCts.Cancel();
        }
        catch (ObjectDisposedException)
        {
        }
    }

    /// <inheritdoc/>
    protected override void ProcessRecord()
    {
        using CancellationTokenSource linkedCts = CancellationToken.CanBeCanceled
            ? CancellationTokenSource.CreateLinkedTokenSource(_stopCts.Token, CancellationToken)
            : CancellationTokenSource.CreateLinkedTokenSource(_stopCts.Token);

        bool hasProgressReporting = !string.IsNullOrEmpty(ProgressActivity) || OnProgress is not null;
        bool wroteProgress = false;

        Action<object?>? progressHandler = hasProgressReporting
            ? progressValue =>
            {
                if (!string.IsNullOrEmpty(ProgressActivity))
                {
                    ProgressRecord record = BuildProgressRecord(ProgressId, ProgressActivity, progressValue);
                    WriteProgress(record);
                    wroteProgress = true;
                }

                if (OnProgress is not null)
                {
                    _ = OnProgress.InvokeReturnAsIs(progressValue);
                }
            }
            : null;

        try
        {
            WinRTWaitOutcome outcome = WinRTAsyncBridge.WaitSynchronously(
                InputObject,
                progressHandler,
                linkedCts.Token,
                Timeout,
                closeOnCompletion: !NoClose.IsPresent);

            if (outcome.HasResult)
            {
                WriteObject(outcome.Result);
            }
        }
        catch (Exception ex)
        {
            WriteError(WinRTAsyncBridge.CreateErrorRecord(ex, InputObject));
        }
        finally
        {
            if (wroteProgress && !string.IsNullOrEmpty(ProgressActivity))
            {
                var completed = new ProgressRecord(ProgressId, ProgressActivity, "Completed")
                {
                    RecordType = ProgressRecordType.Completed
                };
                WriteProgress(completed);
            }
        }
    }

    /// <inheritdoc/>
    protected override void EndProcessing()
    {
        Dispose();
    }

    /// <inheritdoc/>
    public void Dispose()
    {
        if (!_disposed)
        {
            _disposed = true;
            _stopCts.Dispose();
        }
    }

    private static ProgressRecord BuildProgressRecord(int activityId, string activity, object? progressValue)
    {
        string status = progressValue is null
            ? "In progress"
            : Convert.ToString(progressValue, CultureInfo.CurrentCulture) ?? "In progress";

        var record = new ProgressRecord(activityId, activity, string.IsNullOrWhiteSpace(status) ? "In progress" : status);
        if (TryExtractPercent(progressValue, out int percent))
        {
            record.PercentComplete = percent;
        }

        return record;
    }

    private static bool TryExtractPercent(object? value, out int percent)
    {
        percent = -1;
        if (value is null)
        {
            return false;
        }

        double numeric;
        switch (value)
        {
            case byte b:
                numeric = b;
                break;
            case sbyte sb:
                numeric = sb;
                break;
            case short s:
                numeric = s;
                break;
            case ushort us:
                numeric = us;
                break;
            case int i:
                numeric = i;
                break;
            case uint ui:
                numeric = ui;
                break;
            case long l:
                numeric = l;
                break;
            case ulong ul:
                numeric = ul;
                break;
            case float f:
                numeric = f;
                break;
            case double d:
                numeric = d;
                break;
            case decimal dec:
                numeric = (double)dec;
                break;
            default:
                return false;
        }

        if (double.IsNaN(numeric) || double.IsInfinity(numeric) || numeric < 0 || numeric > 100)
        {
            return false;
        }

        percent = (int)Math.Round(numeric, MidpointRounding.AwayFromZero);
        return true;
    }
}
