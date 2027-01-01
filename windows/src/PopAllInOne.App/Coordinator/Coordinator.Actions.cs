using Windows.Win32.UI.Input.KeyboardAndMouse;

namespace PopAllInOne.App;

/// What the buttons do.
internal sealed partial class Coordinator
{
    /// `what`: an action, or what was picked for one from its menu. `card`: the card of a picture, when it was pressed there. That one stays.
    public void Perform(object what, Capture capture, ContentAnalysis analysis, PictureCard? card = null)
    {
        EndAdjusting();
        var held = Keys.Held;
        if (held.HasFlag(KeyModifiers.Alt)) Keys.HideShortcut(); // Alt by itself would open the menu of the app in front
        if (what is ActionItem { } action && Menu_(action, capture, analysis) is { Count: > 0 } entries)
        {
            Store.Change(s => s.CountUsage(action.Id, capture.AppId));
            if (card is not null) card.OpenMenu(action, entries); else OpenBar?.OpenMenu(action, entries);
            return;
        }
        var draft = OpenBar?.Query;
        if (card is null) CloseBar();
        switch (what)
        {
            case AiChannel channel: SendTo(channel, capture); break;
            case SearchEngine engine: Search(engine, capture, held); break;
            case NoteTarget note: Ui.Go(() => SaveToNote(note, capture)); break;
            case TextTransform op: Ui.Go(() => Transform(op, capture)); break;
            case ActionItem { Id: "special.ask_question" }: Ask(capture, draft ?? ""); break;
            case ActionItem one:
                Store.Change(s => s.CountUsage(one.Id, capture.AppId));
                Ui.Go(() => Perform(one, capture, analysis, card, held));
                break;
        }
    }

    /// The menu that a press on `action` opens, for those that are only a menu.
    private IReadOnlyList<MenuEntry> Menu_(ActionItem action, Capture capture, ContentAnalysis analysis)
    {
        void Pick(object what) => Perform(what, OpenBar?.Capture.Id == capture.Id ? OpenBar.Capture : capture, analysis);
        if (action.Id == "special.color" && analysis.Color is { } color)
            return [.. new[] { ("HEX", color.Hex, "hash"), ("RGB", color.Rgb, "palette"), ("HSL", color.Hsl, "palette"), ("OKLCH", color.Oklch, "palette") }.Select(c => new MenuEntry(L($"Copy {c.Item1}", $"复制 {c.Item1}"), c.Item3, () =>
            {
                CloseBar();
                Copy(c.Item2, L($"Copied {c.Item1}: {c.Item2}", $"已复制 {c.Item1}：{c.Item2}"), "palette");
            }) { Subtitle = c.Item2 })];
        return action.Category switch
        {
            ActionCategory.TransformMenu => BarModel.TransformEntries(capture.Text?.Contains('\n') == true, op => Pick(op)),
            ActionCategory.Folder => [.. action.Children.Select(child => new MenuEntry(child.Title, child.Icon, () => Pick(child)))],
            _ => []
        };
    }

