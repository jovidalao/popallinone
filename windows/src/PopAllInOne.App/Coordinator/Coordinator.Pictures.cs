using System.Globalization;
using System.Security.Cryptography;
using Microsoft.Win32;
using Rectangle = System.Drawing.Rectangle;
using Size = System.Drawing.Size;

namespace PopAllInOne.App;

/// Screenshots: their card, the marks on them, and what can be done with a picture.
internal sealed partial class Coordinator
{
    /// Every file in it is held in the history, so that nothing deletes a picture that can still be reached.
    private readonly PictureStack stack = new();
    private readonly CardPlace cardPlace = new();
    private readonly List<PinnedPicture> pins = [];
    private readonly HashSet<string> translating = [];
    private PictureCard? pictureCard;
    private Rectangle cardAbout;
    private Annotator? annotator;
    private Guid annotated;
    private int cardRuns, readings;

    public PictureCard? OpenCard => pictureCard is { IsLeaving: false } ? pictureCard : null;
    public Annotator? OpenAnnotator => annotator is { IsLeaving: false } ? annotator : null;
    public IReadOnlyList<PinnedPicture> Pins => pins;

    private static Pixels? Load(string path)
    {
        try { return Pixels.Decode(CaptureFiles.Read(path)); }
        catch (Exception e) when (Pictures.IsUnreadable(e)) { return null; }
    }

    // MARK: The card

    private void ShowPicture(Capture capture, Pixels? picture)
    {
        if (capture.ImagePath is not { } path) return;
        if (stack.Find(capture.Id) is { } same) History.Release(same.ImagePath!);
        History.Hold(path);
        if (stack.Add(capture) is { } oldest)
        {
            History.Release(oldest.ImagePath!);
            var shortcut = Settings.Shortcut(ShortcutAction.ShowHistory)?.ToString() ?? L("tray", "托盘");
            Toast.Show(L($"Screenshot stack reached {PictureStack.Most} cards; oldest moved to History ({shortcut})", $"截图卡已满 {PictureStack.Most} 张，最早一张已收进历史记录（{shortcut} 查看）"), Toast.Kind.Info, 3.2, "history");
        }
        cardAbout = capture.Anchor;
        Ui.Go(() => ShowCard(picture));
    }

    /// Shows the picture on top of the stack, or no card when there is none.
    private async Task ShowCard(Pixels? picture = null)
    {
        var mine = ++cardRuns;
        // While a picture is being edited its card, which can be dragged away and sent, is not there.
        if (stack.Current is not { ImagePath: { } path } capture || OpenAnnotator is not null && annotated == capture.Id)
        {
            pictureCard?.Leave();
            pictureCard = null;
            if (stack.Count == 0) cardPlace.At = null; else OpenAnnotator?.TakeFront();
            return;
        }
        var (settings, plugins) = (Settings, Plugins.Usable.ToList());
        var (loaded, channels) = await Task.Run(() => (picture ?? Load(path), AiChannels.All(settings, plugins, PayloadKind.Image)));
        if (mine != cardRuns) return;
        if (loaded is null)
        {
            Toast.Warn(Pictures.Unreadable);
            ClosePicture(capture.Id);
            return;
        }
        var analysis = new ContentAnalysis();
        PictureCard card = null!;
        var model = new BarModel
        {
            Capture = capture, Settings = settings, Actions = Bar.Build(capture, analysis, settings, plugins), AiMenu = MenuFor(capture, analysis, channels), Channels = channels, Material = Recipient.Material(null, true),
            Run = what => { if (!card.IsLeaving) Perform(what, card.Capture, analysis, card); }
        };
        var isNew = OpenCard is null;
        card = OpenCard ?? new(settings.ImageCardAnchor, cardPlace, new(by => { if (stack.Step(by)) Ui.Go(() => ShowCard()); }, () => PinPicture(card.Capture, card), () => ClosePicture(card.Capture.Id),
            found => Annotate(card.Capture, card.Picture, found), EndAdjusting));
        pictureCard = card;
        card.Show(capture, loaded, model, stack.Index, stack.Count, cardAbout);
        if (isNew) card.Appear(cardAbout.Middle());
    }

