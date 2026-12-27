using System.Drawing;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PopAllInOne;

/// Everything that was selected or captured, newest first. Apps where the bar is off, password managers among them, never get here.
///
/// ponytail: one file, written whole two seconds after the last change. A crash loses those two seconds. Write per item if a history of 2000 long texts gets slow.
public sealed class History : IDisposable
{
    private sealed record Entry
    {
        public required Guid Id { get; init; }
        public required DateTimeOffset Timestamp { get; init; }
        public CaptureSource Source { get; init; }
        public string? Text { get; init; }
        /// File names only: a changed file must not make the app read or delete something elsewhere.
        public string? Image { get; init; }
        public Size? ImageSize { get; init; }
        public string? Fallback { get; init; }
        public Size? FallbackSize { get; init; }
        public string? QrCode { get; init; }
        public string? AppId { get; init; }
        public string? AppName { get; init; }
        public string? ImageText { get; init; }
        public bool IsPinned { get; init; }
    }

    /// How an item is shown and found.
    public sealed record Card(string Title, string LongTitle, string Details, Uri? Link, string Folded);

    private static ReadOnlySpan<byte> Header => "PAIOHIS1"u8;

    private readonly string folder;
    private readonly string pictures;
    private readonly Func<byte[], string?>? readText;
    /// Guards the lists. `writing` guards the file; where both are needed, it comes first.
    private readonly Lock gate = new();
    private readonly Lock writing = new();
    private readonly Timer timer;
    private readonly Timer expiry;
    private readonly Dictionary<Guid, Card> cards = [];
    private readonly Dictionary<Guid, string> imageTexts = [];
    private readonly HashSet<Guid> pinned = [];
    private readonly Dictionary<string, int> inUse = [];
    private List<Capture> items = [];
    private bool isChanged, isReading, isEncrypted = true;
    /// The file could not be opened because Windows did not give out the key. It is not touched until it can be.
    private bool isLocked;
    private HistoryRetention retention;
    private int maxItems = 50;

    /// `readText` reads the words in a screenshot for the search. It must work on this computer: a picture is never sent away only to be found again.
    public History(string? folder = null, Func<byte[], string?>? readText = null)
    {
        this.folder = folder ?? AppPaths.Root;
        pictures = Path.Combine(this.folder, "Captures");
        this.readText = readText;
        timer = new(_ => Save());
        expiry = new(_ => Trim(), null, TimeSpan.FromMinutes(10), TimeSpan.FromMinutes(10));
    }

    private string FilePath => Path.Combine(folder, "history.dat");

    /// On any thread.
    public event Action? Changed;
    /// Grows with every change, so that a list knows whether to look again.
    public int Revision { get; private set; }
    /// Encryption is on, but there is no key. The history stays in memory and is never written as it is.
    public bool IsBlocked { get; private set; }
    public bool IsEncrypted { get { lock (gate) return isEncrypted; } }
    /// The picture that is being redacted. Nothing may take it out of the app meanwhile.
    public string? RedactingPath { get; set; }

    public IReadOnlyList<Capture> Items { get { lock (gate) return [.. items]; } }
    public bool IsPinned(Guid id) { lock (gate) return pinned.Contains(id); }
    public string? ImageText(Guid id) { lock (gate) return imageTexts.GetValueOrDefault(id); }
    public Capture? Find(Guid id) { lock (gate) return items.Find(i => i.Id == id); }
    public bool IsBeingRedacted(Capture item) => RedactingPath is { } path && (item.ImagePath == path || item.FallbackImagePath == path);

    // MARK: Start and settings

    public void Load(HistoryRetention retention, int maxItems, bool isEncrypted)
    {
        lock (writing) lock (gate)
        {
            (this.retention, this.maxItems, this.isEncrypted) = (retention, maxItems, isEncrypted);
            if (retention.IsKeptOnDisk()) Read();
            else Forget();
            RemoveStrayPictures();
        }
        Trim();
        Touch();
        ReadPictures();
        Task.Run(RewritePictures); // the ones that could not be changed last time
    }

