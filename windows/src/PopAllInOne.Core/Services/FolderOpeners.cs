namespace PopAllInOne;

/// Opens a folder to work in it: a coding agent or a terminal. It starts only when the user picks it, and gets nothing but the folder.
public sealed record FolderOpener(string Id, string Name)
{
    /// Every button and menu entry that opens a folder is called this and the id of the opener.
    public const string Prefix = "special.open_folder.";
    private const string LastKey = "folder.opener";

    public bool IsTerminal { get; init; }
    /// The app's own link for this. The path follows.
    public string? Link { get; init; }
    /// Or a program that is started in the folder.
    public string? Program { get; init; }
    public Func<string, string[]> Arguments { get; init; } = _ => [];

    public void Open(string folder)
    {
        if (!Directory.Exists(folder)) throw new PopException(L("This folder is no longer there", "这个文件夹已经不在了"));
        if (Link is not null) Desktop.Open(Link + Uri.EscapeDataString(folder));
        else ProgramRun.OpenInTerminal(Program!, Arguments(folder), folder);
    }

    /// What this computer has: the command line agents that the settings allow, the apps, then the terminals with the one to begin with first.
    public static List<FolderOpener> Installed(Settings settings)
    {
        static FolderOpener? Linked(string id, string name, string link) => Desktop.CanOpen(new Uri(link).Scheme) ? new(id, name) { Link = link } : null;
        static FolderOpener? Started(string id, string name, string? program) => program is null ? null : new(id, name) { Program = program };
        return [.. settings.CliConfigs.Where(c => c.IsEnabled && c.Kind != CliKind.Custom).Select(c => Started(c.Id, c.Name, Programs.Find(c.Program)))
            .Concat([
                Linked("app.claude", "Claude", "claude://code/new?folder="),
                Linked("app.codex", "Codex", "codex://threads/new?path="),
                Started("app.cursor", "Cursor", Cursor) is { } cursor ? cursor with { Arguments = folder => [folder] } : null,
                // The path itself is not for its command line, where a semicolon begins another command.
                Started("terminal.windows", "Windows Terminal", Programs.Find("wt.exe")) is { } terminal ? terminal with { IsTerminal = true, Arguments = _ => ["-d", "."] } : null,
                Started("terminal.powershell", "PowerShell", Programs.Find("pwsh.exe") ?? Programs.Find("powershell.exe")) is { } shell ? shell with { IsTerminal = true } : null,
                Linked("terminal.warp", "Warp", "warp://action/new_window?path=") is { } warp ? warp with { IsTerminal = true } : null
            ]).OfType<FolderOpener>()];
    }

    /// The program, not the command `cursor`, which would show a console window for a moment. That command leads to it when it is installed elsewhere.
    private static string? Cursor => Programs.Find(@"%LOCALAPPDATA%\Programs\cursor\Cursor.exe") ?? Programs.Find(@"%ProgramFiles%\cursor\Cursor.exe")
        ?? (Programs.Find("cursor.cmd") is { } command ? Programs.Find(Path.GetFullPath(Path.Combine(command, @"..\..\..\..\Cursor.exe"))) : null);

    /// The one a click takes: the one picked last, until then a terminal.
    public static FolderOpener? Preferred(IReadOnlyList<FolderOpener> installed)
    {
        var last = Remembered.Get(LastKey);
        return installed.FirstOrDefault(o => o.Id == last) ?? installed.FirstOrDefault(o => o.IsTerminal) ?? installed.FirstOrDefault();
    }

    /// Opens `folder` with what `action` stands for, and remembers it for the next time when it is another than the one offered first.
    public static void Open(string action, string folder, Settings settings)
    {
        var installed = Installed(settings);
        var opener = installed.FirstOrDefault(o => Prefix + o.Id == action) ?? throw new PopException(L("This app is no longer installed", "这个应用已经不在这台电脑上了"));
        opener.Open(folder);
        if (opener != Preferred(installed)) Remembered.Set(LastKey, opener.Id);
    }

    /// The button, with all of them in its menu and `more` after them. Null when there is nothing to open a folder with.
    public static ActionItem? Action(Settings settings, bool isFolder, ActionItem? more)
    {
        var installed = Installed(settings);
        if (Preferred(installed) is not { } first) return null;
        ActionItem Of(FolderOpener o) => new(Prefix + o.Id, isFolder ? L($"Open in {o.Name}", $"用 {o.Name} 打开") : L($"Open Folder in {o.Name}", $"用 {o.Name} 打开所在文件夹"),
            o.IsTerminal || o.Id.StartsWith("cli.") ? "terminal" : "arrow.up.forward.app", ActionCategory.FolderMenu, PayloadKinds.Text) { IsContextual = true };
        return Of(first) with { Icon = "folder-open", HasSubmenu = true, Children = [.. installed.Select(Of), .. more is null ? Array.Empty<ActionItem>() : [more]] };
    }
}
