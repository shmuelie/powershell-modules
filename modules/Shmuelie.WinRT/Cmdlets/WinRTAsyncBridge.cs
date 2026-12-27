using System.Collections.Concurrent;
using System.Management.Automation;
using System.Reflection;
using System.Runtime.ExceptionServices;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using Windows.Foundation;

namespace Shmuelie.WinRT.Cmdlets;

internal enum WinRTAsyncKind
{
    Action,
    ActionWithProgress,
    Operation,
    OperationWithProgress
}

internal sealed record WinRTAsyncDescriptor(
    WinRTAsyncKind Kind,
    Type InterfaceType,
    Type? ResultType,
    Type? ProgressType);

internal readonly struct WinRTWaitOutcome
{
    public WinRTWaitOutcome(bool hasResult, object? result)
    {
        HasResult = hasResult;
        Result = result;
    }

    public bool HasResult { get; }
    public object? Result { get; }
}

[SupportedOSPlatform("windows10.0.19041.0")]
internal static class WinRTAsyncBridge
{
    private delegate Task TaskFactoryDelegate(
        object asyncObject,
        Action<object?>? onProgress,
        CancellationToken cancellationToken,
        bool closeOnCompletion);

    private static readonly ConcurrentDictionary<Type, WinRTAsyncDescriptor?> s_descriptorCache = new();
    private static readonly ConcurrentDictionary<Type, TaskFactoryDelegate> s_taskFactoryCache = new();

    public static object UnwrapInput(object input)
    {
        return input is PSObject psObject ? psObject.BaseObject : input;
    }

    public static bool TryDescribe(object? candidate, out WinRTAsyncDescriptor? descriptor)
    {
        descriptor = null;
        if (candidate is null)
        {
            return false;
        }

        object unwrapped = UnwrapInput(candidate);
        descriptor = s_descriptorCache.GetOrAdd(unwrapped.GetType(), ResolveDescriptor);
        return descriptor is not null;
    }

    private static WinRTAsyncDescriptor? ResolveDescriptor(Type runtimeType)
    {
        Type[] interfaces = runtimeType.GetInterfaces();

        // Check most-specific WinRT async interfaces first.
        foreach (Type iface in interfaces)
        {
            if (iface.IsGenericType && iface.GetGenericTypeDefinition() == typeof(IAsyncOperationWithProgress<,>))
            {
                Type[] args = iface.GetGenericArguments();
                return new WinRTAsyncDescriptor(WinRTAsyncKind.OperationWithProgress, iface, args[0], args[1]);
            }
        }

        foreach (Type iface in interfaces)
        {
            if (iface.IsGenericType && iface.GetGenericTypeDefinition() == typeof(IAsyncOperation<>))
            {
                Type[] args = iface.GetGenericArguments();
                return new WinRTAsyncDescriptor(WinRTAsyncKind.Operation, iface, args[0], null);
            }
        }

        foreach (Type iface in interfaces)
        {
            if (iface.IsGenericType && iface.GetGenericTypeDefinition() == typeof(IAsyncActionWithProgress<>))
            {
                Type[] args = iface.GetGenericArguments();
                return new WinRTAsyncDescriptor(WinRTAsyncKind.ActionWithProgress, iface, null, args[0]);
            }
        }

        if (typeof(IAsyncAction).IsAssignableFrom(runtimeType))
        {
            return new WinRTAsyncDescriptor(WinRTAsyncKind.Action, typeof(IAsyncAction), null, null);
        }

        return null;
    }

    public static Task ConvertToTask(
        object input,
        Action<object?>? onProgress,
        CancellationToken cancellationToken,
        bool closeOnCompletion)
    {
        object unwrapped = UnwrapInput(input);
        if (!TryDescribe(unwrapped, out WinRTAsyncDescriptor? descriptor) || descriptor is null)
        {
            throw new ArgumentException(
                $"Object of type '{unwrapped.GetType().FullName}' does not implement a supported WinRT async interface (IAsyncAction, IAsyncActionWithProgress<T>, IAsyncOperation<T>, or IAsyncOperationWithProgress<T, U>).",
                nameof(input));
        }

        TaskFactoryDelegate factory = s_taskFactoryCache.GetOrAdd(
            descriptor.InterfaceType,
            _ => BuildTaskFactory(descriptor));

        return factory(unwrapped, onProgress, cancellationToken, closeOnCompletion);
    }