    public void Apply(HistoryRetention retention, int maxItems, bool isEncrypted)
    {
        bool hasChanged, isRewrite;
        lock (gate)
        {
            isRewrite = isEncrypted != this.isEncrypted;
            hasChanged = isRewrite || retention != this.retention || maxItems != this.maxItems;
            if (isLocked && (isRewrite || !retention.IsKeptOnDisk())) throw new PopException(L("History is locked. Its encryption and storage cannot be changed yet.", "历史记录已锁定，暂时无法更改加密和存储设置。"));
            (this.retention, this.maxItems, this.isEncrypted) = (retention, maxItems, isEncrypted);
        }
        if (!hasChanged) return;
        if (!retention.IsKeptOnDisk()) { lock (writing) DeleteFile(); }
        else Touch();
        Trim();
        if (isRewrite) Task.Run(RewritePictures);
        Save();
    }

    private void Read()
    {
        if (!File.Exists(FilePath)) return;
        List<Entry>? entries = null;
        try
        {
            var file = File.ReadAllBytes(FilePath);
            if (file.AsSpan().StartsWith(Header))
            {
                // A stale settings file must never silently downgrade a previously encrypted index.
                // The only opt-out is an explicit change through Apply while the index is unlocked.
                isEncrypted = true;
                if (Secrets.HistoryKey() is not { } key) { isLocked = IsBlocked = true; return; }
                file = Sealed.Open(file, key, Header);
            }
            entries = JsonSerializer.Deserialize<List<Entry>>(file, Json.Options);
        }
        catch (Exception error) when (error is JsonException or CryptographicException)
        {
            // Another key, or a damaged disk. It is kept for whoever can still read it.
            File.Move(FilePath, Path.Combine(folder, $"history.unreadable-{DateTime.Now:yyyyMMdd-HHmmss}.dat"), true);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { isEncrypted = true; isLocked = IsBlocked = true; return; }
        (isLocked, IsBlocked) = (false, false);
        // What was captured while the file was closed is newer than all of it.
        var known = items.Select(i => i.Id).ToHashSet();
        foreach (var e in entries ?? [])
        {
            if (!known.Add(e.Id)) continue;
            items.Add(new Capture
            {
                Id = e.Id, Timestamp = e.Timestamp, Source = e.Source, Text = e.Text, ImagePath = PathOf(e.Image), ImageSize = e.ImageSize, FallbackImagePath = PathOf(e.Fallback),
                FallbackImageSize = e.FallbackSize, QrCode = e.QrCode, AppId = e.AppId, AppName = e.AppName
            });
            if (e.IsPinned) pinned.Add(e.Id);
            if (e.ImageText is not null) imageTexts[e.Id] = e.ImageText;
        }
        items = [.. items.Where(i => i.ImagePath is not null || !string.IsNullOrEmpty(i.Text)).OrderByDescending(i => i.Timestamp)];
    }

    private string? PathOf(string? name) => name is null || name != Path.GetFileName(name) || !File.Exists(Path.Combine(pictures, name)) ? null : Path.Combine(pictures, name);

    /// Leaves nothing on the disk.
    private void Forget()
    {
        items.Clear(); cards.Clear(); imageTexts.Clear(); pinned.Clear();
        DeleteFile();
    }

    private void DeleteFile()
    {
        try { if (File.Exists(FilePath)) File.Delete(FilePath); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }

    // MARK: Saving

    private void Touch()
    {
        lock (gate) { isChanged = true; Revision++; }
        timer.Change(TimeSpan.FromSeconds(2), Timeout.InfiniteTimeSpan);
        Changed?.Invoke();
    }

    /// Writes what has changed. Safe to call at any time.
    public void Save()
    {
        var unlocked = false;
        lock (writing)
        {
            List<Entry> entries;
            byte[]? key = null;
            lock (gate)
            {
                if (!isChanged || !retention.IsKeptOnDisk()) return;
                var wasBlocked = IsBlocked;
                if (isLocked) { Read(); if (isLocked) return; }
                if (isEncrypted && (key = Secrets.HistoryKey()) is null) { IsBlocked = true; return; }
                unlocked = wasBlocked;
                IsBlocked = false;
                isChanged = false;
                entries = [.. items.Select(i => new Entry
                {
                    Id = i.Id, Timestamp = i.Timestamp, Source = i.Source, Text = i.Text, Image = Path.GetFileName(i.ImagePath), ImageSize = i.ImageSize, Fallback = Path.GetFileName(i.FallbackImagePath),
                    FallbackSize = i.FallbackImageSize, QrCode = i.QrCode, AppId = i.AppId, AppName = i.AppName, ImageText = imageTexts.GetValueOrDefault(i.Id), IsPinned = pinned.Contains(i.Id)
                })];
            }
            var json = JsonSerializer.SerializeToUtf8Bytes(entries, Json.Compact);
            try { CaptureFiles.WriteWhole(FilePath, key is null ? json : Sealed.Seal(json, key, Header)); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                lock (gate) isChanged = true; // tried again with the next change, and when the app ends
            }
        }
        if (unlocked) Task.Run(RewritePictures);
    }

    /// When the app ends.
    public void Dispose()
    {
        timer.Dispose();
        expiry.Dispose();
        if (retention.IsKeptOnDisk()) { Trim(); Save(); }
        else lock (writing) lock (gate) { inUse.Clear(); Forget(); RemoveStrayPictures(); }
    }

    public long BytesOnDisk() => new DirectoryInfo(folder).Exists
        ? new DirectoryInfo(folder).EnumerateFiles("history*").Concat(Directory.Exists(pictures) ? new DirectoryInfo(pictures).EnumerateFiles() : []).Sum(f => f.Length) : 0;

    // MARK: Pictures

    private byte[]? PictureKey => isEncrypted ? Secrets.HistoryKey() ?? CaptureFiles.SessionKey : null;

    public string SavePicture(byte[] png)
    {
        var path = Path.Combine(pictures, $"capture-{Guid.NewGuid():N}.png");
        CaptureFiles.Write(path, png, PictureKey);
        return path;
    }

    /// A card or a pinned window shows this file: deleting the item leaves it there until the window is closed.
    public void Hold(string path) { lock (gate) inUse[path] = inUse.GetValueOrDefault(path) + 1; }

    public void Release(string path)
    {
        lock (gate)
        {
            if (inUse.GetValueOrDefault(path) > 1) { inUse[path]--; return; }
            inUse.Remove(path);
            DeleteIfUnused(path);
        }
    }

    private void DeleteIfUnused(string? path)
    {
        if (path is null || inUse.ContainsKey(path) || Path.GetDirectoryName(path) != pictures || items.Any(i => i.ImagePath == path || i.FallbackImagePath == path)) return;
        try { File.Delete(path); } catch (Exception error) when (error is IOException or UnauthorizedAccessException) { } // swept at the next start
    }

    private void RemoveStrayPictures()
    {
        if (isLocked || !Directory.Exists(pictures)) return; // the closed file may name them
        foreach (var file in Directory.GetFiles(pictures)) DeleteIfUnused(file);
    }

    private void RewritePictures()
    {
        List<string> files;
        lock (gate) files = [.. items.SelectMany(i => new[] { i.ImagePath, i.FallbackImagePath }).OfType<string>().Distinct()];
        foreach (var path in files)
        {
            // The gate keeps a deletion from coming between reading and writing.
            lock (gate)
            {
                var key = PictureKey;
                try { if (File.Exists(path) && CaptureFiles.NeedsRewrite(path, key)) CaptureFiles.Write(path, CaptureFiles.Read(path), key); }
                catch (Exception error) when (error is IOException or CryptographicException or UnauthorizedAccessException) { }
            }
        }
    }

    /// Reads the words in new screenshots, one after the other.
    private void ReadPictures()
    {
        lock (gate) { if (isReading || readText is null) return; isReading = true; }
        Task.Run(() =>
        {
            while (true)
            {
                Capture? next;
                lock (gate)
                {
                    next = items.Find(i => i.Kind == PayloadKind.Image && !imageTexts.ContainsKey(i.Id));
                    if (next is null) { isReading = false; return; }
                }
                var text = "";
                try { text = readText!(CaptureFiles.Read(next.ImagePath!)) ?? ""; }
                catch (Exception) { } // an empty text means "read, nothing found", so that it is not tried forever
                lock (gate)
                {
                    // It may have been redacted or deleted meanwhile: only text of the picture that is there now is kept.
                    if (items.Find(i => i.Id == next.Id)?.ImagePath != next.ImagePath) continue;
                    imageTexts[next.Id] = text;
                    cards.Remove(next.Id);
                }
                Touch();
            }
        });
    }

    // MARK: Changes

    public void Record(Capture item)
    {
        if (item.Source == CaptureSource.HistoryReplay) return; // opening an old item is not a new capture
        lock (gate)
        {
            // The same text twice within a moment is one selection that was read twice.
            if (item.Kind == PayloadKind.Text && items.FirstOrDefault() is { Kind: PayloadKind.Text } last && last.Id != item.Id && last.Text == item.Text && last.AppId == item.AppId
                && (item.Timestamp - last.Timestamp).Duration() < TimeSpan.FromSeconds(2.5)) return;
            items.RemoveAll(i => i.Id == item.Id);
            items.Insert(0, item);
            cards.Remove(item.Id);
        }
        Trim();
        Touch();
        ReadPictures();
        Task.Run(RewritePictures); // the ones that could not be changed last time
    }

    private void Edit(Predicate<Capture> which, Func<Capture, Capture> edit)
    {
        lock (gate)
            for (var i = 0; i < items.Count; i++)
                if (which(items[i])) { items[i] = edit(items[i]); cards.Remove(items[i].Id); }
        Touch();
    }

    /// Text that the user corrected in the card.
    public void SetText(Guid id, string text) => Edit(i => i.Id == id, i => i with { Text = text });
    public void SetQrCode(string imagePath, string code) => Edit(i => i.ImagePath == imagePath, i => i with { QrCode = code });

    /// After this, nothing of the picture as it was before is left: not in other items, not as text that was read from it, not on the disk.
    public void ReplaceRedacted(Guid id, string? oldPath, string newPath, string? qrCode, Size size)
    {
        lock (gate)
        {
            HashSet<string> stale = oldPath is null ? [] : [oldPath];
            for (var i = 0; i < items.Count; i++)
            {
                var item = items[i];
                if (item.Id != id && (oldPath is null || item.ImagePath != oldPath && item.FallbackImagePath != oldPath)) continue;
                if (item.ImagePath is { } image) stale.Add(image);
                if (item.FallbackImagePath is { } fallback) stale.Add(fallback);
                items[i] = item with
                {
                    ImagePath = newPath, ImageSize = size, Text = null, QrCode = qrCode, Source = item.Source == CaptureSource.BrushOcr ? CaptureSource.BrushLasso : item.Source,
                    FallbackImagePath = item.FallbackImagePath is null ? null : newPath, FallbackImageSize = item.FallbackImagePath is null ? null : size
                };
                imageTexts.Remove(item.Id);
                cards.Remove(item.Id);
            }
            stale.Remove(newPath);
            foreach (var path in stale) DeleteIfUnused(path);
        }
        Touch();
        Save(); // at once: the words that were covered are still in the file
        ReadPictures();
    }

    public void Delete(IEnumerable<Guid> ids)
    {
        var gone = ids.ToHashSet();
        if (gone.Count == 0) return;
        Remove(i => gone.Contains(i.Id));
        Save();
    }

    private bool Remove(Predicate<Capture> which)
    {
        lock (gate)
        {
            var removed = items.FindAll(which);
            if (removed.Count == 0) return false;
            items = [.. items.Except(removed)];
            foreach (var item in removed)
            {
                pinned.Remove(item.Id); imageTexts.Remove(item.Id); cards.Remove(item.Id);
                DeleteIfUnused(item.ImagePath);
                DeleteIfUnused(item.FallbackImagePath);
            }
        }
        Touch();
        return true;
    }

    /// Pinned items outlive both the time and the number.
    public void SetPinned(IEnumerable<Guid> ids, bool isPinned)
    {
        lock (gate)
            foreach (var id in ids.Where(id => items.Exists(i => i.Id == id)).ToList()) if (isPinned) pinned.Add(id); else pinned.Remove(id);
        if (!isPinned) Trim();
        Touch();
    }

    public void Clear(bool includesPinned = false) => Delete(Items.Select(i => i.Id).Where(id => includesPinned || !IsPinned(id)));

    /// Removes what is too old, then what is too much.
    public bool Trim(DateTimeOffset? now = null)
    {
        HashSet<Guid> gone;
        lock (gate)
        {
            var oldest = (now ?? DateTimeOffset.Now) - retention.MaxAge();
            var loose = items.Where(i => !pinned.Contains(i.Id)).ToList();
            gone = [.. loose.Where(i => i.Timestamp < oldest).Concat(loose.Where(i => !(i.Timestamp < oldest)).Skip(maxItems)).Select(i => i.Id)];
        }
        return gone.Count > 0 && Remove(i => gone.Contains(i.Id));
    }

    /// How many items a shorter time would delete at once, to say so before the user picks it.
    public int CountExpiring(HistoryRetention under, DateTimeOffset? now = null)
    {
        var oldest = (now ?? DateTimeOffset.Now) - under.MaxAge();
        lock (gate) return items.Count(i => !pinned.Contains(i.Id) && i.Timestamp < oldest);
    }

    // MARK: Showing and finding

    public Card CardOf(Capture item)
    {
        lock (gate)
        {
            if (cards.TryGetValue(item.Id, out var known)) return known;
            return cards[item.Id] = Describe(item, imageTexts.GetValueOrDefault(item.Id));
        }
    }

    /// After the language of the app was changed.
    public void Relabel() { lock (gate) { cards.Clear(); Revision++; } Changed?.Invoke(); }

    public static string KindLabel(Capture item) => item.Source switch
    {
        CaptureSource.BrushOcr => L("Extracted Text", "涂抹取字"),
        CaptureSource.BrushLasso => L("Screenshot", "圈选截图"),
        CaptureSource.MouseSelection => L("Selected Text", "鼠标划词"),
        CaptureSource.KeyboardSelection => L("Keyboard Selection", "键盘划词"),
        _ => item.Kind == PayloadKind.Image ? L("Screenshot", "截图") : L("Text", "文字")
    };

    /// The first line of a screenshot with at least two letters or digits. "Screenshot" on every row would tell nothing apart.
    internal static string? Heading(string? imageText) => TextTransformations.Lines(TextTransformations.Head(imageText, 600)).Select(l => l.Trim()).FirstOrDefault(l => l.Count(char.IsLetterOrDigit) >= 2) is { } line ? TextTransformations.Head(line, 80) : null;

    private static Card Describe(Capture item, string? imageText)
    {
        var isImage = item.Kind == PayloadKind.Image;
        var heading = isImage ? Heading(imageText) : null;
        var head = TextTransformations.Head(item.Text, 1600);
        var title = heading ?? (isImage ? item.Summary : TextTransformations.Head(string.Join(' ', TextTransformations.Head(head, 600).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)), 160) is { Length: > 0 } line ? line : L("Empty", "空内容"));
        var longTitle = isImage ? title : TextTransformations.Head(string.Join('\n', TextTransformations.Lines(head).Select(l => l.Trim()).Where(l => l.Length > 0).Take(12)), 600) is { Length: > 0 } lines ? lines : title;
        var details = new[]
        {
            isImage && heading is null ? null : KindLabel(item), item.AppName, !isImage && item.Text is { } text ? L($"{new StringInfo(text).LengthInTextElements} chars", $"{new StringInfo(text).LengthInTextElements} 字") : null,
            isImage && item.ImageSize is { Width: > 0 } size ? $"{size.Width}×{size.Height}" : null
        }.Where(part => !string.IsNullOrEmpty(part));
        var labels = item.Source switch
        {
            CaptureSource.BrushOcr => "Extracted Text OCR 涂抹取字 涂抹识字",
            CaptureSource.BrushLasso => "Screenshot 圈选截图 画圈截图",
            CaptureSource.MouseSelection => "Selected Text 鼠标划词",
            CaptureSource.KeyboardSelection => "Keyboard Selection 键盘划词",
            _ => isImage ? "Screenshot 截图" : "Text 文字"
        };
        return new(title, longTitle, string.Join(" · ", details), LinkIn(isImage ? null : item.Text) ?? LinkIn(item.QrCode), Fold(string.Join('\n', labels, item.Text, item.AppName, item.QrCode, imageText)));
    }

    private static Uri? LinkIn(string? text) => text is { Length: < 2048 } && text.Trim() is var link && !link.Contains('\n') && Uri.TryCreate(link, UriKind.Absolute, out var uri)
        && (uri.Scheme is "http" or "https" && uri.Host.Length > 0 || uri.Scheme == "mailto") ? uri : null;

    /// "5m ago", the time for today, else the day.
    public static string Ago(DateTimeOffset then, DateTimeOffset? now = null)
    {
        var (when, today) = (then.ToLocalTime(), (now ?? DateTimeOffset.Now).ToLocalTime());
        return (today - when) switch
        {
            { TotalSeconds: < 60 } => L("Just now", "刚刚"),
            { TotalMinutes: < 60 and var minutes } => L($"{(int)minutes}m ago", $"{(int)minutes} 分钟前"),
            _ when when.Date == today.Date => when.ToString("t", Culture),
            _ when when.Date == today.Date.AddDays(-1) => L("Yesterday", "昨天"),
            _ => when.ToString(L("MMM d", "M月d日"), Culture)
        };
    }

    /// Small letters without accents, for comparing.
    public static string Fold(string text)
    {
        var folded = text.ToLowerInvariant();
        return Ascii.IsValid(folded) ? folded : string.Concat(folded.Normalize(NormalizationForm.FormD).Where(c => CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark)).Normalize(NormalizationForm.FormC);
    }
}

public enum HistoryFilter { All, Text, Image, Link, Pinned }

/// What the history window shows: the search, the filter, and which rows are chosen.
public sealed class HistoryList(History history)
{
    private (int Revision, string Query, HistoryFilter Filter) shown = (-1, "", HistoryFilter.All);
    private IReadOnlyList<Capture> visible = [];
    private Guid? rangeStart;