    private async Task Perform(ActionItem action, Capture capture, ContentAnalysis analysis, PictureCard? card, KeyModifiers held)
    {
        var text = capture.Text ?? "";
        switch (action.Id)
        {
            case "special.install_plugin": InstallFromSelection(text); break;
            case "special.open_url": if (analysis.Url is { } url) Open([url], capture, held); break;
            case "special.open_links": Open(analysis.Links, capture, held); break;
            case "special.compose_email": if (analysis.Email is { } email) Desktop.Open("mailto:" + email); break;
            case "special.call_phone": if (analysis.Phone is { } phone) Desktop.Open("tel:" + string.Concat(phone.Where(c => char.IsAsciiDigit(c) || c == '+'))); break;
            case "special.reveal_file": if (analysis.LocalPath is { } path) Shell.Reveal(path); break;
            case var id when id.StartsWith(FolderOpener.Prefix): if (analysis.Folder is { } folder) FolderOpener.Open(id, folder, Settings); break;
            case "special.add_event" or "special.open_map" or "special.flight" or "special.track_parcel" or "special.convert_unit":
                if (analysis.Entity is { } entity) Perform(entity, capture, held);
                break;
            case "special.timestamp":
                if (analysis.Timestamp is not { } time) break;
                var converted = analysis.TimestampIsIso ? time.ToUnixTimeSeconds().ToString() : analysis.TimestampText!;
                Copy(converted, L($"Copied converted time: {converted}", $"已复制转换时间：{converted}"), "clock");
                break;
            case "special.cron": if (analysis.Cron is { } cron) Copy(cron, L($"Copied Cron schedule: {cron}", $"已复制 Cron 周期说明：{cron}"), "clock"); break;
            case "special.math": if (analysis.MathResult is { } result) await PutBack(result, capture, L("Result", "计算结果")); break;
            case "special.format_json":
                if (analysis.PrettyJson is not { } json) break;
                if (capture is { IsEditable: true, Origin: not null }) await PutBack(json, capture, L("Format JSON", "格式化 JSON"));
                else ShowText(L("Formatted JSON", "JSON 格式化"), $"```json\n{json}\n```", capture);
                break;
            case "special.decode_jwt": if (analysis.DecodedJwt is { } jwt) ShowText(L("Decoded JWT (Offline)", "JWT 离线解析"), jwt, capture); break;
            case "special.decode_url": if (analysis.DecodedUrl is { } link) await PutBack(link, capture, L("URL Decode", "URL 解码")); break;
            case "special.decode_base64":
                if (analysis.DecodedBase64 is not { } decoded) break;
                if (decoded.Length > 90 || decoded.Contains('\n')) ShowText(L("Base64 Decode", "Base64 解码"), $"```\n{decoded}\n```", capture);
                else await PutBack(decoded, capture, L("Base64 Decode", "Base64 解码"));
                break;
            case "special.copy_clean_command":
                if (analysis.ShellCommand is { } command) Copy(command, L($"Copied command without prompt: {TextTransformations.Head(command, 40)}", $"已去提示符复制命令：{TextTransformations.Head(command, 40)}"), "terminal");
                break;
            case "special.join_lines_copy": Copy(TextTransformations.JoinWrappedLines(text), L("Copied with line breaks joined (use Copy for raw lines)", "已合并断行并复制（原文仍可用「复制」）")); break;
            case "special.toggle_identifier_case": if (analysis.Identifier is { } name) await PutBack(name.Result, capture, name.Title); break;
            case "special.pangu_spacing": await PutBack(TextTransform.PanguSpacing.Apply(text), capture, L("Add CJK Spacing", "中英加空格")); break;
            case "special.qr_code":
                if (capture.QrCode is not { } code) break;
                if (Http.IsAddress(code)) { Open([new(code)], capture, held); Toast.Show(L("Opened QR code link", "已打开二维码链接")); }
                else Copy(code, L($"Copied QR code text: {TextTransformations.Head(code, 36)}", $"已复制二维码内容：{TextTransformations.Head(code, 36)}"));
                break;
            case var id when id.StartsWith("special.spelling."): await PutBack(capture.Origin?.KeepingOuterBlanks(action.Title) ?? action.Title, capture, action.Title); break;
            case "special.manage_ai_prompts": OpenSettings(SettingsPage.Services, ServicePage.Ai); break;

            case "builtin.copy":
                if (!held.HasFlag(KeyModifiers.Alt) && Bar.CopiesFormat(capture, Settings))
                    Toast.Show(await reader.CopyWithFormatting(text, capture.Origin!) ? L("Copied with formatting", "已复制（保留格式）") : L("Copied text", "已复制文本"));
                else Copy(text, L("Copied text", "已复制文本"));
                break;
            case "builtin.copy_plain": Copy(text, L("Copied text", "已复制文本")); break;
            case "builtin.copy_quote":
                var (isPlain, source) = (held.HasFlag(KeyModifiers.Alt), await ReferenceOf(capture));
                Copy(isPlain ? SourceReference.PlainQuote(text, source) : SourceReference.MarkdownQuote(text, source), source is null ? L("No source URL found; copied quoted text only", "未找到可靠来源，已只复制引用正文")
                    : isPlain ? L("Copied plain-text quote with source", "已复制带来源的纯文本引用") : L("Copied Markdown quote (Alt-click for plain text)", "已复制 Markdown 引用（按住 Alt 点击为纯文本）"), "quote");
                break;
            case "builtin.cut":
                if (!Clipboard.Write(text)) { Toast.Warn(L("Copy failed; original text was not deleted", "复制失败，未删除原文")); break; }
                if (await writer.Delete(capture) is { } kept) Toast.Warn(kept);
                break;
            case "builtin.paste": if (!Clipboard.IsEmpty && await writer.PasteOver(capture) is { } reason) Toast.Warn(reason); break;
            case "builtin.translate": Translate(capture); break;
            case "builtin.search": Search(Settings.ActiveSearch, capture, held); break;
            case "builtin.save_to_note": await SaveToNote(Settings.ActiveNote, capture); break;
            case "builtin.lookup": LookUp(text, capture, held); break;
            case "builtin.speak": Speak(text, capture); break;
            case "builtin.share": await Share(capture); break;
            case "builtin.ask_ai": RunOperation(MainOperation(capture), capture); break;

            case "builtin.copy_image":
                if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); break; }
                if (capture.ImagePath is { } picture) { Desktop.CopyPicture(CaptureFiles.Read(picture)); Toast.Show(L("Copied image to clipboard", "图片已复制到剪贴板")); }
                break;
            case "builtin.extract_ocr": await ExtractText(capture, card); break;
            case "builtin.translate_image": await TranslatePicture(capture, card); break;
            case "builtin.pin_image": PinPicture(capture, card); break;
            case "builtin.save_image": SavePicture(capture); break;