    public static WinRTWaitOutcome WaitSynchronously(
        object input,
        Action<object?>? pipelineThreadProgressCallback,
        CancellationToken cancellationToken,
        TimeSpan? timeout,
        bool closeOnCompletion)
    {
        object unwrapped = UnwrapInput(input);
        if (!TryDescribe(unwrapped, out WinRTAsyncDescriptor? descriptor) || descriptor is null)
        {
            throw new ArgumentException(
                $"Object of type '{unwrapped.GetType().FullName}' does not implement a supported WinRT async interface (IAsyncAction, IAsyncActionWithProgress<T>, IAsyncOperation<T>, or IAsyncOperationWithProgress<T, U>).",
                nameof(input));
        }

        using CancellationTokenSource? timeoutCts = timeout.HasValue ? new CancellationTokenSource(timeout.Value) : null;
        using CancellationTokenSource linkedCts = timeoutCts is not null
            ? CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, timeoutCts.Token)
            : CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);

        ConcurrentQueue<object?>? progressQueue = pipelineThreadProgressCallback is not null
            ? new ConcurrentQueue<object?>()
            : null;
        using var signal = new ManualResetEventSlim(false);

        Action<object?>? enqueueProgress = progressQueue is not null
            ? progress =>
            {
                progressQueue.Enqueue(progress);
                try
                {
                    signal.Set();
                }
                catch (ObjectDisposedException)
                {
                }
            }
            : null;

        Task task = ConvertToTask(unwrapped, enqueueProgress, linkedCts.Token, closeOnCompletion);
        _ = task.ContinueWith(
            _ =>
            {
                try
                {
                    signal.Set();
                }
                catch (ObjectDisposedException)
                {
                }
            },
            CancellationToken.None,
            TaskContinuationOptions.ExecuteSynchronously,
            TaskScheduler.Default);

        Exception? progressCallbackError = null;
        while (!task.IsCompleted)
        {
            DrainProgressQueue(progressQueue, pipelineThreadProgressCallback, ref progressCallbackError);
            if (progressCallbackError is not null)
            {
                TryCancelAsyncInfo(unwrapped);
                break;
            }

            if (!task.IsCompleted)
            {
                signal.Reset();
                if (!task.IsCompleted && (progressQueue is null || progressQueue.IsEmpty))
                {
                    signal.Wait();
                }
            }
        }

        DrainProgressQueue(progressQueue, pipelineThreadProgressCallback, ref progressCallbackError);
        if (progressCallbackError is not null)
        {
            ExceptionDispatchInfo.Capture(progressCallbackError).Throw();
        }

        try
        {
            task.GetAwaiter().GetResult();
        }
        catch (OperationCanceledException) when (timeoutCts is not null && timeoutCts.IsCancellationRequested && !cancellationToken.IsCancellationRequested)
        {
            throw new TimeoutException($"The WinRT async operation did not complete within {timeout!.Value}.");
        }
        catch (Exception ex)
        {
            Exception unwrappedEx = UnwrapException(ex);
            ExceptionDispatchInfo.Capture(unwrappedEx).Throw();
        }

        if (descriptor.ResultType is null)
        {
            return new WinRTWaitOutcome(hasResult: false, result: null);
        }

        PropertyInfo? resultProp = task.GetType().GetProperty("Result", BindingFlags.Public | BindingFlags.Instance);
        object? value = resultProp?.GetValue(task);
        return new WinRTWaitOutcome(hasResult: true, result: value);
    }

    private static void DrainProgressQueue(
        ConcurrentQueue<object?>? queue,
        Action<object?>? callback,
        ref Exception? capturedError)
    {
        if (queue is null || callback is null || capturedError is not null)
        {
            return;
        }

        while (queue.TryDequeue(out object? item))
        {
            try
            {
                callback(item);
            }
            catch (Exception ex)
            {
                capturedError = UnwrapException(ex);
                return;
            }
        }
    }

    public static Exception UnwrapException(Exception ex)
    {
        Exception current = ex;
        while (true)
        {
            if (current is AggregateException agg)
            {
                AggregateException flattened = agg.Flatten();
                if (flattened.InnerExceptions.Count == 1)
                {
                    current = flattened.InnerExceptions[0];
                    continue;
                }
            }
            else if (current is TargetInvocationException tie && tie.InnerException is not null)
            {
                current = tie.InnerException;
                continue;
            }

            return current;
        }
    }

    public static ErrorRecord CreateErrorRecord(Exception exception, object? targetObject)
    {
        Exception unwrapped = UnwrapException(exception);
        if (unwrapped is TimeoutException)
        {
            return new ErrorRecord(unwrapped, "WinRTAsyncTimeout", ErrorCategory.OperationTimeout, targetObject);
        }

        if (unwrapped is OperationCanceledException)
        {
            return new ErrorRecord(unwrapped, "WinRTAsyncCanceled", ErrorCategory.OperationStopped, targetObject);
        }

        if (unwrapped is COMException comEx)
        {
            string hresultHex = $"0x{unchecked((uint)comEx.HResult):X8}";
            var record = new ErrorRecord(comEx, $"WinRTAsyncCOMError_{hresultHex}", ErrorCategory.NotSpecified, targetObject);
            record.ErrorDetails = new ErrorDetails($"WinRT async operation failed with HRESULT {hresultHex}: {comEx.Message}");
            return record;
        }

        if (unwrapped is ArgumentException)
        {
            return new ErrorRecord(unwrapped, "WinRTAsyncInvalidArgument", ErrorCategory.InvalidArgument, targetObject);
        }

        return new ErrorRecord(unwrapped, "WinRTAsyncFailed", ErrorCategory.NotSpecified, targetObject);
    }

    private static TaskFactoryDelegate BuildTaskFactory(WinRTAsyncDescriptor descriptor)
    {
        switch (descriptor.Kind)
        {
            case WinRTAsyncKind.Action:
                return (obj, _, ct, close) => BridgeAction((IAsyncAction)obj, ct, close);

            case WinRTAsyncKind.ActionWithProgress:
            {
                MethodInfo method = typeof(WinRTAsyncBridge)
                    .GetMethod(nameof(BridgeActionWithProgress), BindingFlags.NonPublic | BindingFlags.Static)!
                    .MakeGenericMethod(descriptor.ProgressType!);
                return (obj, progress, ct, close) => (Task)method.Invoke(null, new object?[] { obj, progress, ct, close })!;
            }

            case WinRTAsyncKind.Operation:
            {
                MethodInfo method = typeof(WinRTAsyncBridge)
                    .GetMethod(nameof(BridgeOperation), BindingFlags.NonPublic | BindingFlags.Static)!
                    .MakeGenericMethod(descriptor.ResultType!);
                return (obj, _, ct, close) => (Task)method.Invoke(null, new object?[] { obj, ct, close })!;
            }

            case WinRTAsyncKind.OperationWithProgress:
            {
                MethodInfo method = typeof(WinRTAsyncBridge)
                    .GetMethod(nameof(BridgeOperationWithProgress), BindingFlags.NonPublic | BindingFlags.Static)!
                    .MakeGenericMethod(descriptor.ResultType!, descriptor.ProgressType!);
                return (obj, progress, ct, close) => (Task)method.Invoke(null, new object?[] { obj, progress, ct, close })!;
            }

            default:
                throw new NotSupportedException($"Unsupported WinRT async kind '{descriptor.Kind}'.");
        }
    }

    private static Task BridgeAction(IAsyncAction action, CancellationToken cancellationToken, bool closeOnCompletion)
    {
        var tcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        CancellationTokenRegistration registration = default;

        void Complete(IAsyncAction info, AsyncStatus status)
        {
            registration.Dispose();
            try
            {
                switch (status)
                {
                    case AsyncStatus.Completed:
                        info.GetResults();
                        tcs.TrySetResult();
                        break;
                    case AsyncStatus.Canceled:
                        tcs.TrySetCanceled(cancellationToken.IsCancellationRequested ? cancellationToken : CancellationToken.None);
                        break;
                    case AsyncStatus.Error:
                        tcs.TrySetException(ExtractAsyncError(info));
                        break;
                    default:
                        tcs.TrySetException(new InvalidOperationException($"Unexpected WinRT AsyncStatus '{status}'."));
                        break;
                }
            }
            catch (Exception ex)
            {
                tcs.TrySetException(UnwrapException(ex));
            }
            finally
            {
                if (closeOnCompletion)
                {
                    TryCloseAsyncInfo(info);
                }
            }
        }

        if (cancellationToken.IsCancellationRequested)
        {
            TryCancelAsyncInfo(action);
            if (closeOnCompletion)
            {
                TryCloseAsyncInfo(action);
            }
            tcs.TrySetCanceled(cancellationToken);
            return tcs.Task;
        }

        if (cancellationToken.CanBeCanceled)
        {
            registration = cancellationToken.Register(() =>
            {
                TryCancelAsyncInfo(action);
                if (tcs.TrySetCanceled(cancellationToken) && closeOnCompletion)
                {
                    TryCloseAsyncInfo(action);
                }
            });
        }

        if (action.Status != AsyncStatus.Started)
        {
            Complete(action, action.Status);
            return tcs.Task;
        }

        action.Completed = Complete;
        return tcs.Task;
    }

    private static Task BridgeActionWithProgress<TProgress>(
        IAsyncActionWithProgress<TProgress> action,
        Action<object?>? onProgress,
        CancellationToken cancellationToken,
        bool closeOnCompletion)
    {
        var tcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        CancellationTokenRegistration registration = default;

        if (onProgress is not null)
        {
            action.Progress = (_, progressInfo) => onProgress(progressInfo);
        }

        void Complete(IAsyncActionWithProgress<TProgress> info, AsyncStatus status)
        {
            registration.Dispose();
            try
            {
                switch (status)
                {
                    case AsyncStatus.Completed:
                        info.GetResults();
                        tcs.TrySetResult();
                        break;
                    case AsyncStatus.Canceled:
                        tcs.TrySetCanceled(cancellationToken.IsCancellationRequested ? cancellationToken : CancellationToken.None);
                        break;
                    case AsyncStatus.Error:
                        tcs.TrySetException(ExtractAsyncError(info));
                        break;
                    default:
                        tcs.TrySetException(new InvalidOperationException($"Unexpected WinRT AsyncStatus '{status}'."));
                        break;
                }
            }
            catch (Exception ex)
            {
                tcs.TrySetException(UnwrapException(ex));
            }
            finally
            {
                if (closeOnCompletion)
                {
                    TryCloseAsyncInfo(info);
                }
            }
        }

        if (cancellationToken.IsCancellationRequested)
        {
            TryCancelAsyncInfo(action);
            if (closeOnCompletion)
            {
                TryCloseAsyncInfo(action);
            }
            tcs.TrySetCanceled(cancellationToken);
            return tcs.Task;
        }

        if (cancellationToken.CanBeCanceled)
        {
            registration = cancellationToken.Register(() =>
            {
                TryCancelAsyncInfo(action);
                if (tcs.TrySetCanceled(cancellationToken) && closeOnCompletion)
                {
                    TryCloseAsyncInfo(action);
                }
            });
        }

        if (action.Status != AsyncStatus.Started)
        {
            Complete(action, action.Status);
            return tcs.Task;
        }

        action.Completed = Complete;
        return tcs.Task;
    }

    private static Task<TResult> BridgeOperation<TResult>(
        IAsyncOperation<TResult> operation,
        CancellationToken cancellationToken,
        bool closeOnCompletion)
    {
        var tcs = new TaskCompletionSource<TResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        CancellationTokenRegistration registration = default;

        void Complete(IAsyncOperation<TResult> info, AsyncStatus status)
        {
            registration.Dispose();
            try
            {
                switch (status)
                {
                    case AsyncStatus.Completed:
                        tcs.TrySetResult(info.GetResults());
                        break;
                    case AsyncStatus.Canceled:
                        tcs.TrySetCanceled(cancellationToken.IsCancellationRequested ? cancellationToken : CancellationToken.None);
                        break;
                    case AsyncStatus.Error:
                        tcs.TrySetException(ExtractAsyncError(info));
                        break;
                    default:
                        tcs.TrySetException(new InvalidOperationException($"Unexpected WinRT AsyncStatus '{status}'."));
                        break;
                }
            }
            catch (Exception ex)
            {
                tcs.TrySetException(UnwrapException(ex));
            }
            finally
            {
                if (closeOnCompletion)
                {
                    TryCloseAsyncInfo(info);
                }
            }
        }

        if (cancellationToken.IsCancellationRequested)
        {
            TryCancelAsyncInfo(operation);
            if (closeOnCompletion)
            {
                TryCloseAsyncInfo(operation);
            }
            tcs.TrySetCanceled(cancellationToken);
            return tcs.Task;
        }

        if (cancellationToken.CanBeCanceled)
        {
            registration = cancellationToken.Register(() =>
            {
                TryCancelAsyncInfo(operation);
                if (tcs.TrySetCanceled(cancellationToken) && closeOnCompletion)
                {
                    TryCloseAsyncInfo(operation);
                }
            });
        }

        if (operation.Status != AsyncStatus.Started)
        {
            Complete(operation, operation.Status);
            return tcs.Task;
        }

        operation.Completed = Complete;
        return tcs.Task;
    }

    private static Task<TResult> BridgeOperationWithProgress<TResult, TProgress>(
        IAsyncOperationWithProgress<TResult, TProgress> operation,
        Action<object?>? onProgress,
        CancellationToken cancellationToken,
        bool closeOnCompletion)
    {
        var tcs = new TaskCompletionSource<TResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        CancellationTokenRegistration registration = default;

        if (onProgress is not null)
        {
            operation.Progress = (_, progressInfo) => onProgress(progressInfo);
        }

        void Complete(IAsyncOperationWithProgress<TResult, TProgress> info, AsyncStatus status)
        {
            registration.Dispose();
            try
            {
                switch (status)
                {
                    case AsyncStatus.Completed:
                        tcs.TrySetResult(info.GetResults());
                        break;
                    case AsyncStatus.Canceled:
                        tcs.TrySetCanceled(cancellationToken.IsCancellationRequested ? cancellationToken : CancellationToken.None);
                        break;
                    case AsyncStatus.Error:
                        tcs.TrySetException(ExtractAsyncError(info));
                        break;
                    default:
                        tcs.TrySetException(new InvalidOperationException($"Unexpected WinRT AsyncStatus '{status}'."));
                        break;
                }
            }
            catch (Exception ex)
            {
                tcs.TrySetException(UnwrapException(ex));
            }
            finally
            {
                if (closeOnCompletion)
                {
                    TryCloseAsyncInfo(info);
                }
            }
        }

        if (cancellationToken.IsCancellationRequested)
        {
            TryCancelAsyncInfo(operation);
            if (closeOnCompletion)
            {
                TryCloseAsyncInfo(operation);
            }
            tcs.TrySetCanceled(cancellationToken);
            return tcs.Task;
        }

        if (cancellationToken.CanBeCanceled)
        {
            registration = cancellationToken.Register(() =>
            {
                TryCancelAsyncInfo(operation);
                if (tcs.TrySetCanceled(cancellationToken) && closeOnCompletion)
                {
                    TryCloseAsyncInfo(operation);
                }
            });
        }

        if (operation.Status != AsyncStatus.Started)
        {
            Complete(operation, operation.Status);
            return tcs.Task;
        }

        operation.Completed = Complete;
        return tcs.Task;
    }

    private static Exception ExtractAsyncError(IAsyncInfo info)
    {
        Exception? error = info.ErrorCode;
        if (error is not null)
        {
            return UnwrapException(error);
        }

        return new COMException("The WinRT async operation faulted without reporting an ErrorCode.", unchecked((int)0x80004005));
    }

    private static void TryCancelAsyncInfo(object candidate)
    {
        if (candidate is IAsyncInfo info)
        {
            try
            {
                info.Cancel();
            }
            catch
            {
                // Best-effort cancellation; underlying operation may already be terminal.
            }
        }
    }

    private static void TryCloseAsyncInfo(IAsyncInfo info)
    {
        try
        {
            info.Close();
        }
        catch
        {
            // Best-effort cleanup; ignore already-closed or unsupported Close() implementations.
        }
    }
}
