using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// Something to read or to write in, near the selection it is about.
internal abstract class Panel : Floating
{
    /// It was closed for good, not only put away.
    public Action? Ended { get; set; }
    /// Read on the thread of the input.
    private volatile bool isPinned, hasKeyboard;
    protected bool IsPinned { get => isPinned; set => isPinned = value; }

    /// `about`: what it goes next to, in pixels. `expected`: how high it can get, in units.
    protected Panel(Rectangle about, bool takesFocus, double expected = 0) : base(takesFocus)
    {
        CanBeMoved = true;
        var middle = about.Middle();
        Place = new PanelPlace(about, Screens.AreaAt(middle), Screens.ScaleAt(middle), expected).Frame;
        Activated += (_, _) => hasKeyboard = true;
        Deactivated += (_, _) => hasKeyboard = false;
        PreviewKeyDown += (_, e) => e.Handled = IsKey(e.Key == Key.System ? e.SystemKey : e.Key, Keyboard.Modifiers) || e.Handled;
        // Esc closes it although the keyboard is still in the other app.
        ContentRendered += (_, _) => { if (!IsLeaving) KeyTakers.Add(this); };
    }

    /// Closes it for good.
    public void End()
    {
        Leave();
        Ended?.Invoke();
    }

    /// Keys while it has the keyboard. An input method that is composing gets its keys first, so Enter and Esc here are really meant.
    protected virtual bool IsKey(Key key, ModifierKeys held)
    {
        if (!(key == Key.Escape && held == ModifierKeys.None || key == Key.W && held == ModifierKeys.Control)) return false;
        End();
        return true;
    }

    public override bool WantsKey(VIRTUAL_KEY key, KeyModifiers held) => key == VIRTUAL_KEY.VK_ESCAPE && held == 0 && !isPinned && !hasKeyboard;
    public override void OnKey(VIRTUAL_KEY key, KeyModifiers held) => End();
    public override void Away(bool isKey) { if (!isPinned) Leave(); }

    protected Button CloseButton(string name) => Ui.IconButton("x", $"{name} (Ctrl+W)", End, 13, 24);

    /// The keyboard comes here with the first click, except on something that does not need it.
    protected void TakesKeyboardOnClick(UIElement area) => area.PreviewMouseLeftButtonDown += (_, _) => LetTypingIn();
}
