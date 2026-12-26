using System.Text;
using PopAllInOne;
using PopAllInOne.Agent;

// `popagent mcp` is an MCP server over stdio; `popagent <tool> key=value …` is the same for agents that only have a terminal.
// It holds no data and decides nothing: every call goes to the running app, which checks the user's switches. Only `plugin_test` then goes on here.

// `script` is for the app itself: it runs a JavaScript plugin here, so that a broken one cannot take the app down.
if (args is ["script"]) return await PluginScript.Serve(Console.OpenStandardInput(), Console.OpenStandardOutput());
// So is `ocr`: it reads the text in pictures, and its memory is free again when it ends.
if (args is ["ocr"]) return await TextScanner.Serve(Console.OpenStandardInput(), Console.OpenStandardOutput());

// Programs that read this expect UTF-8. A person at a console sees it in the code page of the console.
var utf8 = new UTF8Encoding(false);
if (Console.IsOutputRedirected) Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), utf8) { AutoFlush = true });
if (Console.IsErrorRedirected) Console.SetError(new StreamWriter(Console.OpenStandardError(), utf8) { AutoFlush = true });
if (Console.IsInputRedirected) Console.SetIn(new StreamReader(Console.OpenStandardInput(), utf8));

switch (args.FirstOrDefault())
{
    case "mcp":
        await new McpServer(Console.In, Console.Out).Run();
        return 0;
    case null or "help" or "--help" or "-h" or "/?":
        Console.WriteLine(CommandTool.Usage);
        return 0;
    default:
        return await CommandTool.Run(args[0], args[1..]);
}