    public string Query { get; set; } = "";
    public HistoryFilter Filter { get; set; }
    public Guid? Focus { get; set; }
    public HashSet<Guid> Checked { get; } = [];

    public static string Title(HistoryFilter filter) => filter switch
    {
        HistoryFilter.Text => L("Text", "文字"), HistoryFilter.Image => L("Images", "图片"), HistoryFilter.Link => L("Links", "链接"), HistoryFilter.Pinned => L("Pinned", "置顶"), _ => L("All", "全部")
    };

    /// Pinned rows first, then the others, each newest first.
    public IReadOnlyList<Capture> Visible
    {
        get
        {
            var now = (history.Revision, Query.Trim(), Filter);
            if (now == shown) return visible;
            var words = History.Fold(now.Item2).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
            shown = now;
            return visible = [.. history.Items.Where(i => Filter switch
                {
                    HistoryFilter.Text => i.Kind == PayloadKind.Text, HistoryFilter.Image => i.Kind == PayloadKind.Image, HistoryFilter.Link => history.CardOf(i).Link is not null, HistoryFilter.Pinned => history.IsPinned(i.Id), _ => true
                })
                .Where(i => words.All(w => history.CardOf(i).Folded.Contains(w, StringComparison.Ordinal))).OrderBy(i => !history.IsPinned(i.Id))];
        }
    }

