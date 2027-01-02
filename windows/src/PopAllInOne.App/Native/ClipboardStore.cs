using System.Diagnostics;
using System.Text;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.System.Memory;
using Windows.Win32.UI.WindowsAndMessaging;
using static Windows.Win32.System.Ole.CLIPBOARD_FORMAT;

namespace PopAllInOne.App;

/// What was on the clipboard, format by format.
internal sealed record ClipboardContents(IReadOnlyList<(uint Format, byte[] Data)> Formats);

/// The clipboard as bytes. The methods can be called from any thread and never show anything.
internal sealed class ClipboardStore
{
    /// More than a screenshot of three large monitors needs.
    private const int MaxBytes = 128 << 20;

    // Clipboard managers and the clipboard history of Windows look for these.
    private static readonly uint Excluded = Format("ExcludeClipboardContentFromMonitorProcessing"), ViewerIgnore = Format("Clipboard Viewer Ignore"),
        InHistory = Format("CanIncludeInClipboardHistory"), InCloud = Format("CanUploadToCloudClipboard");
    private static readonly uint Html = Format("HTML Format"), Rtf = Format("Rich Text Format"), Png = Format("PNG"), WebData = Format("Chromium Web Custom MIME Data Format");
    /// Says that the marks for the history come from us and not from an app with a secret.
    private static readonly uint Own = Format("PopAllInOne");
    /// Handles that only mean something to the program that made them.
    private static readonly HashSet<uint> Private = [Format("DataObject"), Format("Ole Private Data"), Format("FileContents"), (uint)CF_BITMAP, (uint)CF_METAFILEPICT, (uint)CF_PALETTE, (uint)CF_ENHMETAFILE, (uint)CF_OWNERDISPLAY];
    private static readonly uint VirtualFiles = Format("FileGroupDescriptorW");

    private readonly InputThread input;
    private readonly Lock gate = new();
    private sealed record Promise(byte[] Text, Action<int> WasRead);
    /// Not under the lock: reading our own promise asks the thread of the window while the lock is held.
    private volatile Promise? promise;
    /// What is on the clipboard in this version is all there.
    private uint complete;

    /// How long an app gets to finish its copy, in milliseconds.
    internal int Patience { get; init; } = 400;

    public ClipboardStore(InputThread input)
    {
        this.input = input;
        input.ClipboardWanted += Deliver;
    }

    /// Changes with every change of the clipboard.
    public uint Version => PInvoke.GetClipboardSequenceNumber();
    public bool IsEmpty => PInvoke.CountClipboardFormats() == 0;
    /// What is on it now was put there by this app.
    public bool IsOurs => PInvoke.GetClipboardOwner() == input.Window;
    public bool HasFiles => Has((uint)CF_HDROP);
    public bool HasFormatting => Has(Html) || Has(Rtf);

    /// Another app does not want this to be seen, as password managers do.
    public bool IsConcealed => !Has(Own) && (Has(Excluded) || Has(ViewerIgnore) || Reading(() => IsZero(InHistory) || IsZero(InCloud)));

    /// Code editors copy the whole line when nothing is selected, and say so here.
    public bool IsLineWithoutSelection => Has(WebData) && Reading(() => Get(WebData) is { } data && data.AsSpan().IndexOf(Encoding.Unicode.GetBytes("\"isFromEmptySelection\":true")) >= 0);

    public string? Text => Reading(() => Get((uint)CF_UNICODETEXT) is { } data ? TextIn(data) : null);

    /// The files on it, one path in each line.
    public string? Files => Reading(() =>
    {
        // A header of 20 bytes says where the names begin. They end with a zero each.
        if (Get((uint)CF_HDROP) is not { Length: > 20 } data || BitConverter.ToInt32(data, 16) == 0) return null;
        return string.Join('\n', Encoding.Unicode.GetString(data.AsSpan(Math.Clamp(BitConverter.ToInt32(data), 20, data.Length))).Split('\0').TakeWhile(p => p.Length > 0));
    });

