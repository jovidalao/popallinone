using System.Drawing;
using System.Text;

namespace PopAllInOne.Tests;

public sealed class HistoryTests : IDisposable
{
    private readonly Sandbox box = new();
    private readonly List<History> open = [];

    public void Dispose()
    {
        foreach (var history in open) history.Dispose();
        box.Dispose();
    }

    private History Open(HistoryRetention keep = HistoryRetention.OneWeek, int max = 20, Func<byte[], string?>? read = null, string? folder = null, bool encrypts = true)
    {
        History history = new(folder, read);
        history.Load(keep, max, encrypts);
        open.Add(history);
        return history;
    }

    private static readonly byte[] Png = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3];
    private static Capture Read(string text, double days = 0) => new() { Source = CaptureSource.BrushOcr, Text = text, Timestamp = DateTimeOffset.Now.AddDays(-days) };
    private static Capture Shot(string path) => new() { Source = CaptureSource.BrushLasso, ImagePath = path, ImageSize = new(8, 8) };
    private string Index => Path.Combine(box.Home, "history.dat");

    [Fact]
    public void ItemsAreKeptLimitedAndPinned()
    {
        var history = Open(max: 2);
        history.Record(Read("stale", 8));
        Assert.Empty(history.Items); // too old on arrival
        history.Record(new() { Source = CaptureSource.MouseSelection, Text = "plain" });
        history.Record(new() { Source = CaptureSource.HistoryReplay, Text = "reopened" });
        Assert.Equal(["plain"], history.Items.Select(i => i.Text));

        var path = history.SavePicture(Png);
        var shot = Shot(path);
        history.Record(shot);
        history.SetPinned([shot.Id], true);
        foreach (var text in new[] { "alpha", "beta", "gamma" }) history.Record(Read(text));
        Assert.Equal(["gamma", "beta", null], history.Items.Select(i => i.Text)); // the pinned one does not count
        history.Save();

        var again = Open(max: 2);
        Assert.Equal(history.Items.Select(i => i.Id), again.Items.Select(i => i.Id));
        Assert.True(again.IsPinned(shot.Id));
        Assert.Equal((path, new Size(8, 8)), (again.Items[^1].ImagePath, again.Items[^1].ImageSize));
        Assert.All(again.Items, i => Assert.True(i.Origin is null && !i.IsEditable)); // it can never write into another app
        again.Delete([shot.Id]);
        Assert.False(File.Exists(path));

        again.Apply(HistoryRetention.Session, 2, true);
        Assert.False(File.Exists(Index));
        var orphan = again.SavePicture(Png);
        Assert.Empty(Open(HistoryRetention.Session).Items);
        Assert.False(File.Exists(orphan));
    }

    [Fact]
    public void TheSameSelectionTwiceIsOneItem()
    {
        var history = Open();
        Capture first = new() { Source = CaptureSource.MouseSelection, Text = "same", AppId = "a.exe" };
        history.Record(first);
        history.Record(first with { Id = Guid.NewGuid() });
        Assert.Single(history.Items);
        history.Record(first with { Id = Guid.NewGuid(), AppId = "b.exe" });
        history.Record(first with { Id = Guid.NewGuid(), AppId = "b.exe", Timestamp = first.Timestamp.AddSeconds(3) });
        Assert.Equal(3, history.Items.Count);
        history.SetText(first.Id, "corrected");
        Assert.Contains("corrected", history.CardOf(history.Find(first.Id)!).Title);
        history.Clear();
        Assert.Empty(history.Items);
    }

    [Fact]
    public void NothingIsReadableOnTheDisk()
    {
        const string secret = "sk-live-SECRET-ocr-text-42";
        var history = Open();
        history.Record(Read(secret));
        var path = history.SavePicture(Png);
        history.Record(Shot(path));
        history.Save();
        Assert.Equal(-1, File.ReadAllBytes(Index).AsSpan().IndexOf(Encoding.UTF8.GetBytes(secret)));
        Assert.True(CaptureFiles.IsEncrypted(path));
        Assert.Equal(Png, CaptureFiles.Read(path));
        Assert.Contains(secret, Open().Items.Select(i => i.Text));

        history.Apply(HistoryRetention.OneWeek, 20, false);
        SpinWait.SpinUntil(() => !CaptureFiles.IsEncrypted(path), 5000);
        Assert.Equal(Png, File.ReadAllBytes(path));
        Assert.Contains(secret, File.ReadAllText(Index));
        history.Apply(HistoryRetention.OneWeek, 20, true);
        SpinWait.SpinUntil(() => CaptureFiles.IsEncrypted(path), 5000);
        Assert.Equal(-1, File.ReadAllBytes(path).AsSpan().IndexOf(Png));
        Assert.DoesNotContain(secret, File.ReadAllText(Index));

        // A changed bit is noticed, and the file is kept for whoever can read it.
        var bytes = File.ReadAllBytes(Index);
        bytes[40] ^= 1;
        File.WriteAllBytes(Index, bytes);
        Assert.Empty(Open().Items);
        Assert.Single(Directory.GetFiles(box.Home, "history.unreadable-*"));
    }

    [Fact]
    public async Task AFileThatSomebodyReadsIsReplacedAMomentLater()
    {
        var path = Path.Combine(box.Home, "file");
        CaptureFiles.WriteWhole(path, [1]);
        Task write;
        using (File.OpenRead(path)) { write = Task.Run(() => CaptureFiles.WriteWhole(path, [2]), TestContext.Current.CancellationToken); await Task.Delay(120, TestContext.Current.CancellationToken); }
        await write;
        Assert.Equal([2], File.ReadAllBytes(path));
    }

    private sealed class LockedVault(ISecretVault inner) : ISecretVault
    {
        public bool IsLocked { get; set; } = true;
        private ISecretVault Open => IsLocked ? throw new InvalidOperationException("locked") : inner;
        public (byte[] Secret, string Host)? Read(string name) => Open.Read(name);
        public void Write(string name, byte[] secret, string host) => Open.Write(name, secret, host);
        public void Delete(string name) => Open.Delete(name);
    }

    [Fact]
    public void AStaleSettingCannotTurnAnEncryptedFileIntoPlainText()
    {
        var first = Open();
        first.Record(Read("private-token"));
        first.Save();
        var next = Open(encrypts: false);
        Assert.True(next.IsEncrypted);
        Assert.Equal("private-token", Assert.Single(next.Items).Text);
        next.Save();
        Assert.DoesNotContain("private-token", File.ReadAllText(Index));
        next.Apply(HistoryRetention.OneWeek, 20, false);
        Assert.Contains("private-token", File.ReadAllText(Index));
    }

    [Fact]
    public void WithoutTheKeyNothingIsWrittenOrLost()
    {
        var first = Open(HistoryRetention.Forever);
        first.Record(Read("old", 1));
        first.Save();
        var stray = Path.Combine(box.Home, "Captures", "capture-keep.png");
        Directory.CreateDirectory(Path.GetDirectoryName(stray)!);
        File.WriteAllBytes(stray, [1]);
        var before = File.ReadAllBytes(Index);

        LockedVault vault = new(Secrets.Vault);
        Secrets.Vault = vault;
        var second = Open(HistoryRetention.Forever);
        Assert.Empty(second.Items);
        Assert.True(second.IsBlocked);
        second.Record(Read("new"));
        second.Save();
        Assert.Equal(before, File.ReadAllBytes(Index));
        Assert.True(File.Exists(stray)); // the closed file may name it
        Assert.Throws<PopException>(() => second.Apply(HistoryRetention.Forever, 20, false));
        Assert.Throws<PopException>(() => second.Apply(HistoryRetention.Session, 20, true));
        Assert.Equal(before, File.ReadAllBytes(Index));
        var picture = second.SavePicture(Png);
        Assert.True(CaptureFiles.IsEncrypted(picture));
        Assert.Equal(Png, CaptureFiles.Read(picture));

        vault.IsLocked = false; // unlocked later: the old items come back behind the new one
        second.Save();
        Assert.False(second.IsBlocked);
        Assert.Equal(["new", "old"], second.Items.Select(i => i.Text));
        Assert.Equal(["new", "old"], Open(HistoryRetention.Forever).Items.Select(i => i.Text));

        // A picture sealed with SessionKey while the vault was locked must be re-encrypted with the real key once unlocked.
        vault.IsLocked = true;
        var tempPic = second.SavePicture(Png);
        second.Record(Shot(tempPic));
        second.Save();
        Assert.True(second.IsBlocked);
        vault.IsLocked = false;
        var realKey = Secrets.HistoryKey()!;
        Assert.True(CaptureFiles.NeedsRewrite(tempPic, realKey));
        second.Save();
        SpinWait.SpinUntil(() => !CaptureFiles.NeedsRewrite(tempPic, realKey), 5000);
        Assert.False(CaptureFiles.NeedsRewrite(tempPic, realKey));
        Assert.Equal(Png, CaptureFiles.Read(tempPic));
    }

    [Fact]
    public async Task ConcurrentHistoryKeyCreationProducesOneConsistentKey()
    {
        var keys = await Task.WhenAll(Enumerable.Range(0, 16).Select(_ => Task.Run(Secrets.HistoryKey)));
        Assert.All(keys, k => Assert.Equal(32, k!.Length));
        Assert.All(keys, k => Assert.Equal(keys[0], k));
    }

    [Fact]
    public void LoadingSessionHistoryInANonExistentFolderDoesNotFail()
    {
        var fresh = Path.Combine(box.Home, "brand-new-home");
        Assert.False(Directory.Exists(fresh));
        using var history = new History(fresh);
        history.Load(HistoryRetention.Session, 50, true);
        history.Apply(HistoryRetention.Session, 50, true);
        Assert.Empty(history.Items);
    }

    [Fact]
    public async Task SearchReadsScreenshotsAndForgetsWhatWasRedacted()
    {
        var history = Open(read: png => png.Length == Png.Length ? "—\nInvoice 4820\nTotal 12" : "");
        var path = history.SavePicture(Png);
        var shot = Shot(path);
        Capture link = new() { Source = CaptureSource.BrushOcr, Text = "https://example.com/a" };
        Capture both = new() { Source = CaptureSource.BrushOcr, Text = "Invoice", FallbackImagePath = path };
        history.Record(shot);
        history.Record(both);
        history.Record(link);
        async Task Settle() { for (var i = 0; i < 500 && history.ImageText(shot.Id) is null; i++) await Task.Delay(5); }
        await Settle();
        Assert.Null(history.ImageText(link.Id));
        Assert.Equal("Invoice 4820", history.CardOf(shot).Title);

        HistoryList list = new(history) { Query = "4820" };
        Assert.Equal([shot.Id], list.Visible.Select(i => i.Id));
        Assert.Equal("Invoice 4820", list.FoundInPicture(shot));
        list.Query = "TOTAL invoice";
        Assert.Equal([shot.Id], list.Visible.Select(i => i.Id));
        list.Query = "";
        Assert.Equal([link.Id, both.Id, shot.Id], list.Visible.Select(i => i.Id));
        history.SetPinned([shot.Id], true);
        Assert.Equal([shot.Id, link.Id, both.Id], list.Visible.Select(i => i.Id));
        var later = DateTimeOffset.Now.AddDays(2);
        Assert.Equal([2, 0, 0], new[] { HistoryRetention.OneDay, HistoryRetention.OneWeek, HistoryRetention.Forever }.Select(r => history.CountExpiring(r, later)));
        list.Filter = HistoryFilter.Link;
        Assert.Equal([link.Id], list.Visible.Select(i => i.Id));
        list.Filter = HistoryFilter.All;
        list.Checked.UnionWith([link.Id, shot.Id]);
        Assert.Equal([(shot.Id, 1), (link.Id, 2)], list.Numbers.Select(p => (p.Key, p.Value)));

        history.Save();
        Assert.Equal(-1, File.ReadAllBytes(Index).AsSpan().IndexOf("Invoice"u8));
        Assert.Equal("—\nInvoice 4820\nTotal 12", Open(read: _ => "again").ImageText(shot.Id));

        history.RedactingPath = path;
        Assert.True(history.IsBeingRedacted(shot) && history.IsBeingRedacted(both) && !history.IsBeingRedacted(link));
        history.RedactingPath = null;
        var redacted = history.SavePicture([.. Png, 9]);
        history.ReplaceRedacted(shot.Id, path, redacted, null, new(4, 4));
        Assert.False(File.Exists(path));
        await Settle();
        Assert.Equal("", history.ImageText(shot.Id)); // the redacted picture was read again
        var copy = history.Find(both.Id)!;
        Assert.Equal((null, redacted, redacted, CaptureSource.BrushLasso), (copy.Text, copy.ImagePath, copy.FallbackImagePath, copy.Source));
        history.Apply(HistoryRetention.OneWeek, 20, false);
        Assert.DoesNotContain("Invoice", File.ReadAllText(Index));
    }

    [Fact]
    public void APictureInUseStaysUntilItsWindowIsClosed()
    {
        var history = Open();
        var shot = Shot(history.SavePicture(Png));
        history.Record(shot);
        history.Hold(shot.ImagePath!);
        history.Hold(shot.ImagePath!);
        history.Delete([shot.Id]);
        history.Release(shot.ImagePath!);
        Assert.True(File.Exists(shot.ImagePath));
        history.Release(shot.ImagePath!);
        Assert.False(File.Exists(shot.ImagePath));
        // A changed file must not make the app delete something elsewhere.
        var mine = Path.Combine(box.Home, "mine.txt");
        File.WriteAllText(mine, "x");
        history.Hold(mine);
        history.Release(mine);
        Assert.True(File.Exists(mine));
    }

    [Fact]
    public void RowsAreChosenLikeInAnyList()
    {
        var history = Open();
        for (var i = 0; i < 5; i++) history.Record(Read($"item {i}"));
        var ids = history.Items.Select(i => i.Id).ToList();
        HistoryList list = new(history);
        Assert.Equal(ids[1..4], HistoryList.Range(ids[3], ids[1], ids));
        Assert.Equal(ids[0], list.Focused?.Id);
        list.Move(1, false);
        list.Move(1, false);
        Assert.Equal(ids[1], list.Focus);
        list.Move(9, true);
        Assert.Equal([ids[1], ids[4]], list.Targets.Select(i => i.Id));
        list.Checked.Clear();
        list.Click(ids[0], false, false);
        list.Click(ids[2], false, true);
        Assert.Equal(ids[..3], list.Targets.Select(i => i.Id));
        list.Click(ids[1], true, false);
        Assert.Equal([ids[0], ids[2]], list.Targets.Select(i => i.Id));
        list.Query = "item 4";
        Assert.Equal([ids[0]], list.Targets.Select(i => i.Id)); // the hidden one is left alone
        list.Query = "nothing";
        list.Checked.Clear();
        Assert.Empty(list.Targets);
    }

    [Fact]
    public void ASearchThroughManyLongTextsIsQuick()
    {
        var history = Open(HistoryRetention.Forever, 2000);
        var filler = string.Concat(Enumerable.Repeat("Größe und Maß, 这是一段普通的文字。 ", 60));
        for (var i = 0; i < 2000; i++) history.Record(Read($"note {i} {filler}"));
        HistoryList list = new(history) { Query = "note 1999" };
        Assert.Single(list.Visible); // builds the index
        var watch = System.Diagnostics.Stopwatch.StartNew();
        list.Query = "grosse 1500";
        Assert.Empty(list.Visible);
        list.Query = "große 1500";
        Assert.Single(list.Visible);
        Assert.True(watch.ElapsedMilliseconds < 400, $"{watch.ElapsedMilliseconds} ms");
        history.Save();
        Assert.Equal(2000, Open(HistoryRetention.Forever, 2000).Items.Count);
        Check.In(AppLanguage.English, () =>
        {
            Assert.Equal("cafe creme", History.Fold("Café CRÈME"));
            Assert.StartsWith("Extracted Text · ", history.CardOf(Read("x")).Details);
            Assert.Equal("a b", history.CardOf(Read("  a \n\n b ")).Title);
            Assert.Equal("a\nb", history.CardOf(Read("  a \n\n b ")).LongTitle);
        });
    }

    [Fact]
    public void TheListOpensUnderThePointerAndStaysOnTheScreen()
    {
        Rectangle area = new(0, 0, 1440, 900);
        Size size = new(820, 540);
        var frame = HistoryList.Frame(new(700, 400), size, area, 1);
        Assert.True(frame.Contains(700, 400));
        Assert.InRange(400 - frame.Top, 60, 120); // near the first rows, not in the middle
        Assert.True(area.Contains(HistoryList.Frame(new(1430, 890), size, area, 1)));
        Assert.True(area.Contains(HistoryList.Frame(new(2, 2), size, area, 1)));
        Assert.True(HistoryList.Frame(new(700, 400), new(1640, 1080), new(0, 0, 2880, 1800), 2).Contains(700, 400));
    }

    [Fact]
    public void TheTimeOfAnItemIsSaidLikeAPersonWould() => Check.In(AppLanguage.English, () =>
    {
        DateTimeOffset now = new(2026, 7, 14, 15, 0, 0, TimeZoneInfo.Local.GetUtcOffset(new DateTime(2026, 7, 14, 15, 0, 0)));
        Assert.Equal("Just now", History.Ago(now.AddSeconds(-20), now));
        Assert.Equal("Just now", History.Ago(now.AddSeconds(5), now)); // the clock was set back
        Assert.Equal("5m ago", History.Ago(now.AddMinutes(-5.5), now));
        Assert.Contains("10", History.Ago(now.AddHours(-5), now));
        Assert.Equal("Yesterday", History.Ago(now.AddHours(-20), now));
        Assert.Equal("Jul 1", History.Ago(now.AddDays(-13), now));
    });
}
