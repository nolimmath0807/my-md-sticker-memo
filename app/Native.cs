// Windows 창 순서와 전역 단축키를 연결합니다.
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;

namespace MemoApp;

internal static class Native
{
    [DllImport("user32.dll")] internal static extern uint GetDoubleClickTime();
    [DllImport("user32.dll")] static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int w, int h, uint flags);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(nint hwnd, int attribute, ref int value, int size);

    internal static void RoundCorners(nint hwnd)
    {
        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000)) return;
        const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
        int preference = 2; // DWMWCP_ROUND
        _ = DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref preference, sizeof(int));
    }

    public static void Stack(Window window, int after)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd != 0) SetWindowPos(hwnd, after, 0, 0, 0, 0, 0x13);
    }
    [DllImport("user32.dll")] static extern int GetWindowLong(nint hwnd, int index);
    [DllImport("user32.dll")] static extern nint GetWindow(nint hwnd, uint cmd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(nint hwnd);
    public static bool IsTopmost(Window window)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        return hwnd != 0 && (GetWindowLong(hwnd, -20) & 0x8) != 0;
    }
    public static bool IsUnderNonTopmost(Window window)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd == 0) return false;
        if ((GetWindowLong(hwnd, -20) & 0x8) == 0) return true;
        for (var prev = GetWindow(hwnd, 3); prev != 0; prev = GetWindow(prev, 3))
        {
            if (IsWindowVisible(prev) && (GetWindowLong(prev, -20) & 0x8) == 0)
                return true;
        }
        return false;
    }
    public static void ReassertTopmost(Window window)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd == 0) return;
        SetWindowPos(hwnd, -2, 0, 0, 0, 0, 0x13);
        SetWindowPos(hwnd, -1, 0, 0, 0, 0, 0x13);
    }
    public static void ForceTopmost(Window window) => Stack(window, -1);
    public static void RefreshFrame(Window window)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd != 0) SetWindowPos(hwnd, 0, 0, 0, 0, 0, 0x37); // SWP_NOSIZE | SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED
    }
    [StructLayout(LayoutKind.Sequential)]
    struct WindowPosition { public nint Window, After; public int X, Y, W, H; public uint Flags; }
    public static void KeepDesktop(nint pointer)
    {
        var position = Marshal.PtrToStructure<WindowPosition>(pointer);
        position.After = 1;
        position.Flags &= ~4u;
        Marshal.StructureToPtr(position, pointer, false);
    }
    public static IReadOnlyList<Rect> Screens(VisualScale scale) => System.Windows.Forms.Screen.AllScreens
        .OrderByDescending(s => s.Primary).Select(s => new Rect(s.WorkingArea.X / scale.X, s.WorkingArea.Y / scale.Y,
            s.WorkingArea.Width / scale.X, s.WorkingArea.Height / scale.Y)).ToArray();
    public static VisualScale Scale(Window? window = null)
    {
        var dpi = window is null ? System.Windows.Media.VisualTreeHelper.GetDpi(new System.Windows.Controls.Border()) : System.Windows.Media.VisualTreeHelper.GetDpi(window);
        return new(dpi.DpiScaleX, dpi.DpiScaleY);
    }
    public record struct VisualScale(double X, double Y);
}

internal sealed class HotkeyHost : IDisposable
{
    [DllImport("user32.dll")] static extern bool RegisterHotKey(nint hwnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(nint hwnd, int id);
    readonly HwndSource source = new(new HwndSourceParameters("MemoApp.Hotkeys") { ParentWindow = new nint(-3) });
    readonly Dictionary<int, string> registered = new();
    public event Action<string>? Pressed;
    public HotkeyHost() => source.AddHook(Handle);
    nint Handle(nint hwnd, int msg, nint wp, nint lp, ref bool handled)
    {
        if (msg == 0x312 && registered.TryGetValue((int)wp, out string? command))
        {
            handled = true;
            Pressed?.Invoke(command);
        }
        return 0;
    }
    public IEnumerable<string> Apply(Dictionary<string, string> hotkeys)
    {
        Clear();
        int id = 0;
        var failures = new List<string>();
        foreach (var (command, keys) in hotkeys)
        {
            if (string.IsNullOrWhiteSpace(keys)) continue;
            id++;
            string[] parts = keys.Split('+', StringSplitOptions.TrimEntries);
            uint modifiers = 0x4000;
            foreach (string part in parts.SkipLast(1)) modifiers |= part.ToLowerInvariant() switch
            { "alt" => 1u, "ctrl" => 2u, "shift" => 4u, "win" => 8u, _ => 0u };
            if (!Enum.TryParse(parts[^1], true, out Key key) || key == Key.None || !RegisterHotKey(source.Handle, id, modifiers, (uint)KeyInterop.VirtualKeyFromKey(key)))
                failures.Add(keys);
            else registered[id] = command;
        }
        return failures;
    }
    void Clear()
    {
        foreach (int id in registered.Keys) UnregisterHotKey(source.Handle, id);
        registered.Clear();
    }
    public void Dispose() { Clear(); source.Dispose(); }
}