    /// The line in a screenshot that the search found, so that a hit inside a picture explains itself.
    public string? FoundInPicture(Capture item)
    {
        var words = History.Fold(Query).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (words.Length == 0 || item.Kind != PayloadKind.Image || history.ImageText(item.Id) is not { } text) return null;
        var lines = TextTransformations.Lines(text).Select(l => l.Trim()).ToList();
        return (lines.Find(l => words.All(History.Fold(l).Contains)) ?? lines.Find(l => words.Any(History.Fold(l).Contains))) is { } line ? TextTransformations.Head(line, 80) : null;
    }

    /// 1, 2, 3… for the checked rows, in the order in which they are joined. Empty for fewer than two.
    public IReadOnlyDictionary<Guid, int> Numbers => Checked.Count < 2 ? new Dictionary<Guid, int>() : Visible.Where(i => Checked.Contains(i.Id)).Index().ToDictionary(p => p.Item.Id, p => p.Index + 1);

    public Capture? Focused => Visible.FirstOrDefault(i => i.Id == Focus) ?? Visible.FirstOrDefault();

    /// What an action applies to. A checked row that the search hides is left alone.
    public IReadOnlyList<Capture> Targets => Checked.Count > 0 ? [.. Visible.Where(i => Checked.Contains(i.Id))] : Focused is { } one ? [one] : [];