            default:
                if (Operation(action.Id) is { } operation) RunOperation(operation, capture);
                else if (action.Id.StartsWith("plugin.") && Plugins.Find(action.Id["plugin.".Length..]) is { } plugin) RunPlugin(plugin, capture);
                break;
        }
    }

    private void Perform(DetectedEntity entity, Capture capture, KeyModifiers held)
    {
        switch (entity)
        {
            case DetectedEntity.Event e:
                var file = Path.Combine(Path.GetTempPath(), $"PopAllInOne-{Guid.NewGuid():N}.ics");
                try { File.WriteAllText(file, CalendarFile.Text(e, capture.Text ?? "")); Desktop.Open(file); }
                catch (Exception x) when (x is PopException or IOException or UnauthorizedAccessException) { Toast.Show(L("Couldn't open your calendar app", "无法打开日历应用"), Toast.Kind.Warning, icon: "calendar"); }
                break;
            case DetectedEntity.Address a: Open([new((IsChinese ? "https://ditu.amap.com/search?query=" : "https://www.google.com/maps/search/?api=1&query=") + Uri.EscapeDataString(a.Text))], capture, held); break;
            case DetectedEntity.Flight f: Search(Settings.ActiveSearch, capture with { Text = L($"{f.Code} flight status", $"{f.Code} 航班动态") }, default); break;
            case DetectedEntity.Parcel p: Open([p.Tracking], capture, held); break;
            case DetectedEntity.Measurement m: Copy(m.Converted, L($"Copied: {m.Converted}", $"已复制：{m.Converted}"), "ruler"); break;
        }
    }

    // MARK: Links and searches

    /// Web pages open in the browser the user is reading in. With Shift they open behind it.
    private void Open(IReadOnlyList<Uri> links, Capture capture, KeyModifiers held)
    {
        if (links.Count == 0) return;
        var front = AppWindow.Front;
        var browser = capture.Origin is { } origin && AppCategories.Of(capture.AppId) == AppCategory.BrowserOrReader && links.All(l => l.Scheme is "http" or "https") ? AppWindow.Of(origin.ProcessId)?.Path : null;
        if (browser is not null && Shell.IsBrowser(browser)) Shell.OpenIn(browser, links);
        else foreach (var link in links) Desktop.Open(link.AbsoluteUri);
        if (!held.HasFlag(KeyModifiers.Shift)) return;
        Ui.Go(async () =>
        {
            // Browsers always come to the front. The app that was there gets it back.
            for (var i = 0; i < 40; i++)
            {
                await Task.Delay(50);
                if (AppWindow.Front != front) break;
            }
            if (front.Exists && AppWindow.Front != front) front.Activate();
            Toast.Show(L("Opened in background (Shift-click)", "已在后台打开（按住 Shift 点击）"), Toast.Kind.Info, icon: "external-link");
        });
    }

    /// With Alt it looks for exactly these words.
    private void Search(SearchEngine engine, Capture capture, KeyModifiers held)
    {
        if (!engine.IsUsable) // only when there is no usable one at all
        {
            Toast.Show(L("No search engine available. Enable and configure one in Settings › AI & Services › Search.", "没有可用的搜索引擎，请在「设置 › AI 与服务 › 搜索」中启用并填好配置"), Toast.Kind.Warning, 3.2, "search");
            return;
        }
        if (capture.Text?.Trim() is not { Length: > 0 } text) return;
        if (held.HasFlag(KeyModifiers.Alt)) text = $"\"{text}\"";
        if (engine.IsApi) ShowSearch(text, engine, capture);
        else if (engine.Url(text) is { } link) Open([link], capture, held);
    }

    private void LookUp(string text, Capture capture, KeyModifiers held)
    {
        if (text.Trim() is not { Length: > 0 } word) return;
        Open([new(IsChinese ? $"https://www.youdao.com/result?word={Uri.EscapeDataString(word)}&lang=en" : $"https://en.wiktionary.org/w/index.php?search={Uri.EscapeDataString(word)}")], capture, held);
    }

    // MARK: Notes

    private async Task SaveToNote(NoteTarget target, Capture capture)
    {
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        if (!target.IsEnabled)
        {
            Toast.Show(L("All note targets are disabled. Enable one in Settings › AI & Services › Notes.", "所有笔记工具都已关闭，请在「设置 › AI 与服务 › 笔记同步」里打开一个"), Toast.Kind.Warning, 3.2, "notebook");
            return;
        }
        try
        {
            string done;
            // A selection that is only a link means the page behind it.
            if (Clip.LinkIn(capture.Text) is { } link && Notes.TakesArticles(target))
            {
                Toast.Show(L($"Clipping article from \"{link.Host}\"…", $"正在抓取「{link.Host}」正文…"), Toast.Kind.Info, 4, "bookmark");
                var article = await PageReader.Read(link);
                done = await Task.Run(() => Notes.Save(article, target));
            }
            else done = await Notes.Save(capture, target, Settings.IncludeSourceMetadataInNotes, Settings.IncludeSourceMetadataInNotes ? await ReferenceOf(capture) : null);
            Toast.Show(done, seconds: 2.8);
        }
        catch (PopException e)
        {
            Toast.Show(e.Message, Toast.Kind.Warning, 3.6);
            if (e.Code == PopException.NeedsSettings) OpenSettings(SettingsPage.Services, ServicePage.Notes);
        }
    }

    /// One by one, in the order they were taken.
    public async Task SaveToNote(IReadOnlyList<Capture> items)
    {
        if (items.Any(History.IsBeingRedacted)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        var target = Settings.ActiveNote;
        var (saved, problem) = (0, "");
        foreach (var item in items)
        {
            try { await Notes.Save(item, target, Settings.IncludeSourceMetadataInNotes); saved++; }
            catch (PopException e) { problem = e.Message; }
        }
        if (saved < items.Count) Toast.Show(L($"Saved {saved}/{items.Count} items: {problem}", $"已存入 {saved}/{items.Count} 条：{problem}"), Toast.Kind.Warning, 3.6);
        else Toast.Show(L($"Saved {saved} items to \"{target.DisplayName}\"", $"已存入「{target.DisplayName}」{saved} 条"));
    }

    // MARK: Text that takes the place of the selection

    private async Task Transform(TextTransform op, Capture capture)
    {
        if (capture.Text is not { } text) return;
        var made = await Task.Run(() => op.Apply(text)); // sorting a long log takes a while
        if (string.IsNullOrWhiteSpace(made) && !string.IsNullOrWhiteSpace(text))
        {
            Toast.Show(L($"Selection has no characters convertible to \"{op.Title()}\"", $"选中内容不包含可转换为「{op.Title()}」的有效字符"), Toast.Kind.Info);
            return;
        }
        await PutBack(made, capture, op.Title());
    }

    /// Replaces the selection if that is still possible, else copies.
    private async Task PutBack(string text, Capture capture, string what)
    {
        if (capture is not { IsEditable: true, Origin: not null })
        {
            Copy(text, L($"Copied {what}: {TextTransformations.Head(text, 36)}{(text.Length > 36 ? "…" : "")}", $"已复制 {what}：{TextTransformations.Head(text, 36)}{(text.Length > 36 ? "…" : "")}"));
            return;
        }
        if (await writer.Replace(capture, text, Settings.KeepPastedTextOnClipboard) is { } reason) Toast.Show(reason, Toast.Kind.Info, 3.2, "shield");
        else Toast.Show(L($"Replaced in place ({what})", $"已原地替换（{what}）"));
    }
}
