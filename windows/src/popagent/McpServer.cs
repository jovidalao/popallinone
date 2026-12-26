using System.Text.Json;
using System.Text.Json.Nodes;

namespace PopAllInOne.Agent;

/// The Model Context Protocol, one JSON message a line. The version of 2026-07-28 has no handshake: every request names its version in `_meta`. Older clients still open with `initialize`.
public sealed class McpServer(TextReader input, TextWriter output)
{
    private const string Current = "2026-07-28";
    private static readonly string[] WithHandshake = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

    private readonly Lock writing = new();
    private readonly List<Task> calls = [];
    private string client = "MCP";

    public async Task Run()
    {
        while (await input.ReadLineAsync() is { } line)
        {
            if (string.IsNullOrWhiteSpace(line)) continue;
            JsonObject? message = null;
            try { message = JsonNode.Parse(line) as JsonObject; } catch (JsonException) { }
            if (message is null) { Send(new() { ["jsonrpc"] = "2.0", ["id"] = null, ["error"] = new JsonObject { ["code"] = -32700, ["message"] = "Parse error" } }); continue; }
            // Without an id it is a notification: nothing to answer.
            if (message["id"] is not { } id || Text(message["method"]) is not { } method) continue;
            Handle(id, method, message["params"] as JsonObject ?? []);
        }
        // The client is gone. Calls that were sent already get a moment to finish.
        await Task.WhenAny(Task.WhenAll(calls), Task.Delay(2000));
    }

    private static string? Text(JsonNode? node) => node is JsonValue value && value.TryGetValue(out string? text) ? text : null;
    private static JsonObject Info => new() { ["name"] = "popallinone", ["title"] = "PopAllInOne", ["version"] = AppInfo.Version };
    private static JsonArray Versions => new([Current, .. WithHandshake]);
    private static JsonObject Capabilities => new() { ["tools"] = new JsonObject() };

    private void Handle(JsonNode id, string method, JsonObject args)
    {
        var meta = args["_meta"] as JsonObject;
        if (Text(meta?["io.modelcontextprotocol/protocolVersion"]) is { } version && version != Current && !WithHandshake.Contains(version))
        {
            Fail(id, -32022, "Unsupported protocol version", new() { ["supported"] = Versions, ["requested"] = version });
            return;
        }
        if ((args["clientInfo"] ?? meta?["io.modelcontextprotocol/clientInfo"]) is JsonObject info && (Text(info["title"]) ?? Text(info["name"])) is { Length: > 0 } name) client = name;
        var instructions = AgentRules.Text(PluginScript.Program);
        switch (method)
        {
            case "initialize":
                var wanted = Text(args["protocolVersion"]);
                Succeed(id, new() { ["protocolVersion"] = WithHandshake.Contains(wanted) ? wanted : WithHandshake[0], ["capabilities"] = Capabilities, ["serverInfo"] = Info, ["instructions"] = instructions });
                break;
            case "server/discover":
                Succeed(id, new()
                {
                    ["supportedVersions"] = Versions, ["capabilities"] = Capabilities, ["instructions"] = instructions, ["ttlMs"] = 300_000, ["cacheScope"] = "public",
                    ["_meta"] = new JsonObject { ["io.modelcontextprotocol/serverInfo"] = Info }
                });
                break;
            case "ping":
                Succeed(id, []);
                break;
            case "tools/list":
                Succeed(id, new()
                {
                    ["ttlMs"] = 300_000, ["cacheScope"] = "public",
                    ["tools"] = new JsonArray([.. AgentTool.All.Select(t => new JsonObject
                    {
                        ["name"] = t.Name, ["title"] = t.Title, ["description"] = t.Description, ["inputSchema"] = t.InputSchema,
                        ["annotations"] = new JsonObject { ["readOnlyHint"] = t.IsReadOnly, ["destructiveHint"] = t.Name == "plugin_delete", ["openWorldHint"] = false }
                    })])
                });
                break;
            case "tools/call":
                if (Text(args["name"]) is not { } tool || AgentTool.Named(tool) is null) { Fail(id, -32602, $"Unknown tool: {args["name"]}"); break; }
                // An argument that is null was not given.
                var given = (args["arguments"] as JsonObject ?? []).Where(a => a.Value is not null).ToDictionary(a => a.Key, a => Text(a.Value) ?? a.Value!.ToJsonString());
                var caller = client;
                // Beside the loop: `request_capture` waits for a person, and other calls must still be answered.
                calls.RemoveAll(c => c.IsCompleted);
                calls.Add(Task.Run(async () =>
                {
                    var reply = await Tools.Call(tool, given, caller);
                    JsonArray content = [new JsonObject { ["type"] = "text", ["text"] = reply.Text }];
                    if (reply.Image is { } image) content.Add(new JsonObject { ["type"] = "image", ["data"] = Convert.ToBase64String(image), ["mimeType"] = reply.ImageType ?? "image/png" });
                    Succeed(id, new() { ["content"] = content, ["isError"] = reply.IsError });
                }));
                break;
            default:
                Fail(id, -32601, $"Method not found: {method}");
                break;
        }
    }

    private void Succeed(JsonNode id, JsonObject result)
    {
        result["resultType"] = "complete";
        Send(new() { ["jsonrpc"] = "2.0", ["id"] = id.DeepClone(), ["result"] = result });
    }

    private void Fail(JsonNode id, int code, string message, JsonObject? data = null)
    {
        JsonObject error = new() { ["code"] = code, ["message"] = message };
        if (data is not null) error["data"] = data;
        Send(new() { ["jsonrpc"] = "2.0", ["id"] = id.DeepClone(), ["error"] = error });
    }

    private void Send(JsonObject message)
    {
        lock (writing) { output.Write(message.ToJsonString(Json.Compact) + "\n"); output.Flush(); }
    }
}
