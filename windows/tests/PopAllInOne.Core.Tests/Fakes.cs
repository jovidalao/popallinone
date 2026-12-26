using System.Runtime.CompilerServices;
using System.Net;
using System.Text;

// The settings folder, the store of keys and the network are shared by all tests.
[assembly: Xunit.v3.Parallelization(Mode = Xunit.Sdk.ParallelMode.None)]

namespace PopAllInOne.Tests;

/// A temporary home for one test: files, keys and a network that only answers what the test says.
public sealed class Sandbox : IDisposable
{
    private sealed class Handler(Sandbox owner) : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            var body = request.Content is null ? "" : await request.Content.ReadAsStringAsync(cancel);
            lock (owner.Requests) owner.Requests.Add((request, body)); // several engines are asked at the same time
            return owner.Answer(request);
        }
    }

    private readonly HttpClient client = Http.Client;
    private readonly ISecretVault vault = Secrets.Vault;
    private readonly string root = AppPaths.Root;

    public string Home { get; } = Directory.CreateTempSubdirectory("PopTest").FullName;
    public List<(HttpRequestMessage Message, string Body)> Requests { get; } = [];
    public Func<HttpRequestMessage, HttpResponseMessage> Answer { get; set; } = _ => new(HttpStatusCode.NotFound);
    public Settings Settings { get; } = new();

    public Sandbox()
    {
        Http.Client = new(new Handler(this));
        Secrets.Vault = new MemoryVault();
        AppPaths.Root = Home;
    }

    public void Reply(string body, HttpStatusCode status = HttpStatusCode.OK) => Answer = _ => new(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") };

    /// An answer that comes in pieces, as AI services send it.
    public void Events(params string[] data) => Reply(string.Concat(data.Select(d => $"data: {d}\n\n")));

    public string Header(string name) => Requests[^1].Message.Headers.TryGetValues(name, out var values) ? string.Join(",", values) : "";
    public string Address => Requests[^1].Message.RequestUri!.ToString();
    public string Body => Requests[^1].Body;

    /// A program that prints its arguments, or runs `script` in the shell of this system.
    public string Program(string name, string sh, string cmd)
    {
        var path = Path.Combine(Home, OperatingSystem.IsWindows() ? name + ".cmd" : name);
        File.WriteAllText(path, OperatingSystem.IsWindows() ? "@echo off\r\n" + cmd.ReplaceLineEndings("\r\n") + "\r\n" : "#!/bin/sh\n" + sh + "\n");
        if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(path, (UnixFileMode)0b111_101_101);
        return path;
    }

    public void Dispose()
    {
        Http.Client = client;
        Secrets.Vault = vault;
        AppPaths.Root = root;
        try { Directory.Delete(Home, true); } catch (IOException) { }
    }
}

public static class Check
{
    public static void In(AppLanguage language, Action body) => WithLanguage(language, () => { body(); return 0; });

    public static async Task<PopException> Fails(Func<Task> body, int? code = null)
    {
        var error = await Assert.ThrowsAsync<PopException>(body);
        if (code is not null) Assert.Equal(code, error.Code);
        return error;
    }

    public static async Task<List<string>> All(IAsyncEnumerable<string> source)
    {
        var all = new List<string>();
        await foreach (var item in source) all.Add(item);
        return all;
    }
}

/// Runs a test on one thread, as the interface does: what follows an `await` comes back to it.
public static class Pump
{
    private sealed class Loop : SynchronizationContext
    {
        public System.Collections.Concurrent.BlockingCollection<(SendOrPostCallback, object?)> Work { get; } = [];
        public override void Post(SendOrPostCallback action, object? state) { try { Work.Add((action, state)); } catch (InvalidOperationException) { } } // the test is over
    }

    public static void Run(Func<Task> test)
    {
        var (before, loop) = (SynchronizationContext.Current, new Loop());
        SynchronizationContext.SetSynchronizationContext(loop);
        try
        {
            var all = test();
            all.ContinueWith(_ => loop.Work.CompleteAdding(), TaskScheduler.Default);
            foreach (var (action, state) in loop.Work.GetConsumingEnumerable()) action(state);
            all.GetAwaiter().GetResult();
        }
        finally { SynchronizationContext.SetSynchronizationContext(before); }
    }

    public static async Task Until(Func<bool> isDone, string what, int seconds = 15)
    {
        for (var i = 0; i < seconds * 100 && !isDone(); i++) await Task.Delay(10);
        Assert.True(isDone(), what);
    }
}

/// Files of the repository that tests use.
internal static class Repository
{
    public static string Root([CallerFilePath] string file = "") => Environment.GetEnvironmentVariable("PAIO_TEST_ROOT") ?? Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!, "..", "..", ".."));

    /// The real judge of plugins, or the test is skipped where it was not built yet.
    public static void UsePaio()
    {
        var path = Environment.GetEnvironmentVariable("PAIO") ?? Path.Combine(Root(), OperatingSystem.IsWindows() ? @"windows\artifacts\paio\paio.exe" : "macos/.build/debug/paio");
        Assert.SkipWhen(!File.Exists(path) && Environment.GetEnvironmentVariable("CI") is null, "paio is not built");
        // Beside the test, as beside the app, so that `popagent` finds it too.
        PluginReader.Program = Path.Combine(AppContext.BaseDirectory, Path.GetFileName(path));
        if (new FileInfo(PluginReader.Program) is not { Exists: true } copy || copy.Length != new FileInfo(path).Length) File.Copy(path, PluginReader.Program, true);
    }
}
