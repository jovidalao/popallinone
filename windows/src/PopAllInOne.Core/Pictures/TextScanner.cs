using System.Buffers.Binary;
using System.Diagnostics;
using System.Text.Json;

namespace PopAllInOne;

/// Runs the text engine in a process of its own (`popagent ocr`) and ends it when nobody has asked for a while, because its models take a lot of memory.
public sealed class TextScanner : IDisposable
{
    private sealed record Answer(IReadOnlyList<OcrLine>? Lines, string? Error = null);

    public static TextScanner Shared { get; } = new();
    /// How long the process stays after the last question.
    public TimeSpan Rest { get; init; } = TimeSpan.FromSeconds(90);

    private readonly SemaphoreSlim turn = new(1);
    private readonly Timer idle;
    private Process? process;

    public TextScanner() => idle = new(_ => { if (turn.Wait(0)) try { Stop(); } finally { turn.Release(); } });

    /// Loads the models ahead of time, when the user starts to draw.
    public void Warm() => _ = Task.Run(async () =>
    {
        await turn.WaitAsync();
        try { Start(); }
        catch (PopException) { } // the next question reports it
        finally { idle.Change(Rest, Timeout.InfiniteTimeSpan); turn.Release(); }
    });

    /// The lines from top to bottom, in pixels. Away from the thread that asks: a whole screen is many megabytes for a pipe.
    public Task<IReadOnlyList<OcrLine>> Read(Pixels picture, CancellationToken cancel = default) => Task.Run(() => InTurn(picture, cancel), cancel);

    private async Task<IReadOnlyList<OcrLine>> InTurn(Pixels picture, CancellationToken cancel)
    {
        if (picture.Width < 1 || picture.Height < 1) return [];
        await turn.WaitAsync(cancel);
        try
        {
            // A process that has rested may have ended just now. A second failure is a real one.
            for (var isRetry = false; ; isRetry = true)
                try { return await Ask(picture); }
                catch (Exception error) when (error is IOException or EndOfStreamException or InvalidOperationException or JsonException)
                {
                    Stop();
                    if (isRetry) throw new PopException(L("Text recognition stopped unexpectedly. Please try again.", "文字识别意外中断，请重试"), 500, error);
                }
        }
        finally { idle.Change(Rest, Timeout.InfiniteTimeSpan); turn.Release(); }
    }

    private async Task<IReadOnlyList<OcrLine>> Ask(Pixels picture)
    {
        var (input, output) = (Start().StandardInput.BaseStream, process!.StandardOutput.BaseStream);
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(60));
        try
        {
            var head = new byte[8];
            BinaryPrimitives.WriteInt32LittleEndian(head, picture.Width);
            BinaryPrimitives.WriteInt32LittleEndian(head.AsSpan(4), picture.Height);
            await input.WriteAsync(head, limit.Token);
            await input.WriteAsync(picture.Data, limit.Token);
            await input.FlushAsync(limit.Token);
            await output.ReadExactlyAsync(head.AsMemory(0, 4), limit.Token);
            var length = BinaryPrimitives.ReadInt32LittleEndian(head);
            if (length is <= 0 or > 64 * 1024 * 1024) throw new IOException("Invalid OCR frame length.");
            var body = new byte[length];
            await output.ReadExactlyAsync(body, limit.Token);
            var answer = JsonSerializer.Deserialize<Answer>(body, Json.Compact)!;
            return answer.Lines ?? throw new PopException(L($"Text recognition failed: {answer.Error}", $"文字识别失败：{answer.Error}"), 500);
        }
        catch (OperationCanceledException)
        {
            Stop();
            throw new PopException(L("Text recognition took too long", "文字识别超时"), 408);
        }
    }

    private Process Start()
    {
        if (process is { HasExited: false }) return process;
        Stop();
        try
        {
            process = Process.Start(new ProcessStartInfo(PluginScript.Program, ["ocr"]) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true })!;
            return process;
        }
        catch (System.ComponentModel.Win32Exception error) { throw new PopException(L("The text recognition of PopAllInOne is missing or does not start. Install the app again.", "PopAllInOne 的文字识别组件缺失或无法启动，请重新安装应用"), 500, error); }
    }

    private void Stop()
    {
        if (process is null) return;
        try { if (!process.HasExited) process.Kill(); }
        catch (Exception error) when (error is InvalidOperationException or System.ComponentModel.Win32Exception) { }
        process.Dispose();
        process = null;
    }

    public void Dispose()
    {
        idle.Dispose();
        Stop();
    }

    /// The other side, for `popagent ocr`. Ends when the app closes the pipe.
    public static async Task<int> Serve(Stream input, Stream output)
    {
        TextEngine? engine = null;
        string? problem = null;
        try { engine = new(Path.Combine(AppContext.BaseDirectory, "models")); }
        catch (Exception error) when (error is Microsoft.ML.OnnxRuntime.OnnxRuntimeException or DllNotFoundException or TypeInitializationException) { problem = error.Message; }
        using var _ = engine;
        var head = new byte[8];
        while (await input.ReadAtLeastAsync(head, 8, throwOnEndOfStream: false) == 8)
        {
            var (width, height) = (BinaryPrimitives.ReadInt32LittleEndian(head), BinaryPrimitives.ReadInt32LittleEndian(head.AsSpan(4)));
            if (width is <= 0 or > 32_768 || height is <= 0 or > 32_768 || (long)width * height * 4 > 256 * 1024 * 1024) return 1;
            var picture = new Pixels(width, height);
            await input.ReadExactlyAsync(picture.Data);
            Answer answer;
            try { answer = engine is null ? new(null, problem) : new(engine.Read(picture)); }
            catch (Exception error) when (error is Microsoft.ML.OnnxRuntime.OnnxRuntimeException or InvalidDataException or AggregateException) { answer = new(null, error.Message); }
            var body = JsonSerializer.SerializeToUtf8Bytes(answer, Json.Compact);
            BinaryPrimitives.WriteInt32LittleEndian(head, body.Length);
            await output.WriteAsync(head.AsMemory(0, 4));
            await output.WriteAsync(body);
            await output.FlushAsync();
        }
        return 0;
    }
}