    /// Everything on it, to put it back later. Null when some of it could not be put back.
    public ClipboardContents? Take()
    {
        if (IsEmpty) return new([]);
        if (Has(VirtualFiles) || Has((uint)CF_OWNERDISPLAY) || PInvoke.IsHungAppWindow(PInvoke.GetClipboardOwner())) return null;
        return Reading(() =>
        {
            var formats = new List<(uint, byte[])>();
            var (size, hasPicture) = (0L, false);
            for (var format = PInvoke.EnumClipboardFormats(0); format != 0; format = PInvoke.EnumClipboardFormats(format))
            {
                var isPicture = format is (uint)CF_DIB or (uint)CF_DIBV5;
                // Windows makes one kind of picture from the other. The first is the one the app gave.
                if (Private.Contains(format) || format is >= 0x80 and <= 0x8E or >= 0x200 and <= 0x3FF || isPicture && hasPicture) continue;
                if (Get(format) is not { } data) continue;
                if ((size += data.Length) > MaxBytes) return null;
                formats.Add((format, data));
                hasPicture |= isPicture;
            }
            return formats.Count > 0 ? new ClipboardContents(formats) : null;
        });
    }

    /// Puts it back, out of the clipboard history, where it already is.
    public bool Restore(ClipboardContents contents) => Write([.. contents.Formats.Where(f => f.Format != InHistory && f.Format != InCloud && f.Format != Own), .. contents.Formats.Count == 0 ? Array.Empty<(uint, byte[])>() : [(InHistory, new byte[4]), (InCloud, new byte[4]), (Own, new byte[1])]]);

    public bool Write(string text) => Write([((uint)CF_UNICODETEXT, Bytes(text))]);

    public bool Write(string text, string html) => Write([((uint)CF_UNICODETEXT, Bytes(text)), (Html, HtmlFormat(html))]);

    public bool WritePicture(byte[] png) => Write(null, png);

    /// A picture for apps that take a PNG and for those that only know the old format, with or without a text.
    public bool Write(string? text, byte[]? png)
    {
        List<(uint, byte[]?)> formats = [];
        if (png is not null)
        {
            if (Pixels.Decode(png)?.OnWhite() is not { } picture) return false;
            formats.AddRange([(Png, png), ((uint)CF_DIB, Dib(picture))]);
        }
        if (!string.IsNullOrEmpty(text)) formats.Add(((uint)CF_UNICODETEXT, Bytes(text)));
        return Write(formats);
    }

    /// Files, as the file explorer copies them: a header that says where the names begin and that they are Unicode, then the names, each ended by a zero, and one more zero.
    public bool WriteFiles(IEnumerable<string> paths)
    {
        var header = new byte[20];
        (header[0], header[16]) = (20, 1);
        return Write([((uint)CF_HDROP, [.. header, .. Encoding.Unicode.GetBytes(string.Concat(paths.Select(p => p + '\0')) + '\0')])]);
    }

    /// Text for one paste. `wasRead` gets the process that fetched it, or 0 when that is not known. History and clipboard managers are asked to leave it alone.
    public bool Offer(string text, Action<int> wasRead)
    {
        promise = new(Bytes(text), wasRead);
        return Write([((uint)CF_UNICODETEXT, null), (Excluded, new byte[1]), (ViewerIgnore, new byte[1]), (InHistory, new byte[4]), (InCloud, new byte[4]), (Own, new byte[1])]);
    }

    /// On the thread that owns the window, while the other app holds the clipboard open.
    private void Deliver(uint format)
    {
        if (format != (uint)CF_UNICODETEXT || promise is not { } made) return;
        Set(format, made.Text);
        var reader = PInvoke.GetOpenClipboardWindow();
        made.WasRead(reader == default ? 0 : new AppWindow(reader).ProcessId);
    }

    private static uint Format(string name) => PInvoke.RegisterClipboardFormat(name);
    private static bool Has(uint format) => PInvoke.IsClipboardFormatAvailable(format);
    private static bool IsZero(uint format) => Has(format) && Get(format) is { Length: >= 4 } data && BitConverter.ToInt32(data) == 0;
    private static byte[] Bytes(string text) => Encoding.Unicode.GetBytes(text.ReplaceLineEndings("\r\n") + '\0');

    private static string TextIn(byte[] data)
    {
        var text = Encoding.Unicode.GetString(data);
        return (text.IndexOf('\0') is >= 0 and var end ? text[..end] : text).ReplaceLineEndings("\n");
    }

    /// With the clipboard open.
    private T? Reading<T>(Func<T> read)
    {
        lock (gate)
            for (var watch = Stopwatch.StartNew(); ;)
            {
                if (complete != Version) IsCopying(120); // it can finish as long as the clipboard is free
                if (!Open()) return default;
                try
                {
                    if (complete == Version || watch.ElapsedMilliseconds > Patience || !IsCopying(30))
                    {
                        var result = read();
                        complete = Version;
                        return result;
                    }
                }
                finally { PInvoke.CloseClipboard(); }
            }
    }

