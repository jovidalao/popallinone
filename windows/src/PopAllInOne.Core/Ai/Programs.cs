using System.Diagnostics;
using System.Text;

namespace PopAllInOne;

public static class CommandLine
{
    /// Splits on spaces and honours quotes, like a shell. Nothing is expanded, and no shell ever runs it. Null when a quote is not closed.
    public static List<string>? Split(string line)
    {
        List<string> words = [];
        var word = new StringBuilder();
        var isOpen = false;
        char? quote = null;
        foreach (var c in line)
        {
            if (quote is { } open) { if (c == open) quote = null; else word.Append(c); }
            else if (c is '"' or '\'') { quote = c; isOpen = true; }
            else if (!char.IsWhiteSpace(c)) word.Append(c);
            else
            {
                if (isOpen || word.Length > 0) words.Add(word.ToString());
                word.Clear();
                isOpen = false;
            }
        }
        if (quote is not null) return null;
        if (isOpen || word.Length > 0) words.Add(word.ToString());
        return words;
    }
}

/// Finds the programs a user can start by name.
public static class Programs
{
    private static readonly Lock Gate = new();
    private static readonly Dictionary<string, (string? Path, long Until)> Cache = [];

    public static void Refresh() { lock (Gate) Cache.Clear(); }

    /// The full path of `program`, which is a name or a path. Never looks in the current folder.
    public static string? Find(string program)
    {
        program = Expand(program.Trim());
        if (program.Length == 0) return null;
        lock (Gate)
        {
            if (Cache.TryGetValue(program, out var known) && known.Until > Environment.TickCount64) return known.Path;
            var found = Look(program);
            Cache[program] = (found, Environment.TickCount64 + 20_000);
            return found;
        }
    }

    public static string Expand(string path) => Environment.ExpandEnvironmentVariables(path is "~" || path.StartsWith("~/") || path.StartsWith(@"~\")
        ? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) + path[1..] : path);

    private static string? Look(string program)
    {
        var endings = OperatingSystem.IsWindows() ? new[] { ".exe", ".cmd", ".bat", ".com" } : [""];
        var names = endings.Any(e => e.Length > 0 && program.EndsWith(e, StringComparison.OrdinalIgnoreCase)) ? [program] : endings.Select(e => program + e).ToArray();
        if (Path.IsPathFullyQualified(program)) return names.FirstOrDefault(File.Exists);
        return program.AsSpan().ContainsAny('/', '\\') ? null : Folders().SelectMany(_ => names, Path.Combine).FirstOrDefault(File.Exists);
    }

    /// The PATH of this app is the one from when it was started, so that of today is read too. The rest are folders whose installers leave PATH alone.
    public static IEnumerable<string> Folders()
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string Data(string rest) => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), rest);
        var paths = new[] { EnvironmentVariableTarget.Process, EnvironmentVariableTarget.User, EnvironmentVariableTarget.Machine }.Select(t => Environment.GetEnvironmentVariable("PATH", t) ?? "");
        return string.Join(Path.PathSeparator, paths).Split(Path.PathSeparator, StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Select(p => Expand(p.Trim('"')))
            .Concat([
                Path.Combine(home, ".local", "bin"), Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "npm"), Path.Combine(home, ".bun", "bin"),
                Path.Combine(home, "scoop", "shims"), Data("pnpm"), Data(@"Programs\Ollama"), Data(@"Microsoft\WindowsApps"), Data(@"Microsoft\WinGet\Links"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Tesseract-OCR")
            ])
            .Where(Path.IsPathFullyQualified).Distinct(StringComparer.OrdinalIgnoreCase);
    }

    public static bool IsBatch(string path) => path.EndsWith(".cmd", StringComparison.OrdinalIgnoreCase) || path.EndsWith(".bat", StringComparison.OrdinalIgnoreCase);

    /// The command processor reads the arguments of a batch file once more, so some characters would start something else there. No quoting prevents it.
    public static bool CanPass(string path, IEnumerable<string> arguments) => !IsBatch(path) || !arguments.Any(a => a.AsSpan().IndexOfAny("\"%^&|<>!\r\n") >= 0);
}

/// One run of a program without a window and without a shell. It ends with everything it started when this is disposed of.
public sealed class ProgramRun : IDisposable
{
    private readonly Process process;
    private readonly Task<string> error;
    private readonly Task input;

    public const int MaxCommandLine = 30_000;

