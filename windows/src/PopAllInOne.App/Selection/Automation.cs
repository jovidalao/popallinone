using System.Collections.Concurrent;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;
using static Windows.Win32.UI.Accessibility.UIA_CONTROLTYPE_ID;
using static Windows.Win32.UI.Accessibility.UIA_PATTERN_ID;
using static Windows.Win32.UI.Accessibility.UIA_PROPERTY_ID;

namespace PopAllInOne.App;

/// What an app says about its selection. `Lines` are the boxes of its lines, in pixels.
internal sealed record SelectedText(string Text, IReadOnlyList<RectangleF> Lines, IUIAutomationElement Element, IUIAutomationTextRange Range);

/// A web page, as the browser describes it.
internal sealed record WebPage(string Title, string Url);

/// Questions to the accessibility interface of other apps. One thread asks them all, so that an app that does not answer holds up nothing else.
/// All methods but `Run` belong on that thread. An app that answers with an error counts as one that says nothing.
internal sealed class Automation : IDisposable
{
    /// Longer selections are cut by nobody: such an app is asked for a copy instead.
    private const int MaxLength = 1_000_000;

    private readonly BlockingCollection<Action> work = [];
    private IUIAutomation2 api = null!;
    private IUIAutomationCacheRequest basics = null!;
    private IUIAutomationTreeWalker walker = null!;

    public Automation()
    {
        new Thread(() =>
        {
            api = (IUIAutomation2)new CUIAutomation8();
            (api.ConnectionTimeout, api.TransactionTimeout) = (200, 200);
            basics = api.CreateCacheRequest();
            foreach (var property in new[] { UIA_ControlTypePropertyId, UIA_IsPasswordPropertyId, UIA_BoundingRectanglePropertyId, UIA_IsTextPatternAvailablePropertyId, UIA_IsValuePatternAvailablePropertyId, UIA_ValueIsReadOnlyPropertyId, UIA_FrameworkIdPropertyId, UIA_IsKeyboardFocusablePropertyId, UIA_ProcessIdPropertyId })
                basics.AddProperty(property);
            walker = api.RawViewWalker;
            foreach (var action in work.GetConsumingEnumerable()) action();
        }) { IsBackground = true, Name = "Automation" }.Start();
    }

    public Task<T> Run<T>(Func<T> question)
    {
        var answer = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        work.Add(() => { try { answer.SetResult(question()); } catch (Exception e) { answer.SetException(e); } });
        return answer.Task;
    }

    public void Dispose() => work.CompleteAdding();

    private static T? Try<T>(Func<T?> ask)
    {
        try { return ask(); }
        catch (Exception e) when (e is COMException or InvalidCastException or NullReferenceException or ArgumentException or TimeoutException or UnauthorizedAccessException or InvalidOperationException or NotImplementedException) { return default; }
    }

    /// Windows hands these strings over, so they have to be freed.
    private static unsafe string? Read(BSTR text)
    {
        try { return text.ToString(); }
        finally { Marshal.FreeBSTR((nint)text.Value); }
    }

    // MARK: Elements

    /// Our own windows are never asked: they answer on the thread of the interface, which may be waiting.
    /// While a window of ours fades in, the mouse still goes through it, but UI Automation finds it already. So what it finds is checked too:
    /// the bar would take its own buttons for a popup of the app, and move out of their way.
    public IUIAutomationElement? At(Point p) => AppWindow.At(p).IsOurs ? null : NotOurs(Try(() => api.ElementFromPointBuildCache(p, basics)));
    public IUIAutomationElement? Focused => AppWindow.Front.IsOurs ? null : NotOurs(Try(() => api.GetFocusedElementBuildCache(basics)));
    private static IUIAutomationElement? NotOurs(IUIAutomationElement? e) => e is not null && Try(() => e.CachedProcessId) != Environment.ProcessId ? e : null;
    public IUIAutomationElement? Parent(IUIAutomationElement e) => Try(() => walker.GetParentElementBuildCache(e, basics));
    public bool IsSame(IUIAutomationElement? a, IUIAutomationElement? b) => a is not null && b is not null && Try(() => (bool)api.CompareElements(a, b));

