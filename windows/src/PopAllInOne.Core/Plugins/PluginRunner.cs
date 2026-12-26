using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace PopAllInOne;

/// What one run of a plugin works on.
public sealed record PluginRun
{
    public string Text { get; init; } = "";
    /// The screenshot, as a PNG.
    public byte[]? Image { get; init; }
    public bool IsEditable { get; init; }
    public string AppName { get; init; } = "";
    public string AppId { get; init; } = "";
    /// Reach a script only with `permissions: page`.
    public string PageTitle { get; init; } = "";
    public string PageUrl { get; init; } = "";
    public PluginInputs Inputs { get; init; } = PluginInputs.None;
    /// For a plugin that answers prompts: the complete prompt, and the conversation so far.
    public string Prompt { get; init; } = "";
    public IReadOnlyList<ChatMessage> Messages { get; init; } = [];
    public PluginConversation Conversation { get; init; } = new();
}

/// `POP_SESSION_ID` and `POP_TURN`, for a program that remembers the conversation itself. That works only while each question follows its
/// own last answer: after an error, a retry or an answer from another AI, a new session starts with everything said so far.
public sealed class PluginConversation
{
    public string Session { get; private set; } = Guid.NewGuid().ToString();
    public int Turn { get; private set; }
    private int? answered;

    public void WillAsk(int messages)
    {
        if (answered + 2 != messages) (Session, Turn) = (Guid.NewGuid().ToString(), 0); // + its answer and the new question
        Turn++;
        answered = null;
    }

    public void DidAnswer(int messages) => answered = messages;
}

/// What a plugin does with a selection, worked out without running anything.
public abstract record PluginPreview
{
    public sealed record Opens(Uri Url) : PluginPreview;
    /// Goes to the user's AI, or into an AI app.
    public sealed record Asks(string Prompt) : PluginPreview;
    /// The command for a terminal.
    public sealed record Terminal(IReadOnlyList<string> Words) : PluginPreview;
    /// Has to be run to know. `Prompt` is for a plugin that answers prompts.
    public sealed record Runs(string Prompt) : PluginPreview;
}

public static partial class PluginRunner
{
    public sealed record Result(string Text = "", byte[]? Image = null);

    private const int MaxImageBytes = 40 * 1_048_576;
    /// Windows takes 32,767 characters for one variable.
    private const int MaxVariable = 32_000;

    public static PluginPreview Preview(Plugin plugin, string text, PluginInputs inputs, string? app = null, string? imagePath = null)
    {
        var values = inputs.Values(plugin, app);
        if (plugin.Action == PluginAction.Open)
            return new PluginPreview.Opens(PluginTemplate.Link(plugin.Body, text, values) ?? throw new PopException(L("Invalid URL template or disallowed URL scheme", "链接模板无效，或使用了不允许的协议"), 422));
        if (plugin.Action != PluginAction.Ai) return new PluginPreview.Runs(plugin.ProvidesAI ? text : "");
        var prompt = PluginTemplate.Render(plugin.Body, new Dictionary<string, string>(values) { ["text"] = text });
        if (!plugin.Body.Contains("{text}") && text.Length > 0) prompt += "\n\n" + text;
        return plugin.Command is null ? new PluginPreview.Asks(prompt) : plugin.Output != PluginOutput.Terminal ? new PluginPreview.Runs(prompt)
            : new PluginPreview.Terminal(PluginTemplate.Command(plugin.Command, values, prompt, imagePath).Words);
    }

    /// Runs a script plugin, or the program in `command`. Stops everything it started when `cancel` is set.
    public static async Task<Result> Run(Plugin plugin, PluginRun run, string dataFolder, Action<string>? onChunk = null, CancellationToken cancel = default)
    {
        if (plugin.Obstacle is { } obstacle) throw new PopException(obstacle.ToString(), 403);
        try
        {
            if (!plugin.IsScript) return new();
            if (plugin.Action == PluginAction.JavaScript) return new(await RunJavaScript(plugin, run, onChunk, cancel));
            return await RunProgram(plugin, run, dataFolder, onChunk, cancel);
        }
        catch (TimeoutException)
        {
            throw new PopException(L($"Plugin \"{plugin.Name}\" timed out after {plugin.TimeoutSeconds}s and was terminated", $"插件「{plugin.Name}」运行超过 {plugin.TimeoutSeconds} 秒，已自动终止"), 408);
        }
    }

    private static async Task<string> RunJavaScript(Plugin plugin, PluginRun run, Action<string>? onChunk, CancellationToken cancel)
    {
        var result = await PluginScript.Run(plugin.Body, plugin.ProvidesAI ? run.Prompt : run.Text, Variables(plugin, run, "", "", ""), "", TimeSpan.FromSeconds(plugin.TimeoutSeconds), cancel);
        // Any other exit code is a failure: a half-done result must never replace the original.
        if (result.ExitCode != 0) throw Failure(result.ExitCode, result.Log.Trim() is { Length: > 0 } log ? log : result.Output);
        var output = result.Output.Trim('\n', '\r');
        onChunk?.Invoke(output);
        return output;
    }

