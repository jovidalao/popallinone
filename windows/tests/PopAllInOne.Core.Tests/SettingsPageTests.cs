namespace PopAllInOne.Tests;

/// What the pages of the settings do beyond showing a value.
public class SettingsPageTests
{
    private static List<ActionItem> Rows(Settings s, PayloadKind kind = PayloadKind.Text) => [.. Bar.All(s, []).Where(a => a.Takes(kind))];

    /// The buttons that the bar really shows for a plain text that no rule knows, without the slot for what fits.
    private static List<string> Buttons(Settings s)
    {
        var capture = new Capture { Source = CaptureSource.MouseSelection, Text = "nothing special here at all, only words", IsEditable = true, Anchor = default, Screen = default };
        var primary = ActionItem.Split(Bar.Build(capture, ContentDetector.Analyze(capture.Text!, s.SmartDetection), s, []), s.MaxPrimaryActions).Primary;
        return [.. primary.Select(a => a.Id)];
    }

    [Fact]
    public void TheLineIsWhereTheBarReallyEnds()
    {
        var s = new Settings();
        for (s.MaxPrimaryActions = BarOrder.Least; s.MaxPrimaryActions <= 8; s.MaxPrimaryActions++)
        {
            var rows = Rows(s);
            var line = BarOrder.Line(s, rows);
            Assert.NotNull(line);
            var above = rows.Take(line.Value + 1).Select(a => a.Id).Where(id => id != BarOrder.AskAi).ToList();
            Assert.Equal(BarOrder.Fixed(s), above.Count);
            Assert.Equal(above, Buttons(s).Take(above.Count));
            Assert.Contains(BarOrder.AskAi, Buttons(s));
        }
    }

    [Fact]
    public void DroppingTheLineOnARowGivesThatRowAButton()
    {
        var s = new Settings();
        var rows = Rows(s);
        var at = rows.FindLastIndex(r => r.Id != BarOrder.AskAi && rows.IndexOf(r) < 6);
        BarOrder.DropLine(s, rows, at);
        Assert.Equal(at, BarOrder.Line(s, rows));
        BarOrder.DropLine(s, rows, 0);
        Assert.Equal((1, 4), (BarOrder.Fixed(s), s.MaxPrimaryActions)); // that one, what fits, AI and •••
        BarOrder.DropLine(s, rows, rows.Count - 1);
        Assert.InRange(s.MaxPrimaryActions, BarOrder.Least, BarOrder.Most);
        BarOrder.Enable(s, BarOrder.AskAi, false);
        BarOrder.DropLine(s, rows, 2);
        Assert.Equal(rows.Take(3).Count(r => r.Id != BarOrder.AskAi), BarOrder.Fixed(s));
    }

    [Fact]
    public void ARowMovesAndTheOtherKindStaysWhereItWas()
    {
        var s = new Settings();
        List<string> pictures = [.. Rows(s, PayloadKind.Image).Where(a => !a.Takes(PayloadKind.Text)).Select(a => a.Id)];
        var rows = Rows(s);
        BarOrder.Move(s, [], rows, 0, 2);
        Assert.Equal([rows[1].Id, rows[2].Id, rows[0].Id, rows[3].Id], Rows(s).Take(4).Select(a => a.Id));
        BarOrder.Move(s, [], Rows(s), 2, 0);
        Assert.Equal(rows.Select(a => a.Id), Rows(s).Select(a => a.Id));
        BarOrder.Move(s, [], Rows(s), 3, 99);
        Assert.Equal(rows.Select(a => a.Id), Rows(s).Select(a => a.Id));
        Assert.Equal(pictures, Rows(s, PayloadKind.Image).Where(a => !a.Takes(PayloadKind.Text)).Select(a => a.Id));
    }

    [Fact]
    public void AnActionIsInOneFolderAndTakesNoButtonThere()
    {
        var s = new Settings { ActionFolders = [new() { Id = "folder.a", Title = "A" }, new() { Id = "folder.b", Title = "B" }] };
        var before = BarOrder.Line(s, Rows(s))!.Value;
        BarOrder.PutInto(s, "builtin.copy", "folder.a");
        BarOrder.PutInto(s, "builtin.copy", "folder.b");
        Assert.Empty(s.ActionFolders[0].ActionIds);
        Assert.Equal(["builtin.copy"], s.ActionFolders[1].ActionIds);
        Assert.DoesNotContain("builtin.copy", Buttons(s));
        Assert.True(BarOrder.Line(s, Rows(s)) > before);
        BarOrder.PutInto(s, "builtin.copy", null);
        Assert.Empty(s.ActionFolders[1].ActionIds);
    }

    [Fact]
    public void AnEditedPromptIsKeptOnlyWhileItDiffers()
    {
        var s = new Settings();
        Assert.False(PromptEdits.IsEdited(s, "ai.explain"));
        PromptEdits.SetText(s, "ai.explain", "Explain {{input}} to a child");
        Assert.True(PromptEdits.IsEdited(s, "ai.explain"));
        Assert.Equal("Explain {{input}} to a child", PromptAction.Find("ai.explain", s.PromptActions, s.AiPromptOverrides)!.PromptTemplate);
        PromptEdits.Restore(s, "ai.explain");
        Assert.Empty(s.AiPromptOverrides);
        // One of the few that are in the settings themselves.
        var saved = s.PromptActions[0].Id;
        PromptEdits.SetText(s, saved, "x {{input}}");
        Assert.True(PromptEdits.IsEdited(s, saved));
        PromptEdits.Restore(s, saved);
        Assert.False(PromptEdits.IsEdited(s, saved));

        var own = PromptEdits.Add(s);
        Assert.Null(PromptEdits.IsEdited(s, own));
        PromptEdits.SetTitle(s, own, "Mine");
        PromptEdits.SetText(s, own, "Do it: {{input}}");
        Assert.Equal(("Mine", "Do it: {{input}}"), (s.PromptActions[^1].Title, s.PromptActions[^1].PromptTemplate));
        Assert.Equal(PromptAction.BuiltIn.Select(p => p.Id).Order(), PromptEdits.Groups.SelectMany(g => g.Items.Select(i => i.Prompt.Id)).Order());
    }

    [Fact]
    public void TheReportOfAProblemHasNothingOfTheUser()
    {
        foreach (var language in new[] { AppLanguage.English, AppLanguage.SimplifiedChinese }) Check.In(language, HasNothingOfTheUser);
    }

    private static void HasNothingOfTheUser()
    {
        var s = new Settings { AppRules = [new() { BundleIdentifier = "website:secret.example.com", AppName = "secret.example.com", DisableSelectionPopup = true }] };
        var report = Diagnostics.Report(s, true, false, new(DateTimeOffset.UtcNow, CaptureSource.MouseSelection, "Notepad", "notepad.exe", "my secret text",
            string.Join(" · ", L("Color #C0FFEE", "色值 #C0FFEE"), L("Math = 4242", "计算 = 4242"), "JSON"), true, 41));
        Assert.Contains("Notepad (notepad.exe) · 41 ms", report);
        Assert.Contains(L("Color · Math · JSON", "色值 · 计算 · JSON"), report);
        foreach (var part in new[] { "secret", "C0FFEE", "4242" }) Assert.DoesNotContain(part, report);
        Assert.Contains(L("(Paused)", "暂停中"), report);
    }
}
