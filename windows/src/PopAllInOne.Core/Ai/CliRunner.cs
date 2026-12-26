using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json.Nodes;

namespace PopAllInOne;

/// Asks an AI program on this computer. It runs in an empty folder of its own and may at most read the one picture there.
public static class CliRunner
{
    private static string Find(CliTool cli)
    {
        if (!cli.IsEnabled) throw new PopException(L($"CLI tool \"{cli.Name}\" is disabled. Review and enable it in Settings › AI & Services › AI first.", $"命令行工具「{cli.Name}」当前已停用。请先在「设置 › AI 与服务 › AI 连接」中核对并启用。"), 403);
        return Programs.Find(cli.Program) ?? throw new PopException(L($"CLI tool `{cli.Program}` was not found in PATH. Click Refresh PATH or check the executable path in Settings › AI & Services › AI.",
            $"未找到命令行工具 `{cli.Program}`，请在「设置 › AI 与服务 › AI 连接」中点击重新检测 PATH 或检查路径。"), 404);
    }

    public static async IAsyncEnumerable<string> Stream(CliTool cli, string prompt, byte[]? image, [EnumeratorCancellation] CancellationToken cancel = default)
    {
        var program = Find(cli);
        using var folder = new TemporaryFolder();
        if (image is not null) await File.WriteAllBytesAsync(folder.File("capture.png"), image, cancel);
        var answer = cli.Kind switch
        {
            CliKind.Claude => Claude(program, folder, prompt, image is not null, cancel),
            CliKind.Codex => Codex(program, folder, prompt, image is not null, cancel),
            _ => Custom(cli, program, folder, prompt, image is not null, cancel)
        };
        await foreach (var chunk in answer) yield return chunk;
    }

    private static async IAsyncEnumerable<string> Claude(string program, TemporaryFolder folder, string prompt, bool hasImage, [EnumeratorCancellation] CancellationToken cancel)
    {
        List<string> arguments = ["-p", "--restricted", "--output-format", "stream-json", "--verbose", "--include-partial-messages"];
        // `--restricted` keeps Read inside the folder, where there is nothing but the picture. Without one, no tool at all.
        arguments.AddRange(hasImage ? ["--tools", "Read", "--allowedTools", "Read"] : ["--tools", ""]);
        if (hasImage) prompt = L($"First use the Read tool to inspect `capture.png` in the current directory, then answer the request below directly (in the language of the request unless asked otherwise):\n\n{prompt}",
            $"请先用 Read 工具查看当前工作目录下的 `capture.png` 图片，再直接回答以下请求（默认使用请求本身的语言）：\n\n{prompt}");
        using var run = new ProgramRun(program, arguments, folder.Path, prompt);
        var (hasText, whole) = (false, "");
        while (await run.Output.ReadLineAsync(cancel) is { } line)
        {
            if (Json.TryParse(line) is not JsonObject json) continue;
            if (json.Text("type") == "stream_event" && json["event"]?["delta"] is JsonObject delta && delta.Text("type") == "text_delta" && delta.Text("text") is { Length: > 0 } text)
            {
                hasText = true;
                yield return text;
            }
            else if (json.Text("type") == "result" && json.Text("result") is { Length: > 0 } result) whole = result;
        }
        var (code, error) = await run.Finish(cancel);
        if (!hasText && whole.Length > 0) yield return whole;
        else if (code != 0) throw Failure("Claude CLI", code, error, hasText);
    }