    private static PopException Failure(int code, string reason) => new(reason.Length > 0 ? reason : L($"Script exited with code {code}", $"脚本退出码 {code}"), code);

    private static async Task<Result> RunProgram(Plugin plugin, PluginRun run, string dataFolder, Action<string>? onChunk, CancellationToken cancel)
    {
        using var folder = new TemporaryFolder();
        Directory.CreateDirectory(dataFolder);
        var picture = "";
        if (run.Image is not null) await File.WriteAllBytesAsync(picture = folder.File("selection.png"), run.Image, cancel);
        var output = folder.File("output.png");
        List<string> words;
        var input = plugin.ProvidesAI ? run.Prompt : run.Text;
        Dictionary<string, string> variables = new() { ["POP_DATA"] = dataFolder };
        if (plugin.Command is { } command)
        {
            (words, var readsInput) = PluginTemplate.Command(command, run.Inputs.Values(plugin, run.AppName), run.Prompt, picture);
            input = readsInput ? run.Prompt : "";
        }
        else
        {
            var conversation = "";
            if (plugin.ProvidesAI)
            {
                // A file, because a long conversation does not fit into the environment. The shape is what AI services expect.
                var turns = run.Messages.Count > 0 ? run.Messages : [new(true, run.Prompt)];
                await File.WriteAllTextAsync(conversation = folder.File("messages.json"), new JsonArray([.. turns.Select(t => new JsonObject { ["role"] = t.IsUser ? "user" : "assistant", ["content"] = t.Text })]).ToJsonString(Json.Compact), cancel);
            }
            variables = Variables(plugin, run, picture, output, conversation);
            variables["POP_DATA"] = dataFolder;
            await File.WriteAllTextAsync(folder.File("script.py"), plugin.Body, cancel);
            words = ["python", "script.py", picture];
        }
        if (words.Count == 0) throw new PopException(L($"\"{plugin.Name}\" has an empty command", $"「{plugin.Name}」的命令为空"), 422);
        words[0] = Program(plugin, words[0]);
        using var process = new ProgramRun(words[0], words[1..], folder.Path, input, Clean(folder.Path, variables), isClean: true);
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        limit.CancelAfter(TimeSpan.FromSeconds(plugin.TimeoutSeconds));
        try
        {
            var (all, bytes) = (new StringBuilder(), 0);
            await foreach (var chunk in process.Chunks(limit.Token))
            {
                bytes += Encoding.UTF8.GetByteCount(chunk);
                // A part of the result must never pass for all of it: it would replace the whole selection.
                if (bytes > PluginScript.MaxOutputBytes) throw new PopException(L($"\"{plugin.Name}\" printed more than 1 MB, so nothing was used", $"「{plugin.Name}」的输出超过 1 MB，结果未使用"), 413);
                var text = plugin.AnswersPrompts ? TerminalCodes().Replace(chunk, "") : chunk;
                all.Append(text);
                onChunk?.Invoke(text);
            }
            var (code, error) = await process.Finish(limit.Token);
            if (code != 0)
            {
                var reason = TerminalCodes().Replace(error, "").Replace(folder.Path + Path.DirectorySeparatorChar, "").Trim();
                // Some AI programs report a missing sign-in on standard output. Others log a lot on the way; what went wrong comes last.
                if (reason.Length == 0 && plugin.AnswersPrompts) reason = all.ToString().Trim();
                throw Failure(code, plugin.AnswersPrompts && reason.Length > 600 ? "…" + reason[^600..] : reason);
            }
            return new(all.ToString().Trim('\n', '\r'), plugin.Output == PluginOutput.Image ? Picture(output, plugin) : null);
        }
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { throw new TimeoutException(); }
    }

    private static byte[] Picture(string path, Plugin plugin)
    {
        var file = new FileInfo(path);
        if (!file.Exists || file.LinkTarget is not null || file.Length == 0) throw new PopException(L($"\"{plugin.Name}\" did not write a picture to POP_OUTPUT_IMAGE", $"「{plugin.Name}」没有把图片写入 POP_OUTPUT_IMAGE"), 422);
        if (file.Length > MaxImageBytes) throw new PopException(L("The picture is larger than 40 MB", "图片超过 40 MB"), 413);
        return File.ReadAllBytes(path);
    }

    /// Where the program is that a plugin starts.
    public static string Program(Plugin plugin, string name) => Programs.Find(name) is { } found && !(name == "python" && IsWindowsStoreStub(found)) ? found
        : name == "python" ? Programs.Find("py") ?? throw new PopException(L($"\"{plugin.Name}\" needs Python 3, which Windows does not include. Install it from python.org or the Microsoft Store.", $"「{plugin.Name}」需要 Python 3，Windows 没有自带。可从 python.org 或 Microsoft Store 安装"), 404)
        : throw new PopException(L($"\"{plugin.Name}\" needs the program `{name}`, which was not found on this computer. Install it first; see the plugin's homepage.", $"「{plugin.Name}」需要程序 {name}，在这台电脑上没有找到。请先安装，可查看插件主页"), 404);

