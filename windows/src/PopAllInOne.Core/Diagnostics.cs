using System.Runtime.InteropServices;

namespace PopAllInOne;

/// What a user can paste into a report of a problem: versions, switches and how long the last selection took.
/// Never selected text, recognized text, pictures, links or entries of the history.
public static class Diagnostics
{
    /// A tag like `Color #FF0000` or `Math = 42` carries what was selected. Only the word for its kind stays.
    public static string KindsOnly(string tags)
    {
        string[] withValue = ["Color ", "Time ", "Math ", "Cron ", "色值 ", "时间 ", "计算 "];
        return string.Join(" · ", tags.Split(" · ").Select(t => withValue.FirstOrDefault(t.StartsWith)?.TrimEnd() ?? t));
    }

    public static string Report(Settings settings, bool isPaused, bool isHistoryBlocked, SelectionDiagnostic? last)
    {
        static string OnOff(bool isOn) => isOn ? L("On", "开") : L("Off", "关");
        var encryption = !settings.HistoryEncryptionEnabled ? L("Off (Plaintext)", "关（明文）")
            : isHistoryBlocked ? L("On (key unavailable, memory-only)", "开（密钥不可用，仅内存）") : L("On (AES-256)", "开（AES-256）");
        var pause = isPaused ? L(" (Paused)", "（暂停中）") : "";
        List<string> lines =
        [
            $"PopAllInOne {AppInfo.Version} ({RuntimeInformation.ProcessArchitecture})",
            $"{RuntimeInformation.OSDescription} ({RuntimeInformation.OSArchitecture})",
            L($"Auto-Popup: {OnOff(settings.IsSelectionEnabled)}{pause} · Ctrl+C Ctrl+C: {OnOff(settings.DoubleCopySummonEnabled)}", $"自动弹出: {OnOff(settings.IsSelectionEnabled)}{pause} · Ctrl+C Ctrl+C: {OnOff(settings.DoubleCopySummonEnabled)}"),
            L($"History: {settings.HistoryRetention.Title()} · Max {settings.MaxHistoryItems} items · Encryption: {encryption}", $"历史记录: {settings.HistoryRetention.Title()} · 上限 {settings.MaxHistoryItems} 条 · 加密: {encryption}"),
            L($"Per-App Rules: {settings.AppRules.Count}", $"按应用规则: {settings.AppRules.Count} 条")
        ];
        if (last is { } d)
            lines.Add(L($"Last Capture: {d.Source} · {d.AppName} ({d.AppId}) · {d.LatencyMs} ms · {(d.IsEditable ? "Editable" : "Read-Only")} · Kind {KindsOnly(d.Tags)}",
                $"最近一次捕获: {d.Source} · {d.AppName} ({d.AppId}) · {d.LatencyMs} ms · {(d.IsEditable ? "可编辑" : "只读")} · 类型 {KindsOnly(d.Tags)}"));
        return string.Join("\n", lines);
    }
}
