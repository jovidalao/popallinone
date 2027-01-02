using System.Diagnostics;

namespace PopAllInOne.App.Tests;

[Collection("app")]
public sealed class DiagBars(WholeApp app)
{
    [Fact]
    public void Bars()
    {
        if (Environment.GetEnvironmentVariable("PROBE_LOG") is not { } log) return;
        var (count, wrong) = (0, 0);
        for (var watch = Stopwatch.StartNew(); watch.Elapsed.TotalMinutes < 11; count++)
        {
            app.Reset();
            using var target = new Target();
            foreach (var turn in new[] { 1, 2 })
            {
                var start = target.At("editor", 4);
                Mouse.MoveTo(start);
                Target.Until(() => AppWindow.Front.ProcessId == target.ProcessId && AppWindow.At(start).ProcessId == target.ProcessId, "the editor");
                Mouse.Drag(start, target.At("editor", 15), rest: 90);
                var one = Stopwatch.StartNew();
                while (!app.IsOpen<BarWindow>() && one.ElapsedMilliseconds < 4000) Thread.Sleep(20);
                if (!app.IsOpen<BarWindow>())
                {
                    wrong++;
                    File.AppendAllText(log, $"{DateTime.UtcNow:HH:mm:ss.fff} #{count}.{turn} NO BAR\n{Hunt.Dump(60)}\n\n");
                }
                app.Reset();
                Thread.Sleep(600); // no double click
            }
        }
        File.AppendAllText(log, $"TOTAL {count * 2} wrong {wrong}\n");
    }
}

public sealed class DiagCopies
{
    [Fact]
    public async Task Copies()
    {
        if (Environment.GetEnvironmentVariable("PROBE_LOG") is not { } log) return;
        using var stage = new Stage();
        using var target = new Target();
        stage.Clipboard.Write("mine");
        var silent = target["silent"];
        var (count, wrong) = (0, 0);
        for (var watch = Stopwatch.StartNew(); watch.Elapsed.TotalMinutes < 11; count++)
        {
            var text = (await stage.Select(() => Mouse.Drag(new(silent.X + 20, silent.Y + 20), new(silent.X + 200, silent.Y + 20))))?.Text;
            if (text == "text of a silent app" && stage.Clipboard.Text == "mine") continue;
            wrong++;
            File.AppendAllText(log, $"{DateTime.UtcNow:HH:mm:ss.fff} #{count} read {text ?? "nothing"}, {stage.Gestures.Count} gestures, now {stage.Clipboard.Text}\n{Hunt.Dump(60)}\n\n");
            await Task.Delay(1500, TestContext.Current.CancellationToken);
            stage.Clipboard.Write("mine");
        }
        File.AppendAllText(log, $"TOTAL {count} wrong {wrong}\n");
    }
}
