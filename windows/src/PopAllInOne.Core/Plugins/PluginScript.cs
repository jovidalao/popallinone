using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using Jint;
using Jint.Native;
using Jint.Runtime;

namespace PopAllInOne;

/// Runs a JavaScript plugin. The interpreter knows no files, no network, no other programs and nothing of .NET, so a script
/// can work on what it is given and reach nothing else.
public static class PluginScript
{
    public sealed record Result(string Output, string Log, int ExitCode);

    private sealed class Exit(int code) : Exception { public int Code => code; }
    private sealed class TooLong : Exception;

    public const int MaxOutputBytes = 1_048_576;
    private static readonly string Bridge = Resource("bridge.js");

    internal static string Resource(string name)
    {
        using var reader = new StreamReader(typeof(PluginScript).Assembly.GetManifestResourceStream(name)!);
        return reader.ReadToEnd();
    }

    /// A script runs in a process of its own: one that calls itself without end would take the whole app with it, and an expression that never
    /// ends can only be stopped together with its process.
    public static string Program { get; set; } = Path.Combine(AppContext.BaseDirectory, OperatingSystem.IsWindows() ? "popagent.exe" : "popagent");

    private sealed record Job(string Script, string Input, IReadOnlyDictionary<string, string> Variables, string Argument, double Seconds, bool IsChinese);
    private sealed record Answer(Result? Result, string? Error = null, int Code = 0, bool IsLate = false);

    /// `variables` are what the script sees as its environment.
    public static async Task<Result> Run(string script, string input, IReadOnlyDictionary<string, string> variables, string argument, TimeSpan timeout, CancellationToken cancel = default)
    {
        using var stop = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        stop.CancelAfter(timeout + TimeSpan.FromSeconds(1)); // it stops by itself in most cases
        using var run = new ProgramRun(Program, ["script"], Path.GetTempPath(), Json.Write(new Job(script, input, variables, argument, timeout.TotalSeconds, IsChinese), compact: true));
        try
        {
            var text = await run.Output.ReadToEndAsync(stop.Token);
            var answer = text.Length > 0 ? Json.Read<Answer>(text)! : new(new("", L("The script calls itself too often, or used too much memory", "脚本的递归层数过多，或占用内存过多"), 1));
            return answer.IsLate ? throw new TimeoutException() : answer.Error is { } error ? throw new PopException(error, answer.Code) : answer.Result!;
        }
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { throw new TimeoutException(); }
    }

    /// The other side of `Run`, for `popagent script`.
    public static async Task<int> Serve(Stream input, Stream output)
    {
        using var reader = new StreamReader(input, new UTF8Encoding(false));
        var job = Json.Read<Job>(await reader.ReadToEndAsync())!;
        SetAppLanguage(job.IsChinese ? AppLanguage.SimplifiedChinese : AppLanguage.English);
        var (answer, timeout) = (new Answer(null), TimeSpan.FromSeconds(job.Seconds));
        var thread = new Thread(() =>
        {
            try { answer = new(Evaluate(job.Script, job.Input, job.Variables, job.Argument, timeout)); }
            catch (TimeoutException) { answer = new(null, IsLate: true); }
            catch (PopException error) { answer = new(null, error.Message, error.Code); }
        }, 16 * 1_048_576);
        thread.Start();
        thread.Join();
        await output.WriteAsync(System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(answer, Json.Compact));
        return 0;
    }