    public static UIA_CONTROLTYPE_ID Kind(IUIAutomationElement? e) => e is null ? 0 : Try(() => e.CachedControlType);
    public static bool IsPassword(IUIAutomationElement? e) => e is not null && Try(() => (bool)e.CachedIsPassword);
    public static Rectangle Frame(IUIAutomationElement e) => Try(() => (Rectangle)e.CachedBoundingRectangle);
    private static bool Is(IUIAutomationElement e, UIA_PROPERTY_ID property) => Try(() => e.GetCachedPropertyValue(property) is true);
    public static bool HasText(IUIAutomationElement e) => Is(e, UIA_IsTextPatternAvailablePropertyId);

    /// Nobody selects text by pressing the mouse on one of these.
    public static bool IsControl(IUIAutomationElement? e) => Kind(e) is UIA_ButtonControlTypeId or UIA_CheckBoxControlTypeId or UIA_RadioButtonControlTypeId or UIA_SliderControlTypeId or UIA_SpinnerControlTypeId or UIA_ScrollBarControlTypeId
        or UIA_SplitButtonControlTypeId or UIA_ThumbControlTypeId or UIA_TitleBarControlTypeId or UIA_MenuControlTypeId or UIA_MenuBarControlTypeId or UIA_MenuItemControlTypeId or UIA_SeparatorControlTypeId or UIA_TabItemControlTypeId
        or UIA_HeaderControlTypeId or UIA_HeaderItemControlTypeId;

    /// The makers of these answer truthfully that nothing is selected. A browser does not know what a page draws by itself, as Google Docs does.
    public static bool IsTrusted(IUIAutomationElement? e) => e is not null && HasText(e) && Try(() => Read(e.CachedFrameworkId)) is "Win32" or "WPF" or "WinForm" or "XAML";

    public static bool IsEditable(IUIAutomationElement? e, SelectedText? source = null)
    {
        if (IsPassword(e) || IsPassword(source?.Element)) return false;
        if (e is not null && Is(e, UIA_IsValuePatternAvailablePropertyId) && Kind(e) != UIA_DocumentControlTypeId)
            return Try(() => e.GetCachedPropertyValue(UIA_ValueIsReadOnlyPropertyId) is false) && Kind(e) is UIA_EditControlTypeId or UIA_ComboBoxControlTypeId or UIA_GroupControlTypeId or UIA_CustomControlTypeId;
        if (source is not null && Try(() => source.Range.GetAttributeValue(UIA_TEXTATTRIBUTE_ID.UIA_IsReadOnlyAttributeId)) is bool readOnly) return !readOnly;
        return e is not null && (Is(e, UIA_IsValuePatternAvailablePropertyId)
            ? Try(() => e.GetCachedPropertyValue(UIA_ValueIsReadOnlyPropertyId) is false) && Kind(e) == UIA_DocumentControlTypeId
            : HasText(e) && IsWritable(e));
    }

    /// Without a value of its own a text says on each of its parts whether it can be changed.
    private static bool IsWritable(IUIAutomationElement e) => Try(() => ((IUIAutomationTextPattern)e.GetCurrentPattern(UIA_TextPatternId)).DocumentRange.GetAttributeValue(UIA_TEXTATTRIBUTE_ID.UIA_IsReadOnlyAttributeId) is false);

    // MARK: Selections

    public static SelectedText? Selection(IUIAutomationElement? e) => e is null || !HasText(e) ? null : Try(() =>
    {
        var ranges = ((IUIAutomationTextPattern)e.GetCurrentPattern(UIA_TextPatternId)).GetSelection();
        if (ranges is null || ranges.Length == 0) return null;
        var (text, lines) = (new StringBuilder(), new List<RectangleF>());
        for (var i = 0; i < Math.Min(ranges.Length, 200); i++) // several at once: columns of a table, places in a code editor
        {
            var part = Text(ranges.GetElement(i));
            if (part.Length == 0) continue;
            if (text.Length > 0) text.Append('\n');
            text.Append(part);
            if (i < 20) lines.AddRange(Boxes(ranges.GetElement(i)));
        }
        return text.Length == 0 || text.Length >= MaxLength || string.IsNullOrWhiteSpace(text.ToString()) ? null : new SelectedText(text.ToString(), lines, e, ranges.GetElement(0));
    });

