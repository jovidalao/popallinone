using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Windows.Graphics.Imaging;
using Windows.Media.FaceAnalysis;
using Windows.System.UserProfile;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Globalization;
using BitmapDecoder = System.Windows.Media.Imaging.BitmapDecoder;
using BitmapEncoder = System.Windows.Media.Imaging.BitmapEncoder;
using BitmapFrame = System.Windows.Media.Imaging.BitmapFrame;

namespace PopAllInOne.App;

/// What the Core leaves to Windows: pictures, dictionaries, faces, and what is installed.
internal static class Platform
{
    /// Called once, before anything else.
    public static void Connect(ClipboardStore clipboard)
    {
        Loc.PreferredLanguages = () => GlobalizationPreferences.Languages;
        TextTransformations.ConvertChinese = ConvertChinese;
        (Spelling.IsWord, Spelling.Suggest) = (Dictionaries.IsWord, Dictionaries.Suggest);
        (Pixels.Decode, Pixels.ToPng, Pixels.ToJpeg) = (Decode, picture => Encode(new PngBitmapEncoder(), picture), (picture, quality) => Encode(new JpegBitmapEncoder { QualityLevel = quality }, picture));
        Lettering.Measure = Drawings.Measure;
        Sight.FindFaces = FindFaces;
        DesktopAiApp.StartMenu = Shell.StartMenu;
        (Desktop.CanOpen, Desktop.Open, Desktop.CopyPicture) = (Shell.CanOpen, Shell.Open, png =>
        {
            if (!clipboard.WritePicture(png)) throw new PopException(L("Copy failed: another program is using the clipboard. Try again.", "复制失败：剪贴板正被其他程序占用，请再试一次"));
        });
    }

    /// The words in a screenshot, for the search in the history. It is asked on a thread of its own.
    public static string? ReadText(byte[] png) => TextLayout.Text(TextScanner.Shared.Read(Pixels.Decode(png)).GetAwaiter().GetResult());

    // MARK: Pictures

    private const int MaxSide = 32_768;

    /// `file`: a picture of any kind that Windows can read. What is broken, or no picture at all, is a `PopException`.
    private static Pixels Decode(byte[] file)
    {
        try
        {
            using var stream = new MemoryStream(file);
            var first = BitmapDecoder.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.None).Frames[0];
            if (first.PixelWidth > MaxSide || first.PixelHeight > MaxSide) throw new NotSupportedException(); // a tiny file can claim a huge size
            var frame = new FormatConvertedBitmap(first, PixelFormats.Bgra32, null, 0);
            var picture = new Pixels(frame.PixelWidth, frame.PixelHeight);
            frame.CopyPixels(picture.Data, picture.Width * 4, 0);
            return picture;
        }
        catch (Exception e) when (e is NotSupportedException or FileFormatException or COMException or ArgumentException or OverflowException or IOException or InvalidOperationException)
        {
            throw new PopException(L("This picture cannot be read.", "无法读取这张图片。"), inner: e);
        }
    }

    private static byte[] Encode(BitmapEncoder encoder, Pixels picture)
    {
        encoder.Frames.Add(BitmapFrame.Create(BitmapSource.Create(picture.Width, picture.Height, 96, 96, encoder is JpegBitmapEncoder ? PixelFormats.Bgr32 : PixelFormats.Bgra32, null, picture.Data, picture.Width * 4)));
        using var file = new MemoryStream();
        encoder.Save(file);
        return file.ToArray();
    }

    private static async Task<IReadOnlyList<Box>> FindFaces(Pixels picture, CancellationToken cancel)
    {
        if (!FaceDetector.IsSupported) throw new PopException(L("This edition of Windows cannot find faces.", "此版本的 Windows 不支持人脸检测。"));
        using var colors = SoftwareBitmap.CreateCopyFromBuffer(picture.Data.AsBuffer(), BitmapPixelFormat.Bgra8, picture.Width, picture.Height, BitmapAlphaMode.Ignore);
        using var gray = SoftwareBitmap.Convert(colors, BitmapPixelFormat.Gray8);
        var detector = await FaceDetector.CreateAsync().AsTask(cancel);
        return [.. (await detector.DetectFacesAsync(gray).AsTask(cancel)).Select(f => Box.Of(new((int)f.FaceBox.X, (int)f.FaceBox.Y, (int)f.FaceBox.Width, (int)f.FaceBox.Height), picture.Bounds.Size))];
    }

    // MARK: Text

    private static string ConvertChinese(string text, bool toTraditional)
    {
        if (text.Length == 0) return text;
        var result = new char[text.Length]; // one character stays one
        var length = PInvoke.LCMapStringEx("zh-CN", toTraditional ? PInvoke.LCMAP_TRADITIONAL_CHINESE : PInvoke.LCMAP_SIMPLIFIED_CHINESE, text, text.Length, result, null, default);
        return length > 0 ? new(result, 0, length) : text;
    }

    /// The dictionaries of the languages that the user reads, and English.
    private static class Dictionaries
    {
        private static readonly Lazy<List<(ISpellChecker Checker, bool IsEnglish)>> All = new(() =>
        {
            try
            {
                var factory = (ISpellCheckerFactory)new SpellCheckerFactory();
                return [.. GlobalizationPreferences.Languages.Append("en-US").Distinct().Where(l => factory.IsSupported(l)).Select(l =>
                {
                    var checker = factory.CreateSpellChecker(l);
                    return (checker, IsEnglishTag(checker));
                })];
            }
            catch (Exception e) when (e is COMException or InvalidCastException or FileNotFoundException) { Trace.Note(e); return []; } // not in every edition of Windows
        });

        private static unsafe bool IsEnglishTag(ISpellChecker checker)
        {
            var tag = checker.LanguageTag;
            try { return tag.Value is not null && MemoryMarshal.CreateReadOnlySpanFromNullTerminated(tag.Value).StartsWith("en"); }
            finally { if (tag.Value is not null) Marshal.FreeCoTaskMem((nint)tag.Value); }
        }

        /// Without any dictionary every word counts as right, so that none is called wrong.
        public static bool IsWord(string word)
        {
            if (All.Value.Count == 0) return true;
            return All.Value.Exists(d => d.Checker.Check(word).Next(out _).Value != 0); // no mistake in it
        }

        public static unsafe IReadOnlyList<string> Suggest(string word)
        {
            List<string> found = [];
            Span<PWSTR> one = stackalloc PWSTR[1];
            foreach (var (dictionary, _) in All.Value.Where(d => d.IsEnglish)) // only Latin words are judged
            {
                var guesses = dictionary.Suggest(word);
                while (guesses.Next(one, out var count).Value == 0 && count == 1)
                {
                    found.Add(one[0].ToString());
                    Marshal.FreeCoTaskMem((nint)one[0].Value);
                }
            }
            return found;
        }
    }
}