    /// `environment` replaces that of this app when `isClean`, else it is added to it.
    public ProgramRun(string path, IReadOnlyCollection<string> arguments, string folder, string? text = null, IReadOnlyDictionary<string, string>? environment = null, bool isClean = false)
    {
        if (!Programs.CanPass(path, arguments))
            throw new PopException(L($"\"{Path.GetFileName(path)}\" is a batch file, which cannot take this text as an argument safely. Leave the text out of the command: it is then sent as input.",
                $"「{Path.GetFileName(path)}」是批处理文件，无法安全地接收这段文字作为参数。请从命令中去掉文字占位符，文字会改由标准输入传入。"));
        if (arguments.Sum(a => a.Length + 3) > MaxCommandLine) throw new PopException(L("The text is too long for a command line. Leave it out of the command: it is then sent as input.", "文字太长，无法放进命令行。请从命令中去掉文字占位符，文字会改由标准输入传入。"));
        var start = new ProcessStartInfo(path, arguments)
        {
            WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, StandardInputEncoding = new UTF8Encoding(false)
        };
        if (isClean) start.Environment.Clear();
        foreach (var (name, value) in environment ?? new Dictionary<string, string>()) start.Environment[name] = value;
        try { process = Process.Start(start)!; }
        catch (System.ComponentModel.Win32Exception e) { throw new PopException(L($"Could not start {Path.GetFileName(path)}: {e.Message}", $"无法启动 {Path.GetFileName(path)}：{e.Message}")); }
        error = ReadError();
        input = Write(text);
    }

    public StreamReader Output => process.StandardOutput;

    private async Task Write(string? text)
    {
        // A program that does not read its input closes it early, which is not an error.
        try { if (!string.IsNullOrEmpty(text)) await process.StandardInput.WriteAsync(text); process.StandardInput.Close(); }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
    }

    private async Task<string> ReadError()
    {
        var all = new StringBuilder();
        var buffer = new char[4096];
        try { while (await process.StandardError.ReadAsync(buffer) is > 0 and var n) if (all.Length < 65_536) all.Append(buffer, 0, n); }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
        return all.ToString().Trim();
    }

    /// The output as it comes. A character is never cut in two.
    public async IAsyncEnumerable<string> Chunks([System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken cancel = default)
    {
        var buffer = new char[8192];
        while (await Output.ReadAsync(buffer, cancel) is > 0 and var n) yield return new string(buffer, 0, n);
    }

    /// The exit code, and what the program wrote about its errors.
    public async Task<(int Code, string Error)> Finish(CancellationToken cancel = default)
    {
        await process.WaitForExitAsync(cancel);
        // A program left running in the background may hold the pipe open.
        await Task.WhenAny(error, Task.Delay(1000, cancel));
        return (process.ExitCode, error.IsCompletedSuccessfully ? error.Result : "");
    }

    public void Dispose()
    {
        try { if (!process.HasExited) process.Kill(entireProcessTree: true); }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception or NotSupportedException or AggregateException) { }
        process.Dispose();
    }

    /// Opens a console program in the terminal that Windows is set to use, with its own folder.
    /// ponytail: the window closes with the program, so an error right at the start is not readable.
    public static void OpenInTerminal(string path, IReadOnlyCollection<string> arguments, string folder)
    {
        if (!Programs.CanPass(path, arguments) || arguments.Sum(a => a.Length + 3) > MaxCommandLine) throw new PopException(L("This text cannot be passed to a terminal program.", "这段文字无法传给终端程序。"));
        try { using var _ = Process.Start(new ProcessStartInfo(path, arguments) { WorkingDirectory = folder, UseShellExecute = false }); }
        catch (System.ComponentModel.Win32Exception e) { throw new PopException(L($"Could not start {Path.GetFileName(path)}: {e.Message}", $"无法启动 {Path.GetFileName(path)}：{e.Message}")); }
    }
}

/// An empty folder of its own for one run, gone afterwards.
public sealed class TemporaryFolder : IDisposable
{
    public string Path { get; } = Directory.CreateDirectory(System.IO.Path.Combine(System.IO.Path.GetTempPath(), "PopAllInOne", Guid.NewGuid().ToString("N"))).FullName;
    public string File(string name) => System.IO.Path.Combine(Path, name);

    public void Dispose()
    {
        try { Directory.Delete(Path, recursive: true); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