    private void ClosePicture(Guid id)
    {
        if (stack.Find(id) is not { } item) return;
        stack.Close(id);
        History.Release(item.ImagePath!);
        Ui.Go(() => ShowCard());
    }

    /// Puts all of them away. They stay in the history.
    public void CloseCards()
    {
        while (stack.Current is { } item) { stack.Close(item.Id); History.Release(item.ImagePath!); }
        Ui.Go(() => ShowCard());
    }

    /// Another picture takes the place of this one everywhere: on cards, on the desktop and in the history. Nothing of the old one stays.
    private void ReplacePicture(Guid id, string? oldPath, string newPath, Size size, string? code, Pixels picture, Rectangle? anchor = null)
    {
        readings++; // text that is being read from the old picture must not come back
        stack.Edit(i => i.Id == id || i.ImagePath == oldPath, i =>
        {
            History.Hold(newPath);
            History.Release(i.ImagePath!);
            return i with { ImagePath = newPath, ImageSize = size, QrCode = code, Anchor = anchor ?? i.Anchor };
        });
        foreach (var pin in pins.Where(p => p.Path == oldPath))
        {
            History.Hold(newPath);
            History.Release(pin.Path);
            pin.Show(newPath, picture);
        }
        History.ReplaceRedacted(id, oldPath, newPath, code, size);
    }

    /// A QR code that was found after the card was shown.
    private void AddCode(string path, string code)
    {
        History.SetQrCode(path, code);
        if (stack.Edit(i => i.ImagePath == path, i => i with { QrCode = code }) && OpenCard is { } card) Ui.Go(() => ShowCard(card.Picture));
    }

