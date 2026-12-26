using System.Text;

namespace PopAllInOne.Agent;

public static class Tools
{
    public static async Task<AgentReply> Call(string name, IReadOnlyDictionary<string, string> arguments, string client)
    {
        try
        {
            if (AgentTool.Named(name) is not { } tool) return new(L($"Unknown tool: {name}", $"未知工具：{name}"), IsError: true);
            if (tool.Problem(arguments) is { } problem) return new(problem, IsError: true);
            var reply = await AgentPipe.Call(new(name, arguments, client));
            return name == "plugin_test" && !reply.IsError ? await PluginTest.Run(arguments, reply.Text) : reply;
        }
        catch (Exception error) when (error is PopException or IOException or UnauthorizedAccessException) { return new(error.Message, IsError: true); }
    }
}

public static class CommandTool
{
    /// These hold a lot of text, which PowerShell and cmd do not pass on unchanged.
    private static readonly string[] FromFile = ["source", "options"];

    public static string Usage
    {
        get
        {
            var text = new StringBuilder(L("""
                Usage:
                  popagent <tool> key=value …    Call a tool; use '-' as value to read from stdin,
                                                 and "source=@file" to read source or options from a file
                  popagent mcp                   Run as an MCP server over stdio

                Tools:
                """, """
                用法：
                  popagent <工具名> 参数=值 …     调用一个工具；值写为 - 表示从标准输入读取，
                                                 source 和 options 可写 "source=@文件路径" 从文件读取
                  popagent mcp                   作为 MCP 服务运行（stdio）

                工具：
                """)).AppendLine();
            foreach (var tool in AgentTool.All)
            {
                text.Append($"\n  {tool.Name}\n    {tool.Description}\n");
                foreach (var p in tool.Parameters)
                {
                    var choices = p.Choices is { } all ? L($" ({string.Join(" / ", all)})", $"（{string.Join(" / ", all)}）") : "";
                    text.Append($"    {p.Name}{(p.IsRequired ? L(" (required)", "（必填）") : "")}{L(": ", "：")}{p.Description}{choices}\n");
                }
            }
            return text.ToString();
        }
    }

    public static async Task<int> Run(string name, string[] rest)
    {
        var arguments = new Dictionary<string, string>();
        foreach (var item in rest)
        {
            if (item.IndexOf('=') is var at && at < 1)
            {
                Console.Error.WriteLine(L($"Arguments must use key=value format: {item}", $"参数需写成 名称=值：{item}"));
                return 2;
            }
            var (key, value) = (item[..at], item[(at + 1)..]);
            try { arguments[key] = value == "-" ? await Console.In.ReadToEndAsync() : value.StartsWith('@') && FromFile.Contains(key) ? await File.ReadAllTextAsync(value[1..]) : value; }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException)
            {
                Console.Error.WriteLine(error.Message);
                return 2;
            }
        }
        var reply = await Tools.Call(name, arguments, L("CLI", "命令行"));
        if (reply.IsError)
        {
            Console.Error.WriteLine(reply.Text);
            return 1;
        }
        Console.WriteLine(reply.Text);
        if (reply.Image is { } image)
        {
            // A terminal cannot show a picture: a file in the user's own temporary folder, for the agent to open.
            var file = Path.Combine(Path.GetTempPath(), $"popagent-{Guid.NewGuid():N}.{(reply.ImageType == "image/jpeg" ? "jpg" : "png")}");
            try { await File.WriteAllBytesAsync(file, image); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                Console.Error.WriteLine(L($"Failed to write image: {file}", $"图片写入失败：{file}"));
                return 1;
            }
            Console.WriteLine(L($"Image: {file}", $"图片：{file}"));
        }
        return 0;
    }
}
