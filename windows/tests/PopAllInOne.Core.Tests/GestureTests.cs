using System.Drawing;

namespace PopAllInOne.Tests;

public class GestureTests
{
    private readonly GestureWatch watch = new();
    private readonly List<Gesture> selected = [];
    private int dismissed;

    public GestureTests()
    {
        watch.Selected += selected.Add;
        watch.Dismissed += _ => dismissed++;
    }

    private void Drag(Point from, Point to, double at, double ms = 200, KeyModifiers held = 0, bool isCarrying = false)
    {
        watch.Press(from, held, at);
        watch.Move(new((from.X + to.X) / 2, (from.Y + to.Y) / 2), held);
        watch.Release(to, held, at + ms, isCarrying);
    }

    [Fact]
    public void AFastShortDragSelectsAndSmallScrollsDoNotCloseTheBar()
    {
        Drag(new(100, 200), new(104, 200), 10_000, 8);
        Assert.Equal((new Point(100, 200), new Point(104, 200), 1), (selected.Single().Down, selected[0].Up, selected[0].Clicks));
        Assert.True(watch.IsCurrent(selected[0].Id));
        Assert.Equal(1, dismissed); // by pressing
        watch.Scroll(new(104, 200), -20, 10_060); // fingers leaving a touchpad
        watch.Scroll(new(104, 200), -20, 10_070);
        Assert.Equal(1, dismissed);
        Assert.True(watch.IsCurrent(selected[0].Id));
        watch.Scroll(new(104, 200), -120, 10_600);
        Assert.Equal(2, dismissed);
        Assert.False(watch.IsCurrent(selected[0].Id));
        // A plain click selects nothing.
        Drag(new(300, 300), new(301, 300), 20_000);
        Assert.Single(selected);
    }

    [Fact]
    public void SeveralClicksAndShiftSelect()
    {
        Drag(new(200, 300), new(200, 300), 1000, 50);
        Drag(new(201, 300), new(201, 300), 1200, 50);
        Assert.Equal(2, selected.Single().Clicks);
        Drag(new(201, 301), new(201, 301), 1400, 50);
        Assert.Equal(3, selected[^1].Clicks);
        Drag(new(400, 300), new(400, 300), 1500, 50); // somewhere else
        Drag(new(400, 300), new(400, 300), 3000, 50); // too late
        Assert.Equal(2, selected.Count);
        watch.Press(new(400, 500), 0, 5000);
        watch.Release(new(400, 500), KeyModifiers.Shift, 5010);
        Assert.True(selected[^1].IsShift);
        Assert.Equal(3, selected.Count);
    }

    [Fact]
    public void ScrollingWhileSelectingIsFineAndTheRightButtonCancels()
    {
        foreach (var isCancelled in new[] { false, true })
        {
            watch.Press(new(0, 0), 0, 0);
            watch.Scroll(new(0, 0), 480, 10);
            if (isCancelled) watch.Other(new(0, 0));
            watch.Release(new(20, 10), 0, 100);
            Assert.Single(selected);
        }
    }

    [Fact]
    public void MovingAFileOrAWindowSelectsNothing()
    {
        Drag(default, new(200, 0), 0, isCarrying: true);
        Assert.Empty(selected);
        var frame = new Rectangle(10, 10, 800, 600);
        (watch.WindowAt, watch.FrameOf) = (_ => 7, w => w == 7 ? frame : null);
        watch.Press(new(50, 20), 0, 1000);
        frame.Offset(100, 0);
        watch.Release(new(150, 20), 0, 1300);
        watch.Press(new(150, 20), 0, 3000);
        frame.Width += 50;
        watch.Release(new(200, 20), 0, 3300);
        Assert.Empty(selected);
        Drag(new(50, 100), new(200, 100), 5000);
        Assert.Equal(7, selected.Single().Window);
    }

    [Fact]
    public void TheSuppressKeyAndPopupsKeepTheBarAway()
    {
        watch.Suppress = () => SuppressModifier.Option;
        Drag(default, new(100, 0), 0, held: KeyModifiers.Alt);
        watch.Press(default, 0, 1000);
        watch.Move(new(50, 0), KeyModifiers.Alt); // for a moment only
        watch.Release(new(100, 0), 0, 1500);
        Assert.Empty(selected);
        var before = dismissed;
        watch.IsOnPopup = p => p.X < 0;
        Drag(new(-10, 0), new(-100, 0), 3000);
        watch.Scroll(new(-10, 0), 480, 9000);
        watch.Other(new(-10, 0));
        Assert.Equal((0, before), (selected.Count, dismissed));
        Drag(new(50, 0), new(-10, 0), 11_000); // ends on the bar
        Assert.Empty(selected);
        watch.IsOnOwnWindow = p => p.Y > 500;
        before = dismissed;
        Drag(new(50, 600), new(90, 600), 15_000);
        Assert.Equal((0, before + 1), (selected.Count, dismissed));
    }

