using System.Buffers.Binary;
using System.IO.Pipes;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace PopAllInOne;

/// All arguments are simple values, so they travel as text. `Client` is what the caller says it is: it is shown to the user and never grants anything.
public sealed record AgentRequest(string Tool, IReadOnlyDictionary<string, string> Arguments, string Client);

public sealed record AgentReply(string Text, byte[]? Image = null, string? ImageType = null, bool IsError = false);

/// The way between `popagent` and the app: a named pipe that only this user can open, and never a network port. One question for each connection.
public static class AgentPipe
{
    public const int MaxBytes = 16 * 1024 * 1024;

    /// Pipes of all users share one list of names. The home folder makes this one the user's own.
    public static string Name => "PopAllInOne-" + Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(AppPaths.Root.ToLowerInvariant())))[..16];

    internal static async Task Send<T>(Stream pipe, T message, CancellationToken cancel)
    {
        var body = JsonSerializer.SerializeToUtf8Bytes(message, Json.Compact);
        var all = new byte[4 + body.Length];
        BinaryPrimitives.WriteInt32LittleEndian(all, body.Length);
        body.CopyTo(all, 4);
        await pipe.WriteAsync(all, cancel);
        await pipe.FlushAsync(cancel);
    }

    /// Null when the other side closes the pipe or sends something else.
    internal static async Task<T?> Receive<T>(Stream pipe, CancellationToken cancel) where T : class
    {
        var head = new byte[4];
        if (await pipe.ReadAtLeastAsync(head, 4, throwOnEndOfStream: false, cancel) < 4) return null;
        var length = BinaryPrimitives.ReadInt32LittleEndian(head);
        if (length is <= 0 or > MaxBytes) return null;
        var body = new byte[length];
        if (await pipe.ReadAtLeastAsync(body, length, throwOnEndOfStream: false, cancel) < length) return null;
        try { return JsonSerializer.Deserialize<T>(body, Json.Compact); }
        catch (JsonException) { return null; }
    }

    /// Asks the app that is running. Waits until it answers, which can take as long as a person needs.
    public static async Task<AgentReply> Call(AgentRequest request, CancellationToken cancel = default)
    {
        try
        {
            using var pipe = new NamedPipeClientStream(".", Name, PipeDirection.InOut, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            await pipe.ConnectAsync(2000, cancel);
            await Send(pipe, request, cancel);
            return await Receive<AgentReply>(pipe, cancel) ?? throw new IOException();
        }
        catch (TimeoutException)
        {
            throw new PopException(L($"Cannot connect to PopAllInOne. Make sure PopAllInOne is running and 'Allow Local AI Agents to Connect' is enabled in {AgentRules.SettingsPath}.",
                $"无法连接 PopAllInOne。请确认应用正在运行，并在「{AgentRules.SettingsPath}」中开启「允许本机 AI 助手接入」。"));
        }
        // Without this the agent would send the user to a switch that is already on.
        catch (UnauthorizedAccessException)
        {
            throw new PopException(L("This command runs with other rights than PopAllInOne: inside a sandbox, or in an administrator's terminal. Request permission to run the same command outside the sandbox, in a normal terminal.",
                "当前命令与 PopAllInOne 的权限不同：可能在沙盒中，或在管理员终端中运行。请申请在沙盒外、普通终端中运行同一条命令。"));
        }
        catch (IOException)
        {
            throw new PopException(L("PopAllInOne closed the connection without a response (the app may have quit or disabled AI Agent access).", "PopAllInOne 未返回结果，可能刚刚退出或关闭了 AI 助手接入。"));
        }
    }

    /// Answers until `cancel` is set.
    public static async Task Listen(Func<AgentRequest, Task<AgentReply>> answer, CancellationToken cancel)
    {
        while (!cancel.IsCancellationRequested)
        {
            var pipe = new NamedPipeServerStream(Name, PipeDirection.InOut, NamedPipeServerStream.MaxAllowedServerInstances, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            try { await pipe.WaitForConnectionAsync(cancel); }
            catch (Exception) { await pipe.DisposeAsync(); if (cancel.IsCancellationRequested) return; continue; }
            _ = Serve(pipe);
        }

        async Task Serve(NamedPipeServerStream pipe)
        {
            await using var _ = pipe;
            try
            {
                using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
                limit.CancelAfter(TimeSpan.FromSeconds(10)); // a caller that stalls must not hold a pipe
                if (await Receive<AgentRequest>(pipe, limit.Token) is not { Tool: not null, Arguments: not null } request) return;
                var reply = await answer(request);
                await Send(pipe, reply, cancel);
                if (OperatingSystem.IsWindows()) await Task.Run(pipe.WaitForPipeDrain, cancel).WaitAsync(TimeSpan.FromSeconds(10), cancel);
            }
            catch (Exception error) when (error is IOException or OperationCanceledException or TimeoutException or ObjectDisposedException) { } // it has gone away
        }
    }
}