    public static bool IsSameRange(IUIAutomationTextRange a, IUIAutomationTextRange b) => Try(() => (bool)a.Compare(b));

    private static string Text(IUIAutomationTextRange range)
    {
        return Read(range.GetText(MaxLength)) is { } text ? Clean(text) : "";
    }

    /// Word marks the end of a table cell and a soft line break in its own way, and pictures come as one character.
    private static string Clean(string text) => text.Replace("\r\a", "\t").Replace("\a", "\t").Replace('\v', '\n').Replace("\uFFFC", "").ReplaceLineEndings("\n");

    private static unsafe List<RectangleF> Boxes(IUIAutomationTextRange range)
    {
        var array = range.GetBoundingRectangles();
        if (array is null) return [];
        try
        {
            PInvoke.SafeArrayGetLBound(array, 1, out var from);
            PInvoke.SafeArrayGetUBound(array, 1, out var to);
            var numbers = new double[Math.Max(0, to - from + 1)];
            for (var i = 0; i < numbers.Length; i++) { double number; PInvoke.SafeArrayGetElement(array, from + i, &number); numbers[i] = number; }
            return [.. numbers.Chunk(4).Where(n => n.Length == 4).Select(n => new RectangleF((float)n[0], (float)n[1], (float)n[2], (float)n[3]))];
        }
        finally { PInvoke.SafeArrayDestroy(array); }
    }

    // MARK: Web pages

    /// The page that `e` belongs to.
    public WebPage? Page(IUIAutomationElement? e, Func<bool>? hasTime = null)
    {
        WebPage? page = null;
        for (var steps = 0; e is not null && steps < 64 && hasTime?.Invoke() != false; steps++, e = Parent(e))
        {
            if (Kind(e) != UIA_DocumentControlTypeId) continue;
            // A frame inside the page is a document as well. The outermost one counts.
            if (Try(() => Read(((IUIAutomationValuePattern)e.GetCurrentPattern(UIA_ValuePatternId)).CurrentValue)) is { } url && Uri.TryCreate(url, UriKind.Absolute, out var link) && link.Scheme is "http" or "https" or "file")
                page = new(Try(() => Read(e.CurrentName)) ?? "", url);
        }
        return page;
    }

    // MARK: Text boxes

    /// The box for messages that has the focus. A search field, a list with a text field and a password do not count.
    public IUIAutomationElement? MessageBox => Focused is { } e && Kind(e) is UIA_EditControlTypeId or UIA_DocumentControlTypeId or UIA_GroupControlTypeId && IsEditable(e)
        && Try(() => Read(e.CurrentLocalizedControlType))?.Contains("search", StringComparison.OrdinalIgnoreCase) != true ? e : null;

    // MARK: Buttons

    /// The frames of the buttons in `areas`, looked for point by point: asking a page for all its buttons can take seconds. Null when the app does not answer.
    public List<Rectangle>? Buttons(IEnumerable<Rectangle> areas, double scale, Func<bool> hasTime)
    {
        var (found, answers) = (new List<Rectangle>(), 0);
        foreach (var area in areas)
        {
            for (var y = area.Top + (int)(11 * scale); y < area.Bottom; y += (int)(22 * scale))
                for (var x = area.Left + (int)(13 * scale); x < area.Right; x += (int)(26 * scale))
                {
                    if (!hasTime()) return answers > 0 ? found : null;
                    if (found.Any(f => f.Contains(x, y))) continue;
                    var e = At(new(x, y));
                    if (e is null) continue;
                    answers++;
                    // The picture on a button is an element of its own.
                    for (var step = 0; e is not null && step < 3; step++, e = Parent(e))
                        if (Kind(e) is UIA_ButtonControlTypeId or UIA_SplitButtonControlTypeId or UIA_MenuItemControlTypeId or UIA_CheckBoxControlTypeId or UIA_ComboBoxControlTypeId) { found.Add(Frame(e)); break; }
                }
            if (found.Count < 2) break; // no toolbar here, so none further away either
        }
        return answers > 0 ? found : null;
    }
}
