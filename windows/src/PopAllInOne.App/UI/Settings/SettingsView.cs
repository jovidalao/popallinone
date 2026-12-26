using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

namespace PopAllInOne.App;

/// One page of the settings: groups of rows that show the settings and change them. What another part of the app changes shows up here too.
internal abstract partial class SettingsView : StackPanel
{
    protected Coordinator App { get; }
    protected SettingsStore Store => App.Store;
    protected Settings Now => App.Settings;
    private List<Action> scope = [];

    /// Stays above the page while it scrolls.
    public virtual FrameworkElement? Top => null;

    protected SettingsView(Coordinator app) => (App, Margin) = (app, new(28, 24, 28, 32));

    protected void Set(Action<Settings> edit) => Store.Change(edit);

    // MARK: Staying current

    /// Runs now, and again after every change of the settings.
    protected void Always(Action update) { scope.Add(update); update(); }

    public void Refresh() { foreach (var update in scope.ToArray()) update(); }

    /// A part that is built again whenever `key` has changed.
    protected Border Live(Func<object?> key, Func<UIElement?> build)
    {
        var box = new Border();
        object? last = new();
        List<Action> mine = [];
        Always(() =>
        {
            var now = key();
            if (Equals(now, last)) { foreach (var update in mine.ToArray()) update(); return; }
            (last, mine) = (now, []);
            var outer = scope;
            scope = mine;
            try { box.Child = build(); }
            finally { scope = outer; }
        });
        return box;
    }

    // MARK: Groups and rows

    protected void Header(string title, string subtitle) => Children.Add(Ui.Column(4, Ui.Label(title, 22, null, true), Ui.Label(subtitle, 13, Theme.Secondary)));

    /// A card with rows. `end`: beside the title.
    protected StackPanel Group(string? title = null, string? subtitle = null, UIElement? end = null)
    {
        var rows = new StackPanel();
        this.Put(Ui.Column(8,
            title is null ? null : Ui.Column(2, Ui.Spread(8, Ui.Label(title, 13, null, true), end), subtitle is null ? null : Ui.Label(subtitle, 12, Theme.Muted)).Pad(2, 0, 2, 0),
            Ui.Box(rows, Theme.Card, 10, default, Theme.Hairline)), 22);
        return rows;
    }

    /// Adds something to a group, with a line above it.
    protected static T Add<T>(StackPanel group, T row, bool hasLine = true) where T : UIElement
    {
        if (hasLine && group.Children.Count > 0) group.Children.Add(Ui.Line().With(l => l.Margin = new(16, 0, 0, 0)));
        group.Children.Add(row);
        return row;
    }

    protected static FrameworkElement Row(string title, string? subtitle = null, string? icon = null, params UIElement?[] controls)
    {
        foreach (var control in controls.OfType<FrameworkElement>()) control.VerticalAlignment = VerticalAlignment.Center;
        var text = Ui.Column(2, Ui.Label(title, 13), string.IsNullOrEmpty(subtitle) ? null : Ui.Label(subtitle, 12, Theme.Muted));
        text.VerticalAlignment = VerticalAlignment.Center;
        var row = Ui.Spread(12, text, controls);
        if (icon is not null)
        {
            var sign = Ui.Icon(icon, 16, Theme.Secondary).Pad(0, 0, 12, 0);
            DockPanel.SetDock(sign, Dock.Left);
            row.Children.Insert(0, sign);
        }
        (row.Margin, row.MinHeight) = (new(16, 10, 14, 10), 30);
        return row;
    }

    protected void SwitchRow(StackPanel group, string title, string? subtitle, string? icon, Func<Settings, bool> get, Action<Settings, bool> set) =>
        Add(group, Row(title, subtitle, icon, SwitchFor(title, get, set)));

    protected System.Windows.Controls.Primitives.ToggleButton SwitchFor(string name, Func<Settings, bool> get, Action<Settings, bool> set)
    {
        var control = Ui.Switch(name, get(Now), isOn => Set(s => set(s, isOn)));
        Always(() => control.IsChecked = get(Now));
        return control;
    }

    protected ComboBox ChoiceFor<T>(string name, IEnumerable<(T Value, string Title)> choices, Func<Settings, T> get, Action<Settings, T> set, double width = 200)
    {
        var box = Parts.Choice(name, choices, get(Now), value => { if (!Equals(value, get(Now))) Set(s => set(s, value)); });
        box.Width = width;
        Always(() => box.SelectedItem = box.Items.OfType<ComboBoxItem>().FirstOrDefault(i => Equals(i.Tag, get(Now))));
        return box;
    }

    /// Follows every letter. While the user types in it nothing else writes into it.
    protected Field FieldFor(string name, string hint, Func<Settings, string> get, Action<Settings, string> set, int lines = 1, bool isMono = false)
    {
        Field field = null!;
        field = new(hint, get(Now), text => { if (text != get(Now)) Set(s => set(s, text)); }, lines, isMono: isMono);
        AutomationProperties.SetName(field.Box, name);
        Always(() => { if (!field.Box.IsKeyboardFocusWithin && field.Text != get(Now)) field.Text = get(Now); });
        return field;
    }

    protected static Button Small(string title, Action run, string look = "Soft", string? icon = null) =>
        Ui.Button(icon is null ? title : Ui.Row(5, Ui.Icon(icon, 13), Ui.Label(title, 12, null, false, false)), run, look, title).With(b => (b.FontSize, b.MinHeight, b.VerticalAlignment) = (12, 28, VerticalAlignment.Center));

    /// A row that leads somewhere else.
    protected static void LinkRow(StackPanel group, string title, string? subtitle, string icon, string link) =>
        Add(group, Row(title, subtitle, icon, Small(L("Open", "打开"), () => Shell.Open(link)).With(b => AutomationProperties.SetName(b, L($"Open {title}", $"打开{title}")))));

    /// A sentence in a group without rows.
    protected static FrameworkElement Note(string text) => Ui.Label(text, 12, Theme.Muted).Pad(16, 14, 16, 14);
}