    /// Windows places empty python.exe / python3.exe Store redirect aliases in WindowsApps. Real Store Python also installs versioned python3.X.exe aliases in that folder.
    private static bool IsWindowsStoreStub(string path)
    {
        if (!path.Contains("WindowsApps", StringComparison.OrdinalIgnoreCase)) return false;
        var dir = Path.GetDirectoryName(path);
        return dir is null || !Directory.Exists(dir) || !Directory.EnumerateFiles(dir, "python3.*.exe").Any();
    }

    /// What a script finds in its environment. A text too long for that is an error only when the script asks for it there.
    private static Dictionary<string, string> Variables(Plugin plugin, PluginRun run, string picture, string output, string conversation)
    {
        Dictionary<string, string> all = new()
        {
            ["POP_TEXT"] = run.Text, ["POP_IMAGE_PATH"] = picture, ["POP_OUTPUT_IMAGE"] = output, ["POP_ASK"] = run.Inputs.Answer ?? "", ["POP_IS_EDITABLE"] = run.IsEditable ? "1" : "0",
            ["POP_APP"] = run.AppName, ["POP_APP_ID"] = run.AppId
        };
        foreach (var option in plugin.Options) all["POP_OPTION_" + option.Key.ToUpperInvariant()] = run.Inputs.Options.GetValueOrDefault(option.Key, option.DefaultValue);
        if (plugin.Body.Contains("POPCLIP_TEXT")) all["POPCLIP_TEXT"] = run.Text;
        if (plugin.Permissions.Contains("page")) (all["POP_PAGE_TITLE"], all["POP_PAGE_URL"]) = (run.PageTitle, run.PageUrl);
        if (plugin.ProvidesAI)
        {
            all["POP_PROMPT"] = run.Prompt;
            all["POP_MESSAGES_PATH"] = conversation;
            all["POP_MESSAGE"] = run.Messages.Count > 0 ? run.Messages[^1].Text : run.Prompt;
            all["POP_SESSION_ID"] = run.Conversation.Session;
            all["POP_TURN"] = Math.Max(1, run.Conversation.Turn).ToString();
        }
        if (plugin.Action == PluginAction.JavaScript) return all;
        foreach (var name in all.Where(p => p.Value.Length > MaxVariable).Select(p => p.Key).ToList())
        {
            if (plugin.Body.Contains(name)) throw new PopException(L($"The text is too long for \"{plugin.Name}\", which reads it from {name}. Standard input takes a text of any length.", $"文字太长，「{plugin.Name}」用 {name} 读取时放不下。改用标准输入读取则没有长度限制"), 413);
            all.Remove(name);
        }
        return all.ToDictionary(p => p.Key, p => p.Value.Replace("\0", ""));
    }

    /// Built from scratch: the user's own environment often holds keys and tokens. These are what Windows programs need to start at all.
    private static readonly string[] Needed =
    [
        "SystemRoot", "SystemDrive", "windir", "ComSpec", "PATHEXT", "USERPROFILE", "HOMEDRIVE", "HOMEPATH", "APPDATA", "LOCALAPPDATA", "ProgramData", "ProgramFiles", "ProgramFiles(x86)", "ProgramW6432",
        "CommonProgramFiles", "PUBLIC", "USERNAME", "USERDOMAIN", "COMPUTERNAME", "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE", "OS", "HOME", "USER"
    ];

    private static Dictionary<string, string> Clean(string folder, Dictionary<string, string> variables)
    {
        var all = Needed.Select(n => (n, Environment.GetEnvironmentVariable(n))).Where(p => p.Item2 is not null).ToDictionary(p => p.n, p => p.Item2!);
        all["PATH"] = string.Join(Path.PathSeparator, Programs.Folders());
        foreach (var name in new[] { "TEMP", "TMP", "TMPDIR" }) all[name] = folder;
        (all["NO_COLOR"], all["TERM"], all["PYTHONUTF8"], all["PYTHONDONTWRITEBYTECODE"]) = ("1", "dumb", "1", "1");
        foreach (var (name, value) in variables) all[name] = value;
        return all;
    }

    // ponytail: per chunk, so a color code split between two chunks shows up; NO_COLOR and a dumb terminal make codes rare.
    [GeneratedRegex("\u001B(\\[[0-?]*[ -/]*[@-~]|\\][^\u0007\u001B]*(\u0007|\u001B\\\\)|[@-Z\\\\-_])")] private static partial Regex TerminalCodes();

    /// Runs the program of a plugin in a terminal, for `output: terminal`.
    public static void OpenInTerminal(Plugin plugin, string prompt, PluginInputs inputs, string? app, byte[]? image)
    {
        if (plugin.Obstacle is { } obstacle) throw new PopException(obstacle.ToString(), 403);
        var folder = new TemporaryFolder(); // stays, because the program goes on in it
        string? picture = null;
        if (image is not null) File.WriteAllBytes(picture = folder.File("selection.png"), image);
        var (words, _) = PluginTemplate.Command(plugin.Command!, inputs.Values(plugin, app), prompt, picture);
        ProgramRun.OpenInTerminal(Program(plugin, words[0]), words[1..], folder.Path);
    }
}