    /// The region of a brush screenshot was changed while its card is open.
    private void AdjustPicture(Guid id, Capture capture, Pixels? picture)
    {
        if (capture.ImagePath is not { } path) return;
        if (stack.Find(id) is not { } old || (picture ?? Load(path)) is not { } shown)
        {
            try { File.Delete(path); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            return;
        }
        cardAbout = capture.Anchor;
        ReplacePicture(id, old.ImagePath, path, capture.ImageSize ?? shown.Bounds.Size, capture.QrCode, shown, capture.Anchor);
        if (stack.Current?.Id == id) Ui.Go(() => ShowCard(shown));
    }

    /// The part of the screen that text was read from, as a picture.
    private void ShowRegion(Capture text)
    {
        if (text.FallbackImagePath is not { } path) return;
        CloseBar();
        Ui.Go(() => Present(new()
        {
            Source = CaptureSource.BrushLasso, ImagePath = path, ImageSize = text.FallbackImageSize, AppId = text.AppId, AppName = text.AppName, Anchor = text.Anchor, Screen = text.Screen
        }));
    }

    // MARK: Marks

    /// `found`: what is private in it, or null when nobody has looked yet.
    private void Annotate(Capture capture, Pixels picture, IReadOnlyList<SensitiveRegion>? found)
    {
        if (OpenAnnotator is { } open)
        {
            open.TakeFront();
            Toast.Show(L("Finish the screenshot you are annotating first", "请先完成正在标注的截图"), Toast.Kind.Info, icon: "pencil");
            return;
        }
        if (capture.ImagePath is null) return;
        EndAdjusting();
        var about = OpenCard?.Frame ?? capture.Anchor;
        History.RedactingPath = capture.ImagePath;
        annotated = capture.Id;
        annotator = new(new(picture, found), about, (result, copies) => EndAnnotating(capture, picture, result, copies));
        annotator.Appear(about.Middle());
        Ui.Go(() => ShowCard());
    }

    /// False: the new picture could not be saved. The original stays locked.
    private bool EndAnnotating(Capture capture, Pixels original, Pixels? result, bool copies)
    {
        if (result is not null)
        {
            string path;
            try { path = History.SavePicture(result.EncodePng()); }
            catch (Exception e) when (Pictures.IsUnreadable(e)) { return false; }
            ReplacePicture(capture.Id, capture.ImagePath, path, result.Bounds.Size, null, result);
            // A code that was covered must not live on, so what is left in the picture is read anew.
            Ui.Go(async () => { if (await Task.Run(() => Sight.FindCodes(result).FirstOrDefault(c => c.IsQr && c.Text.Length > 0)?.Text) is { } code) AddCode(path, code); });
        }
        History.RedactingPath = null;
        (annotator, annotated) = (null, default);
        stack.Select(capture.Id);
        Ui.Go(() => ShowCard(stack.Current?.Id == capture.Id ? result ?? original : null));
        if (copies)
        {
            Desktop.CopyPicture((result ?? original).EncodePng());
            Toast.Show(L("Copied image to clipboard", "图片已复制到剪贴板"));
        }
        else if (result is not null) Toast.Show(L("Annotations saved", "标注已保存"));
        return true;
    }

    // MARK: Actions

    private async Task ExtractText(Capture capture, PictureCard? card)
    {
        if (capture.ImagePath is not { } path) return;
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction first.", "请先完成或取消打码编辑。")); return; }
        var (mine, settings) = (++readings, Settings);
        try
        {
            var text = await Task.Run(async () => await OcrService.Recognize(Load(path) ?? throw new PopException(Pictures.Unreadable), settings.ActiveOcr, settings));
            // The card may show another picture by now, or this one with something covered.
            if (mine != readings || card is not null && (stack.Current?.Id != capture.Id || stack.Current.ImagePath != path)) return;
            if (string.IsNullOrWhiteSpace(text)) { Toast.Show(L("No text detected in image", "图片中未识别到文字"), Toast.Kind.Info, icon: "text-search"); return; }
            await ShowBar(new()
            {
                Source = CaptureSource.BrushOcr, Text = text, FallbackImagePath = path, FallbackImageSize = capture.ImageSize, AppId = capture.AppId, AppName = capture.AppName, Anchor = OpenCard?.Frame ?? capture.Anchor, Screen = capture.Screen
            }, 0, false);
        }
        catch (PopException e) { if (mine == readings) Toast.Show(L($"OCR failed: {e.Message}", $"OCR 提取失败：{e.Message}"), Toast.Kind.Warning, 3.2); }
    }

    /// Puts a copy of the screenshot with its text translated on top of the stack. The original waits behind it.
    private async Task TranslatePicture(Capture capture, PictureCard? card)
    {
        if (capture.ImagePath is not { } path || !translating.Add(path)) return;
        if (History.IsBeingRedacted(capture)) { translating.Remove(path); Toast.Warn(L("Finish or cancel redaction first.", "请先完成或取消打码编辑。")); return; }
        var (settings, progress) = (Settings, L("Translating the image…", "正在翻译图片…"));
        Toast.Show(progress, Toast.Kind.Info, 120, "languages");
        try
        {
            var (picture, paragraphs) = await Task.Run(async () =>
            {
                var picture = Load(path) ?? throw new PopException(Pictures.Unreadable);
                return (picture, PictureTranslation.Paragraphs(await TextScanner.Shared.Read(picture)));
            });
            if (paragraphs.Count == 0) { Toast.Show(L("No text detected in image", "图片中未识别到文字"), Toast.Kind.Info, icon: "text-search"); return; }
            var texts = paragraphs.Select(p => p.Text).ToList();
            // One direction for the whole picture: a single word in another language must not turn around by itself.
            var target = Translator.Resolve(string.Join('\n', texts), TranslationLanguage.Auto, settings.TranslationPair).Target;
            var translations = await PictureTranslation.Translate(texts, async text => (await Translator.Translate(text, target, settings.ActiveTranslation, settings)).Text);
            var (result, pieces) = await Task.Run(() => PictureTranslation.Plan(picture, paragraphs, translations));
            if (pieces.Count == 0) { Toast.Show(L("Text in the image is already in the target language.", "图片中的文字已是目标语言。"), Toast.Kind.Info, icon: "languages"); return; }
            Drawings.Write(result, pieces);
            // Closed or redacted meanwhile: a copy of the old picture must not come back.
            if (History.IsBeingRedacted(capture) || History.Find(capture.Id) is { } current && current.ImagePath != path || card is not null && stack.Find(capture.Id)?.ImagePath != path) return;
            var copy = await Task.Run(() => History.SavePicture(result.EncodePng()));
            await Present(new()
            {
                Source = capture.Source, ImagePath = copy, ImageSize = result.Bounds.Size, AppId = capture.AppId, AppName = capture.AppName, Anchor = capture.Anchor, Screen = capture.Screen
            }, pixels: result);
        }
        catch (Exception e) when (e is PopException or IOException or UnauthorizedAccessException) { Toast.Show(L($"Could not translate the image: {e.Message}", $"图片翻译失败：{e.Message}"), Toast.Kind.Warning, 3.2); }
        finally
        {
            translating.Remove(path);
            Toast.Hide(progress);
        }
    }

    private void PinPicture(Capture capture, PictureCard? card)
    {
        if (capture.ImagePath is not { } path) return;
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction first.", "请先完成或取消打码编辑。")); return; }
        if ((card?.Picture ?? Load(path)) is not { } picture) { Toast.Warn(Pictures.Unreadable); return; }
        var pin = new PinnedPicture(path, picture, card?.Frame.Location, file =>
        {
            if (History.RedactingPath == file) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
            try { Desktop.CopyPicture(CaptureFiles.Read(file)); }
            catch (Exception e) when (Pictures.IsUnreadable(e)) { Toast.Warn(Pictures.Unreadable); }
        });
        History.Hold(path);
        pins.Add(pin);
        pin.Gone += () => { pins.Remove(pin); History.Release(pin.Path); };
        pin.Appear(pin.Place!(new(1, 1)).Location);
        if (card is not null) ClosePicture(capture.Id);
    }

    private void SavePicture(Capture capture)
    {
        if (capture.ImagePath is not { } path) return;
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        var dialog = new SaveFileDialog { FileName = $"PopAllInOne_{DateTime.Now.ToString("yyyyMMdd_HHmmss", CultureInfo.InvariantCulture)}.png", DefaultExt = ".png", Filter = L("PNG image", "PNG 图片") + "|*.png" };
        if (dialog.ShowDialog() != true) return;
        try { File.WriteAllBytes(dialog.FileName, CaptureFiles.Read(path)); Toast.Show(L("Image saved", "图片已保存")); }
        catch (Exception e) when (e is CryptographicException or PopException) { Toast.Warn(Pictures.Unreadable); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Toast.Warn(L($"Could not save the image: {e.Message}", $"图片保存失败：{e.Message}")); }
    }

    private async Task Share(Capture capture)
    {
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        var about = OpenCard is { } card && card.Capture.Id == capture.Id ? card.Frame : capture.Anchor;
        var text = capture.Text?.Trim();
        var link = text is not null && Clip.LinkIn(text) is { } one ? one : null;
        try { await Sharing.Show(link?.Host ?? (text is null ? L("Screenshot", "截图") : TextTransformations.Head(text.ReplaceLineEndings(" "), 60)), text, link, capture.ImagePath is { } path ? Pictures.Copy(path) : null, about); }
        catch (PopException e) { Toast.Warn(e.Message); }
        catch (Exception e) when (Pictures.IsUnreadable(e)) { Toast.Warn(Pictures.Unreadable); }
    }
}
