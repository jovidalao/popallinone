namespace PopAllInOne.App;

internal sealed partial class Coordinator
{
    private void ToggleHistory() { }
    private void OpenSettings(SettingsPage page = SettingsPage.General, ServicePage service = ServicePage.Ocr) { }
    private void WithOptions(Plugin? plugin, Action then) => then();
    private void InstallFromSelection(string text) { }
    private Task RunPlugin(Plugin plugin, Capture capture) => Task.CompletedTask;
    private void StartAgents() { }
    private void EndAll() { }
    private void OfferToAgent(Guid id) { }
}
internal static class PageReader { public static Task<WebArticle> Read(Uri link) => throw new NotSupportedException(); }
internal sealed partial class Coordinator
{
    public void OpenFromOutside(string[] asked) { }
}
