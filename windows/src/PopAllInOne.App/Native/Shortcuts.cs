using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Input.KeyboardAndMouse;

namespace PopAllInOne.App;

/// Our shortcuts in every app.
internal sealed class Shortcuts
{
    private readonly InputThread input;
    private List<ShortcutAction> registered = [];

    /// Comes on the input thread.
    public event Action<ShortcutAction>? Pressed;
    public event Action? Changed;
    /// Why the shortcut of an action does not work.
    public IReadOnlyDictionary<ShortcutAction, string> Conflicts { get; private set; } = new Dictionary<ShortcutAction, string>();
    public bool IsSuspended { get; private set; }

    public Shortcuts(InputThread input)
    {
        this.input = input;
        input.HotKeyPressed += id =>
        {
            Keys.HideShortcut();
            Pressed?.Invoke((ShortcutAction)id);
        };
    }

    public async Task Register(Settings settings)
    {
        var plan = ShortcutPlan.Of(Enum.GetValues<ShortcutAction>().Select(a => (a, settings.Shortcut(a))));
        var conflicts = new Dictionary<ShortcutAction, string>(plan.Conflicts);
        await input.Ask(() =>
        {
            Release();
            foreach (var (action, key) in plan.Wanted)
            {
                if (PInvoke.RegisterHotKey(input.Window, (int)action, (HOT_KEY_MODIFIERS)key.Modifiers | HOT_KEY_MODIFIERS.MOD_NOREPEAT, (uint)key.Key)) registered.Add(action);
                else conflicts[action] = Marshal.GetLastPInvokeError() == (int)WIN32_ERROR.ERROR_HOTKEY_ALREADY_REGISTERED ? L($"{key} is already used by Windows or another app", $"{key} 已被系统或其他软件占用，未生效")
                    : L($"{key} could not be registered (error {Marshal.GetLastPInvokeError()})", $"{key} 注册失败（错误 {Marshal.GetLastPInvokeError()}）");
            }
            return true;
        });
        (Conflicts, IsSuspended) = (conflicts, false);
        Changed?.Invoke();
    }

    /// Gives all keys back while the user presses a new shortcut in Settings.
    public async Task Suspend()
    {
        IsSuspended = true;
        await input.Ask(() => { Release(); return true; });
    }

    private void Release()
    {
        foreach (var action in registered) PInvoke.UnregisterHotKey(input.Window, (int)action);
        registered = [];
    }
}
