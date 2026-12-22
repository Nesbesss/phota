using System;
using System.Threading.Tasks;
using Windows.Foundation;
using Windows.Storage.Streams;

namespace Nassimdive
{
    // The .NET Framework extension methods depend on the SDK's combined
    // Windows.winmd. Use the WinRT interfaces shipped with Windows directly.
    internal static class WinRt
    {
        internal static IBuffer Buffer(byte[] bytes)
        {
            using (var writer = new DataWriter())
            {
                writer.WriteBytes(bytes);
                return writer.DetachBuffer();
            }
        }

        static void Complete<T>(TaskCompletionSource<T> source, Func<T> result)
        {
            try { source.SetResult(result()); }
            catch (OperationCanceledException) { source.SetCanceled(); }
            catch (Exception ex) { source.SetException(ex); }
        }

        internal static Task<T> TaskFor<T>(this IAsyncOperation<T> operation)
        {
            var source = new TaskCompletionSource<T>();
            operation.Completed = (op, status) => Complete(source, op.GetResults);
            return source.Task;
        }

        internal static Task<T> TaskFor<T, P>(this IAsyncOperationWithProgress<T, P> operation)
        {
            var source = new TaskCompletionSource<T>();
            operation.Completed = (op, status) => Complete(source, op.GetResults);
            return source.Task;
        }
    }
}