    private static Result Evaluate(string script, string input, IReadOnlyDictionary<string, string> variables, string argument, TimeSpan timeout)
    {
        var log = new StringBuilder();
        var engine = new Engine(options =>
        {
            options.TimeoutInterval(timeout);
            options.LimitMemory(1_000_000_000);
            options.LimitRecursion(1_000);
            options.Json.MaxParseDepth = 1_000;
            options.Constraints.RegexTimeout = timeout;
            options.Constraints.MaxArraySize = 10_000_000;
        });
        var host = new JsObject(engine);
        void Add(string name, Delegate function) => host.Set(name, JsValue.FromObject(engine, function));
        Add("input", () => input);
        Add("variable", (string name) => variables.GetValueOrDefault(name));
        Add("language", () => IsChinese ? "zh-Hans" : "en");
        Add("names", (string text) => string.Concat(text.EnumerateRunes().Select(r => $@"\N{{{UnicodeName(r.Value)}}}")));
        Add("calculate", Calculate);
        Add("format", Format);
        Add("macOnly", (string name) => L($"{name} exists only on a Mac", $"{name} 只能在 Mac 上使用"));
        Add("log", (string line) => { if (log.Length < 65_536) log.AppendLine(line); });
        Add("exit", new Action<int>(code => throw new Exit(code)));
        try
        {
            var show = engine.Evaluate(Bridge).Call(host);
            var value = engine.Evaluate(script, "script.js");
            // `run` is what macOS calls when a script has it.
            if (engine.Evaluate("typeof run === 'function'").AsBoolean()) value = engine.Invoke("run", new object[] { new[] { argument } });
            var output = show.Call(value).AsString();
            return Encoding.UTF8.GetByteCount(output) > MaxOutputBytes ? throw new TooLong() : new(output, log.ToString(), 0);
        }
        catch (Exit exit) { return new("", log.ToString(), exit.Code); }
        catch (TooLong) { throw new PopException(L("It printed more than 1 MB, so nothing was used", "输出超过 1 MB，结果未使用"), 413); }
        catch (JavaScriptException error) { return new("", Where(error.Location.Start.Line) + error.Message, 1); }
        catch (ScriptPreparationException error) { return new("", error.InnerException?.Message ?? error.Message, 1); }
        catch (MemoryLimitExceededException) { return new("", L("The script used too much memory", "脚本占用的内存过多"), 1); }
        catch (Exception error) when (error is RecursionDepthOverflowException or InsufficientExecutionStackException) { return new("", L("The script calls itself too often", "脚本的递归层数过多"), 1); }
        catch (Exception error) when (error is ExecutionCanceledException or TimeoutException or System.Text.RegularExpressions.RegexMatchTimeoutException) { throw new TimeoutException(); }
    }

    private static string Where(int line) => line > 0 ? L($"Line {line}: ", $"第 {line} 行：") : "";

    private static string Calculate(string what, string a, string b)
    {
        static decimal Number(string text) => decimal.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var n) ? n : throw new PopException(L($"\"{text}\" is not a number", $"「{text}」不是数字"));
        var (x, y) = (Number(a), Number(b));
        try
        {
            return (what switch { "+" => x + y, "-" => x - y, "*" => x * y, "/" => x / y, "?" => x.CompareTo(y), _ => x }).ToString(CultureInfo.InvariantCulture);
        }
        catch (Exception e) when (e is OverflowException or DivideByZeroException) { throw new PopException(L("The result is too large, or is divided by zero", "结果过大，或除数为零")); }
    }

    private static string Format(string number, string locale, int style, int least, int most)
    {
        var culture = CultureInfo.InvariantCulture;
        try { if (locale.Length > 0) culture = CultureInfo.GetCultureInfo(locale.Replace('_', '-')); } catch (CultureNotFoundException) { }
        var digits = new string('0', Math.Clamp(least, 0, 20)) + new string('#', Math.Clamp(most - least, 0, 20));
        var value = Math.Round(decimal.Parse(number, NumberStyles.Float, CultureInfo.InvariantCulture), Math.Clamp(most, 0, 20), MidpointRounding.ToEven);
        return value.ToString((style == 0 ? "0" : "#,##0") + (digits.Length > 0 ? "." + digits : ""), culture);
    }

    // MARK: Names of characters, from the ICU library that is part of the system

    [DllImport("icu", EntryPoint = "u_charName")] private static extern int NameOnWindows(int code, int choice, byte[] buffer, int length, out int error);
    [DllImport("/usr/lib/libicucore.dylib", EntryPoint = "u_charName")] private static extern int NameOnMac(int code, int choice, byte[] buffer, int length, out int error);

    internal static string UnicodeName(int code)
    {
        const int extended = 2; // `<control-0009>` for a character without a name
        var buffer = new byte[256];
        try
        {
            var length = OperatingSystem.IsWindows() ? NameOnWindows(code, extended, buffer, buffer.Length, out _) : NameOnMac(code, extended, buffer, buffer.Length, out _);
            return Encoding.ASCII.GetString(buffer, 0, Math.Clamp(length, 0, buffer.Length));
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException) { return $"<unknown-{code:X4}>"; }
    }
}
