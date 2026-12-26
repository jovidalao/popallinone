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
            owner.Requests.Add((request, request.Content is null ? "" : await request.Content.ReadAsStringAsync(cancel)));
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
