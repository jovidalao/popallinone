using System.IO.Pipes;
using System.Text.Json;
using Windows.Win32;

namespace PopAllInOne.App;

/// The app runs once for each user. A second start hands over what it was asked to open, and ends.
internal sealed class OneInstance : IDisposable
{
    private readonly Mutex mutex;
    private readonly CancellationTokenSource end = new();
    private static string Name => AgentPipe.Name + "-open";

    private OneInstance(Mutex mutex) => this.mutex = mutex;

    /// Null: another one is running, and has been told.
    public static OneInstance? Claim(string[] asked)
    {
        var mutex = new Mutex(true, @"Local\" + Name, out var isFirst);
        if (isFirst) return new(mutex);
        mutex.Dispose();
        try
        {
            using var pipe = new NamedPipeClientStream(".", Name, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            pipe.Connect(3000);
            PInvoke.AllowSetForegroundWindow(unchecked((uint)-1)); // the user started this one, so the other may come to the front
            JsonSerializer.Serialize(pipe, asked);
        }
        catch (Exception e) when (e is IOException or TimeoutException or UnauthorizedAccessException) { Trace.Note(e); }
        return null;
    }

    /// `open` is called on any thread with what a later start was asked to open. Nothing at all: the user wants to see the app.
    public async void Listen(Action<string[]> open)
    {
        while (!end.IsCancellationRequested)
        {
            try
            {
                await using var pipe = new NamedPipeServerStream(Name, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync(end.Token);
                using var patience = CancellationTokenSource.CreateLinkedTokenSource(end.Token);
                patience.CancelAfter(3000);
                // Even a quoted Windows command line cannot exceed 32,767 UTF-16 units.
                using var bytes = new MemoryStream();
                var buffer = new byte[8192];
                int n;
                while ((n = await pipe.ReadAsync(buffer, patience.Token)) > 0)
                {
                    if (bytes.Length + n > 256 * 1024) throw new InvalidDataException();
                    bytes.Write(buffer, 0, n);
                }
                if (JsonSerializer.Deserialize<string[]>(bytes.GetBuffer().AsSpan(0, (int)bytes.Length)) is { Length: <= 100 } asked) open(asked);
            }
            catch (OperationCanceledException) { }
            catch (Exception e) when (e is IOException or InvalidDataException or JsonException) { }
        }
    }

    public void Dispose()
    {
        end.Cancel();
        mutex.Dispose();
    }
}
