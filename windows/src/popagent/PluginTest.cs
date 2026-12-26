using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace PopAllInOne.Agent;

/// `plugin_test`, after the app said yes. Runs what reaches neither files nor the network, without any saved options or keys.
public static class PluginTest
{
    public static async Task<AgentReply> Run(IReadOnlyDictionary<string, string> arguments, string note)
    {
        var reading = await PluginReader.Source(arguments.GetValueOrDefault("source") ?? "");
        if (reading.Plugin is not { } plugin) throw new PopException(reading.Reason, 422);
        // The app said so before. This program can also be started by hand.
        if (plugin.IsScript && plugin.Action != PluginAction.JavaScript) throw new PopException(plugin.Obstacle?.ToString() ?? L("This plugin has no sandbox", "该插件不在沙盒中运行"), 403);
        List<string> notes = [.. new[] { note }.Where(n => n.Length > 0)];
        var picture = arguments.GetValueOrDefault("image");
        var inputs = new PluginInputs(Options(plugin, arguments.GetValueOrDefault("options")), arguments.GetValueOrDefault("ask") ?? plugin.Question?.DefaultValue);
        if (plugin.Options.Where(o => o.IsRequired && inputs.Options.GetValueOrDefault(o.Key, "").Length == 0).Select(o => o.Key).ToList() is { Count: > 0 } missing)
            notes.Add(L($"Empty in this test, though the app asks the user for it first: {string.Join(", ", missing)}", $"以下选项在本次试跑中为空，实际使用时应用会先请用户填写：{string.Join("、", missing)}"));
        var run = new PluginRun
        {
            Text = arguments.GetValueOrDefault("text") ?? "", Image = picture is null ? null : Picture(picture), IsEditable = true, AppName = "Notepad", AppId = "notepad.exe",
            PageTitle = "Example Domain", PageUrl = "https://example.com/", Inputs = inputs
        };
        JsonObject result = new() { ["app_does"] = plugin.Output.Title() };
        var watch = Stopwatch.StartNew();
        switch (PluginRunner.Preview(plugin, run.Text, inputs, run.AppName, picture))
        {
            case PluginPreview.Opens(var url):
                (result["app_does"], result["output"]) = (L("Opens this link", "打开此链接"), url.AbsoluteUri);
                break;
            case PluginPreview.Asks(var prompt):
                result["prompt"] = prompt;
                break;
            case PluginPreview.Runs(var prompt):
                run = run with { Prompt = prompt.Length == 0 && plugin.AnswersPrompts ? L("Describe this picture.", "描述这张图片。") : prompt };
                try { result["output"] = (await PluginRunner.Run(plugin, run, "")).Text; }
                catch (PopException error) { return new(string.Join('\n', notes.Prepend(error.Message)), IsError: true); }
                result["seconds"] = Math.Round(watch.Elapsed.TotalSeconds, 2);
                break;
        }
        if (notes.Count > 0) result["notes"] = new JsonArray([.. notes]);
        return new(result.ToJsonString(new JsonSerializerOptions(Json.Compact) { WriteIndented = true }));
    }

    private static byte[] Picture(string path)
    {
        var data = File.Exists(path) ? File.ReadAllBytes(path) : [];
        return data.AsSpan().StartsWith((ReadOnlySpan<byte>)[0x89, 0x50, 0x4E, 0x47]) ? data : throw new PopException(L("`image` must be the path of a PNG file", "image 需要是 PNG 文件的路径"), 400);
    }

    private static Dictionary<string, string> Options(Plugin plugin, string? json)
    {
        var values = plugin.Options.ToDictionary(o => o.Key, o => o.DefaultValue);
        if (string.IsNullOrEmpty(json)) return values;
        JsonObject given;
        try { given = JsonNode.Parse(json)!.AsObject(); }
        catch (Exception error) when (error is JsonException or InvalidOperationException or NullReferenceException) { throw new PopException(L("`options` must be a JSON object, such as {\"lang\": \"en\"}", "options 需要是 JSON 对象，例如 {\"lang\": \"en\"}"), 400); }
        foreach (var (key, node) in given)
        {
            var value = node?.ToString() ?? "";
            var option = plugin.Options.FirstOrDefault(o => o.Key == key) ?? throw new PopException(L($"The plugin has no option `{key}`", $"插件没有名为 {key} 的选项"), 400);
            if (option.Kind == PluginInputKind.Choice && !option.Choices.Any(c => c.Value == value))
            {
                var choices = string.Join(", ", option.Choices.Select(c => c.Value));
                throw new PopException(L($"`{key}` must be one of: {choices}", $"{key} 只能是：{choices}"), 400);
            }
            values[key] = value;
        }
        return values;
    }
}
