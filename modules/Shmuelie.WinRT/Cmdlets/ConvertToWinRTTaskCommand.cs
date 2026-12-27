using System.Management.Automation;
using System.Reflection;
using System.Runtime.Versioning;

namespace Shmuelie.WinRT.Cmdlets;

/// <summary>
/// Converts a Windows Runtime (WinRT) asynchronous action or operation into a
/// standard .NET <see cref="Task"/> or <see cref="Task{TResult}"/>.
/// </summary>
[Cmdlet(VerbsData.ConvertTo, "WinRTTask", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.WinRT/ConvertTo-WinRTTask.html")]
[OutputType(typeof(Task))]
[SupportedOSPlatform("windows10.0.19041.0")]
public sealed class ConvertToWinRTTaskCommand : WinRTCommandBase
{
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
    /// Optional <see cref="CancellationToken"/> propagated to
    /// <c>IAsyncInfo.Cancel()</c>.
    /// </summary>
    [Parameter]
    public CancellationToken CancellationToken { get; set; }

    /// <summary>
    /// Optional <see cref="IProgress{T}"/> instance forwarded progress updates
    /// from <c>*WithProgress</c> operations.
    /// </summary>
    [Parameter]
    public object? Progress { get; set; }

    /// <summary>
    /// Skips calling <c>IAsyncInfo.Close()</c> after the underlying WinRT
    /// operation completes or terminates.
    /// </summary>
    [Parameter]
    public SwitchParameter NoClose { get; set; }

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
            Action<object?>? progressCallback = BuildProgressForwarder(Progress);
            Task task = WinRTAsyncBridge.ConvertToTask(
                InputObject,
                progressCallback,
                CancellationToken,
                closeOnCompletion: !NoClose.IsPresent);

            WriteObject(task);
        }
        catch (Exception ex)
        {
            WriteError(WinRTAsyncBridge.CreateErrorRecord(ex, InputObject));
        }
    }

    private static Action<object?>? BuildProgressForwarder(object? progressTarget)
    {
        if (progressTarget is null)
        {
            return null;
        }

        object unwrapped = WinRTAsyncBridge.UnwrapInput(progressTarget);
        Type? progressInterface = unwrapped.GetType().GetInterfaces()
            .FirstOrDefault(i => i.IsGenericType && i.GetGenericTypeDefinition() == typeof(IProgress<>));

        if (progressInterface is null)
        {
            throw new ArgumentException(
                $"Progress object of type '{unwrapped.GetType().FullName}' does not implement System.IProgress<T>.",
                nameof(Progress));
        }

        MethodInfo reportMethod = progressInterface.GetMethod("Report", BindingFlags.Public | BindingFlags.Instance)!;
        return value => reportMethod.Invoke(unwrapped, new[] { value });
    }
}