    public void Click(Guid id, bool isControl, bool isShift)
    {
        if (isShift && (rangeStart ?? Focus) is { } start) Checked.UnionWith(Range(start, id, [.. Visible.Select(i => i.Id)]));
        else if (isControl) Toggle(id);
        Focus = id;
        if (!isShift) rangeStart = id;
    }

    public void Toggle(Guid id)
    {
        if (!Checked.Remove(id)) Checked.Add(id);
        rangeStart = id;
    }

    public void Move(int by, bool extends)
    {
        if (Visible.Count == 0) return;
        var at = Visible.Index().FirstOrDefault(p => p.Item.Id == Focus, (-1, null!)).Index;
        var next = Visible[Math.Clamp(at + by, 0, Visible.Count - 1)].Id;
        if (extends) Checked.UnionWith([Focus ?? Visible[0].Id, next]);
        Focus = next;
    }

    /// Where the window opens: with the first row right under the pointer, where the eyes already are, and all of it on the screen. In pixels.
    public static Rectangle Frame(Point pointer, Size size, Rectangle area, double scale) =>
        Rectangle.Round(BarPlacement.Into(new(pointer.X - (int)((BarPlacement.Margin + 150) * scale), pointer.Y - (int)((BarPlacement.Margin + 78) * scale), size.Width, size.Height), area));

    /// All rows between two, whichever is above.
    internal static IEnumerable<Guid> Range(Guid a, Guid b, List<Guid> ids) => (ids.IndexOf(a), ids.IndexOf(b)) is ( >= 0 and var i, >= 0 and var j) ? ids[Math.Min(i, j)..(Math.Max(i, j) + 1)] : [b];
}