    [Fact]
    public void OnADenseScreenTheMouseMustGoFurther()
    {
        watch.ScaleAt = _ => 2;
        Drag(default, new(4, 0), 0);
        Assert.Empty(selected);
        Drag(new(0, 100), new(6, 100), 5000);
        Assert.Single(selected);
    }

    [Fact]
    public void CopyTwiceCountsOnlyWhenFast()
    {
        var copy = new DoubleCopy();
        Assert.Null(copy.Press(1000, 5));
        Assert.Equal(5u, copy.Press(1300, 6));
        Assert.Null(copy.Press(1400, 7)); // the third is a first again
        Assert.Null(copy.Press(2000, 8));
        Assert.Equal(8u, copy.Press(2200, 9));
    }

    [Fact]
    public void TheBarGoesWhereTheTextIsOrElseToTheMouse()
    {
        Rectangle desktop = new(0, 0, 1920, 1080);
        Rectangle? Anchor(bool isUnderMouse, params RectangleF[] lines) => SelectionRules.Anchor(lines, new(300, 205), new(500, 210), desktop, 1, isUnderMouse);
        Assert.Equal(new Rectangle(290, 200, 220, 20), Anchor(true, new RectangleF(290, 200, 220, 20)));
        Assert.Equal(new Rectangle(100, 200, 700, 40), Anchor(true, new RectangleF(290, 200, 510, 20), new RectangleF(100, 220, 300, 20)));
        Assert.Equal(new Rectangle(300, 193, 200, 27), Anchor(true)); // the app does not say
        Assert.Equal(new Rectangle(300, 193, 200, 27), Anchor(true, new RectangleF(-9000, 0, 10, 10), new RectangleF(0, 0, 0, 0)));
        Assert.Equal(new Rectangle(476, 198, 48, 26), Anchor(true, new RectangleF(100, 100, 700, 600))); // several paragraphs
        Assert.Null(Anchor(false, new RectangleF(1500, 900, 200, 20))); // an old selection elsewhere
        Assert.Equal(new Rectangle(300, 193, 200, 27), Anchor(true, new RectangleF(1500, 900, 200, 20))); // right under the mouse: wrong numbers
        Assert.Equal(new Rectangle(476, 588, 48, 26), SelectionRules.AtMouse(new(300, 200), new(500, 600), 1));

        Rectangle editor = new(-900, 120, 350, 240);
        Assert.True(SelectionRules.Misses(editor, new(-210, 185), new(-100, 185)));
        Assert.False(SelectionRules.Misses(editor, new(-700, 185), new(-210, 185)));
        Assert.False(SelectionRules.Misses(editor, new(-210, 185), new(-700, 185)));
        Assert.False(SelectionRules.Misses(default, new(-700, 185), new(-210, 185)));
    }

    [Fact]
    public void TheSameTextMayBeSpelledDifferently()
    {
        Assert.True(SelectionRules.IsSameText("• One\n• Two", "•\tOne\r\n•\tTwo\r\n"));
        Assert.True(SelectionRules.IsSameText("a\uFFFCb", "ab"));
        Assert.False(SelectionRules.IsSameText("one", "two"));
        Assert.True(SelectionRules.DragsObjects("explorer.exe") && SelectionRules.DragsObjects("figma.exe"));
        Assert.False(SelectionRules.DragsObjects("code.exe") || SelectionRules.DragsObjects(null));
    }
}

public class ShortcutPlanTests
{
    [Fact]
    public void OneShortcutBelongsToOneActionAndNeedsAnUnusualKey()
    {
        var brush = ShortcutAction.SmartBrush.DefaultShortcut();
        var plan = ShortcutPlan.Of([(ShortcutAction.SmartBrush, brush), (ShortcutAction.ShowHistory, brush), (ShortcutAction.OpenSettings, new('C', KeyModifiers.Control)), (ShortcutAction.ForceOcr, null)]);
        Assert.Equal([ShortcutAction.SmartBrush], plan.Wanted.Select(w => w.Action));
        Assert.Equal([ShortcutAction.ShowHistory, ShortcutAction.OpenSettings], plan.Conflicts.Keys);
        Assert.Contains(ShortcutAction.SmartBrush.Title(), plan.Conflicts[ShortcutAction.ShowHistory]);
        var defaults = Enum.GetValues<ShortcutAction>().Select(a => a.DefaultShortcut()).OfType<HotKey>().ToList();
        Assert.Equal(defaults.Count, defaults.Distinct().Count());
        Assert.All(defaults, d => Assert.Null(d.Problem));
    }
}