    /// Apps with WPF or Windows Forms copy in two steps: what there is, then the data. In between they answer nobody, and need the clipboard once more.
    /// Who asks for the data then waits for the app while the app waits for the clipboard, until its copy fails after a second. Many apps crash from that.
    private bool IsCopying(uint milliseconds)
    {
        var owner = PInvoke.GetClipboardOwner();
        return owner != default && owner != input.Window && !PInvoke.IsHungAppWindow(owner)
            && PInvoke.SendMessageTimeout(owner, PInvoke.WM_NULL, default, default, SEND_MESSAGE_TIMEOUT_FLAGS.SMTO_BLOCK, milliseconds) == default && PInvoke.IsWindow(owner);
    }

    private bool Write(IReadOnlyList<(uint Format, byte[]? Data)> formats) => Reading(() => PInvoke.EmptyClipboard() && formats.All(f => Set(f.Format, f.Data)));

    /// Another program may hold it for a moment.
    private bool Open()
    {
        for (var watch = Stopwatch.StartNew(); !PInvoke.OpenClipboard(input.Window); Thread.Sleep(4))
            if (watch.ElapsedMilliseconds > 250) return false;
        return true;
    }

    private static unsafe byte[]? Get(uint format)
    {
        var memory = (HGLOBAL)(nint)PInvoke.GetClipboardData(format).Value;
        if (memory.IsNull) return null;
        var size = PInvoke.GlobalSize(memory);
        if (size == 0 || size > MaxBytes) return null;
        var data = PInvoke.GlobalLock(memory);
        if (data is null) return null;
        try { return new ReadOnlySpan<byte>(data, (int)size).ToArray(); }
        finally { PInvoke.GlobalUnlock(memory); }
    }

    /// Without data the owner window is asked for it when somebody wants it.
    private static unsafe bool Set(uint format, byte[]? data)
    {
        if (data is null)
        {
            PInvoke.SetClipboardData(format, default(HANDLE));
            return true; // the answer is null in this case, also when all is well
        }
        var memory = PInvoke.GlobalAlloc(GLOBAL_ALLOC_FLAGS.GMEM_MOVEABLE, (nuint)data.Length);
        if (memory.IsNull) return false;
        var pointer = PInvoke.GlobalLock(memory);
        if (pointer is null && data.Length > 0) { PInvoke.GlobalFree(memory); return false; }
        if (pointer is not null)
        {
            data.CopyTo(new Span<byte>(pointer, data.Length));
            PInvoke.GlobalUnlock(memory);
        }
        if (!PInvoke.SetClipboardData(format, (HANDLE)memory.Value).IsNull) return true;
        PInvoke.GlobalFree(memory);
        return false;
    }

    /// The format of Windows: the page with the places of its parts, in bytes, in front.
    internal static byte[] HtmlFormat(string html)
    {
        const string start = "<html><body><!--StartFragment-->", end = "<!--EndFragment--></body></html>";
        static string Head(int a, int b, int c, int d) => $"Version:0.9\r\nStartHTML:{a:D10}\r\nEndHTML:{b:D10}\r\nStartFragment:{c:D10}\r\nEndFragment:{d:D10}\r\n";
        var (head, size) = (Head(0, 0, 0, 0).Length, Encoding.UTF8.GetByteCount(html));
        return Encoding.UTF8.GetBytes(Head(head, head + start.Length + size + end.Length, head + start.Length, head + start.Length + size) + start + html + end + '\0');
    }

    /// A header of 40 bytes, then the rows from the bottom up.
    private static byte[] Dib(Pixels picture)
    {
        var bytes = 40L + (long)picture.Width * 4 * picture.Height;
        if (bytes > MaxBytes) throw new PopException(L("The screenshot is too large for the clipboard.", "截图过大，无法放入剪贴板。"));
        var dib = new byte[bytes];
        using var writer = new BinaryWriter(new MemoryStream(dib));
        writer.Write(40); writer.Write(picture.Width); writer.Write(picture.Height); writer.Write((short)1); writer.Write((short)32);
        for (var y = picture.Height - 1; y >= 0; y--) picture.Row(y).CopyTo(dib.AsSpan(40 + (picture.Height - 1 - y) * picture.Width * 4));
        return dib;
    }
}
