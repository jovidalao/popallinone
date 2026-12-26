namespace PopAllInOne;

/// What the rest of the app asks Windows for. The app connects it at the start, and tests listen here.
public static class Desktop
{
    /// Whether a program is registered for links like `obsidian:`.
    public static Func<string, bool> CanOpen { get; set; } = _ => false;
    /// Opens a link or a file with the program that is meant for it.
    public static Action<string> Open { get; set; } = _ => throw new NotSupportedException();
    public static Action<byte[]> CopyPicture { get; set; } = _ => throw new NotSupportedException();
}