    private static async IAsyncEnumerable<string> Codex(string program, TemporaryFolder folder, string prompt, bool hasImage, [EnumeratorCancellation] CancellationToken cancel)
    {
        // The names are relative, so that nothing in the path of the folder can be misread by a batch file.
        List<string> arguments = ["exec", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--json", "-s", "read-only", "-o", "codex_last.txt"];
        if (hasImage) arguments.AddRange(["-i", "capture.png"]);
        using var run = new ProgramRun(program, arguments, folder.Path, prompt);
        var hasText = false;
        while (await run.Output.ReadLineAsync(cancel) is { } line)
            if (Json.TryParse(line) is JsonObject json && json.Text("type") == "item.completed" && json["item"] is JsonObject item && item.Text("type") == "agent_message" && item.Text("text") is { } text && text.Trim().Length > 0)
            {
                hasText = true;
                yield return text;
            }
        var (code, error) = await run.Finish(cancel);
        if (!hasText && File.Exists(folder.File("codex_last.txt")) && await File.ReadAllTextAsync(folder.File("codex_last.txt"), cancel) is var last && last.Trim().Length > 0) yield return last;
        else if (code != 0) throw Failure("Codex CLI", code, error, hasText);
    }

    private static async IAsyncEnumerable<string> Custom(CliTool cli, string program, TemporaryFolder folder, string prompt, bool hasImage, [EnumeratorCancellation] CancellationToken cancel)
    {
        var template = cli.CustomCommandTemplate;
        var (arguments, readsInput) = Render(template, prompt, hasImage ? folder.File("capture.png") : "");
        var environment = new Dictionary<string, string> { ["POP_IMAGE_PATH"] = hasImage ? folder.File("capture.png") : "" };
        if (prompt.Length < 32_000 && !prompt.Contains('\0')) environment["POP_PROMPT"] = prompt;
        using var run = new ProgramRun(program, arguments, folder.Path, readsInput ? prompt : null, environment);
        var hasText = false;
        await foreach (var chunk in run.Chunks(cancel)) { hasText = true; yield return chunk; }
        var (code, error) = await run.Finish(cancel);
        if (code != 0 && !hasText) throw new PopException(error.Length > 0 ? error : L($"Custom CLI failed (exit code {code})", $"自定义命令行运行失败（退出码 {code}）"), code);
    }

    /// The arguments of a custom command. No shell runs it, so what only a shell understands is refused instead of being passed on as text.
    internal static (List<string> Arguments, bool ReadsInput) Render(string template, string prompt, string imagePath)
    {
        if (template.Trim().Length == 0) return (imagePath.Length > 0 ? [imagePath] : [], true);
        var words = CommandLine.Split(template) ?? throw new PopException(L("The command template has an unclosed quote.", "命令模板中的引号没有成对。"));
        if (words.FirstOrDefault(w => w is "|" or "||" or "&&" or "&" or ">" or ">>" or "<" or ";") is { } sign)
            throw new PopException(L($"\"{sign}\" needs a shell. Put the command into a script and start that.", $"「{sign}」需要命令行解释器。请把命令写进脚本，再启动这个脚本。"));
        // One pass, so that a text that contains a placeholder is never filled in itself.
        return ([.. words.Skip(1).Select(w => Placeholder.Fill(w, name => name switch { "prompt" => prompt, "image_path" => imagePath, _ => null }))], !template.Contains("{{prompt}}"));
    }

    private static PopException Failure(string name, int code, string error, bool isPartial) => isPartial
        ? new(L($"Response interrupted: {name} exited ({(error.Length > 0 ? error : $"exit code {code}")})", $"回复中断：{name} 退出（{(error.Length > 0 ? error : $"退出码 {code}")}）"), code)
        : new(error.Length > 0 ? error : L($"{name} exited with code {code}", $"{name} 退出码 {code}"), code);

    /// Opens a session in a terminal, with the prompt already asked.
    public static void OpenInTerminal(CliTool cli, string prompt, byte[]? image)
    {
        var program = Find(cli);
        var folder = new TemporaryFolder(); // stays, because the session goes on in it
        if (image is not null)
        {
            File.WriteAllBytes(folder.File("capture.png"), image);
            prompt = L($"Attached screenshot path: {folder.File("capture.png")}\n\n{prompt}", $"参考截图路径：{folder.File("capture.png")}\n\n{prompt}");
        }
        File.WriteAllText(folder.File("prompt.txt"), prompt);
        // `--` ends the options, so that a prompt that starts with a dash is not read as one.
        List<string> before = cli.Kind switch { CliKind.Codex when image is not null => ["-i", "capture.png", "--"], CliKind.Custom => [], _ => ["--"] };
        List<string> arguments = [.. before, prompt];
        if (!Programs.CanPass(program, arguments) || prompt.Length > ProgramRun.MaxCommandLine - 1000)
            arguments = [.. before, L("Read prompt.txt in this folder and answer it.", "请读取当前文件夹中的 prompt.txt 并回答。")];
        ProgramRun.OpenInTerminal(program, arguments, folder.Path);
    }

    public static async Task<string> Test(CliTool cli, double seconds = 25)
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(seconds));
        var (watch, answer) = (Stopwatch.StartNew(), new StringBuilder());
        try { await foreach (var chunk in Stream(cli, "Reply with just OK.", null, limit.Token)) if (answer.Length < 60) answer.Append(chunk); }
        catch (OperationCanceledException) { throw new PopException(L($"Connection test timed out ({seconds:0}s); make sure the CLI is signed in", $"连接测试超时（超过 {seconds:0} 秒），请确认命令行工具已完成登录"), 408); }
        return Connected(watch.ElapsedMilliseconds, answer.ToString());
    }

    internal static string Connected(long ms, string answer) => answer.Trim() is { Length: > 0 } text ? L($"Connected ({ms} ms): {text}", $"连接成功（{ms} ms）：{text}") : L($"Connected ({ms} ms): OK", $"连接成功（{ms} ms）：OK");
}

public static partial class Placeholder
{
    [System.Text.RegularExpressions.GeneratedRegex(@"\{\{([a-z0-9_]+)\}\}")] private static partial System.Text.RegularExpressions.Regex Name();

    /// Fills in `{{name}}` in one pass, so that a value that contains a placeholder stays as it is. Unknown names stay too.
    public static string Fill(string template, Func<string, string?> value) => Name().Replace(template, m => value(m.Groups[1].Value) ?? m.Value);
}

internal static class JsonText
{
    /// Null unless it is there and is text.
    public static string? Text(this JsonObject json, string name) => json[name] is JsonValue value && value.TryGetValue(out string? text) ? text : null;
    public static JsonObject? Object(this JsonNode? node) => node as JsonObject;
    public static JsonObject? First(this JsonNode? node) => node is JsonArray { Count: > 0 } list ? list[0] as JsonObject : null;
}
