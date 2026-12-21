// 앱 시작 옵션과 메모 창 및 전체 명령을 연결합니다.
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Microsoft.Win32;

namespace MemoApp;

public partial class App : Application
{
    internal static readonly (string Key, string Label)[] Commands =
    [
        ("new", "새 메모"), ("show", "모든 메모 보이기"), ("hide", "모든 메모 숨기기"),
        ("expand", "모두 펼치기"), ("fold", "모두 접기"), ("arrange", "모두 정렬"),
        ("sidebar", "사이드바 열기"), ("search", "메모 찾기")
    ];
    internal static readonly (string Mode, string Name)[] PinModes = [("top", "항상 위에"), ("normal", "보통"), ("desktop", "바탕화면에 고정")];
    readonly Dictionary<string, MemoWindow> windows = new(StringComparer.OrdinalIgnoreCase);
    internal Settings Config { get; private set; } = new();
    internal MemoStore Store { get; private set; } = null!;
    internal bool ExplicitRoot { get; private set; }
    SidebarWindow? sidebar;
    SettingsWindow? settings;
    Tray? tray;
    HotkeyHost? hotkeys;
    Mutex? mutex;
    EventWaitHandle? signal;
    RegisteredWaitHandle? wait;
    bool ownsMutex;
    bool runningMemoBatch;
    [DllImport("kernel32.dll")] static extern bool AttachConsole(int processId);

    static string LogPath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "메모앱", "crash.log");

    static void WriteCrashLog(string kind, Exception? error)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(LogPath)!);
            File.AppendAllText(LogPath, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {kind}: {error}\n\n");
        }
        catch { }
    }

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        DispatcherUnhandledException += (_, args) =>
        {
            WriteCrashLog("DispatcherUnhandledException", args.Exception);
            if (args.Exception is IOException or UnauthorizedAccessException)
                args.Handled = true;
        };
        AppDomain.CurrentDomain.UnhandledException += (_, args) =>
            WriteCrashLog("UnhandledException", args.ExceptionObject as Exception);
        bool console = e.Args.Contains("--selfcheck") || e.Args.Contains("--import");
        if (console) AttachConsole(-1);
        try
        {
            if (e.Args.Contains("--selfcheck")) { Shutdown(SelfCheck.Run()); return; }
            string? Argument(string option)
            {
                int i = Array.IndexOf(e.Args, option);
                if (i < 0) return null;
                if (i + 1 == e.Args.Length || e.Args[i + 1].StartsWith("--"))
                    throw new ArgumentException($"{option} 뒤에 폴더 경로를 입력해 주세요.");
                return e.Args[i + 1];
            }
            string? specified = Argument("--root");
            ExplicitRoot = specified != null;
            string root = Path.GetFullPath(specified ?? Settings.DefaultRoot());
            if (Argument("--import") is { } source)
            {
                using var store = new MemoStore(root);
                Console.WriteLine($"가져온 메모 {Importer.Import(store, source)}개");
                Shutdown();
                return;
            }
            string suffix = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(root.ToUpperInvariant())))[..24];
            string instance = @"Local\MemoApp." + suffix;
            signal = new EventWaitHandle(false, EventResetMode.AutoReset, instance + ".Open");
            mutex = new Mutex(true, instance, out ownsMutex);
            if (!ownsMutex) { signal.Set(); Shutdown(); return; }
            wait = ThreadPool.RegisterWaitForSingleObject(signal, (_, _) => Dispatcher.BeginInvoke(() => OpenSidebar()), null, Timeout.Infinite, false);

            // Google Drive 등 가상 드라이브가 로그인 직후 아직 연결되지 않았을 때 잠시 대기합니다.
            string? driveRoot = Path.GetPathRoot(root);
            for (int retry = 0; retry < 30 && !string.IsNullOrEmpty(driveRoot) && !Directory.Exists(driveRoot); retry++)
                Thread.Sleep(1000);

            Config = Settings.Load(root);
            Store = new MemoStore(root);
            Store.Added += SyncVisibility;
            Store.Changed += OnChanged;
            Store.Removed += memo => CloseMemo(memo.Path);
            Store.Moved += OnMoved;
            sidebar = new SidebarWindow(this);
            sidebar.Show();
            Store.Refreshed += sidebar.Refresh;
            foreach (var memo in Store.Memos.Values.ToArray()) SyncVisibility(memo);
            tray = new Tray(this);
            hotkeys = new HotkeyHost();
            hotkeys.Pressed += Execute;
            ApplySettings();
            SystemEvents.DisplaySettingsChanged += DisplayChanged;
        }
        catch (Exception error)
        {
            if (console) Console.Error.WriteLine(error.Message);
            else MessageBox.Show(error.Message, "메모앱");
            Shutdown(1);
        }
    }

    void DisplayChanged(object? sender, EventArgs e) => Dispatcher.BeginInvoke(() =>
    {
        foreach (var window in windows.Values.ToArray()) MakeVisible(window.Memo, window);
        sidebar?.Position();
    });

    void OnChanged(Memo memo)
    {
        if (windows.TryGetValue(memo.Path, out var window) && window.IsEditing)
        {
            window.External(memo);
            return;
        }
        SyncVisibility(memo);
    }
    void OnMoved(Memo memo, string old)
    {
        if (windows.Remove(old, out var window))
        {
            windows[memo.Path] = window;
            window.RefreshTitle();
        }
        SyncVisibility(memo);
    }
    internal void SyncVisibility(Memo memo)
    {
        if (memo.Hidden || Store.IsTrash(memo)) { CloseMemo(memo.Path); return; }
        if (windows.TryGetValue(memo.Path, out var existing))
        {
            if (!ReferenceEquals(existing.Memo, memo)) existing.External(memo);
            return;
        }
        var window = new MemoWindow(this, memo);
        windows[memo.Path] = window;
        MakeVisible(memo, window);
        window.Show();
        if (memo.Pinned == "desktop") Native.Stack(window, 1);
        RaiseSidebar();
    }
    void MakeVisible(Memo memo, MemoWindow window)
    {
        var location = Layout.EnsureVisible(new Rect(memo.X, memo.Y, memo.Width, 26), Native.Screens(Native.Scale(window)));
        if (window.Outside == null && (location.X != memo.X || location.Y != memo.Y) && window.Flush() && Store.CanWrite(memo))
        {
            memo.X = location.X; memo.Y = location.Y;
            Store.Save(memo);
        }
        window.RefreshChrome();
    }
    void CloseMemo(string path)
    {
        if (windows.Remove(path, out var window)) window.CloseFromApp();
    }
    internal bool IsAnyMemoEditing => windows.Values.Any(w => w.IsVisible && (w.IsKeyboardFocusWithin || w.IsEditing));

    internal void RaisePinnedMemos()
    {
        if (windows.Values.Any(window => window.IsContextMenuOpen)) return;
        foreach (var window in windows.Values) window.RaisePinned();
    }

    internal void RaiseSidebar() => sidebar?.Raise();
    internal void Try(Action action)
    {
        try { action(); }
        catch (Exception error) when (!runningMemoBatch &&
            error is (IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception or ArgumentException))
        { MessageBox.Show(error.Message, "메모앱"); }
    }

    internal void RunMemoBatch(IEnumerable<Memo> memos, Action<Memo> action)
    {
        var failures = new List<string>();
        runningMemoBatch = true;
        try
        {
            foreach (var memo in memos)
            {
                try
                {
                    if (!Store.Memos.TryGetValue(memo.Path, out var current))
                        throw new IOException("메모 파일을 찾을 수 없습니다.");
                    if (Store.IsTrash(current)) _ = Ready(current);
                    action(current);
                }
                catch (Exception error)
                {
                    failures.Add($"{memo.DisplayTitle} ({error.Message})");
                }
            }
        }
        finally
        {
            runningMemoBatch = false;
        }
        if (failures.Count > 0)
            MessageBox.Show($"처리하지 못한 메모가 {failures.Count}개 있습니다.\n\n{string.Join("\n", failures)}", "메모앱");
    }

    internal void NewMemo(string folder = "") => Try(() =>
    {
        var point = Layout.Cascade(windows.Count);
        var area = Native.Screens(Native.Scale(sidebar))[0];
        var memo = Store.Create(folder, new Memo { AutoName = true, X = area.Left + point.X, Y = area.Top + point.Y });
        ShowMemo(memo, true);
    });
    internal void ShowMemo(Memo memo, bool focusEditor = false)
    {
        if (memo.Hidden) Change(memo, m => m.Hidden = false);
        if (!windows.TryGetValue(memo.Path, out var window)) return;
        window.BringForward();
        if (focusEditor) window.FocusEditor();
        RaiseSidebar();
    }
    internal void Change(Memo memo, Action<Memo> change) => Try(() =>
    {
        if (!Ready(memo)) return;
        change(memo);
        Store.Save(memo);
        SyncVisibility(memo);
        if (windows.TryGetValue(memo.Path, out var window)) window.RefreshChrome();
    });
    bool Ready(Memo memo)
    {
        bool flushed = !windows.TryGetValue(memo.Path, out var window) || window.Flush();
        Store.FlushPendingSaves();
        bool ready = flushed && Store.CanWrite(memo);
        if (!ready && runningMemoBatch) throw new IOException("메모가 변경되었거나 저장할 수 없습니다.");
        return ready;
    }
    internal void HideMemo(Memo memo) => Change(memo, m => m.Hidden = true);
    internal void DeleteMemo(Memo memo) => Try(() => { if (Ready(memo)) Store.Trash(memo); });
    internal void RenameMemo(Memo memo, string title) => Try(() => { if (Ready(memo)) Store.Rename(memo, title); });
    internal void MoveMemo(Memo memo, string folder) => Try(() => { if (Ready(memo)) Store.MoveTo(memo, folder); });
    internal void OpenLocation(Memo memo) => Try(() => Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{memo.Path}\"") { UseShellExecute = true }));
    internal void RenameFolder(string folder, string name)
    {
        if (windows.Values.ToArray().All(window => window.Flush()))
            sidebar?.Refresh(Store.RenameFolder(folder, name));
    }
    IEnumerable<Memo> Live() => Store.Memos.Values.Where(m => !Store.IsTrash(m)).ToArray();
    internal void ShowOnlyFolder(string folder)
    {
        foreach (var memo in Live()) Change(memo, m => m.Hidden = !Store.FolderOf(m).Equals(folder, StringComparison.OrdinalIgnoreCase));
    }
    internal void HideFolder(string folder)
    {
        foreach (var memo in Live().Where(m => Store.FolderOf(m).Equals(folder, StringComparison.OrdinalIgnoreCase))) HideMemo(memo);
    }
    internal void PinAll(string mode) { foreach (var memo in Live()) Change(memo, m => m.Pinned = mode); }

    internal void Execute(string command)
    {
        switch (command)
        {
            case "new": NewMemo(); break;
            case "show": foreach (var memo in Live().Where(m => m.Hidden)) Change(memo, m => m.Hidden = false); break;
            case "hide": foreach (var memo in Live().Where(m => !m.Hidden)) HideMemo(memo); break;
            case "expand": case "fold":
                foreach (var memo in Live().Where(m => m.Folded != (command == "fold"))) Change(memo, m => m.Folded = command == "fold");
                break;
            case "arrange":
                var notes = Live().Where(m => !m.Hidden).ToArray();
                var area = Native.Screens(Native.Scale(sidebar))[0];
                foreach (var (memo, point) in notes.Zip(Layout.Arrange(notes.Select(m => new Size(m.Width, m.Folded ? 26 : m.Height)), area)))
                    Change(memo, m => { m.X = point.X; m.Y = point.Y; });
                break;
            case "sidebar": OpenSidebar(); break;
            case "search": OpenSidebar(focusSearch: true); break;
        }
    }
    internal void OpenSidebar(string? folder = null, bool focusSearch = false) => sidebar?.Expand(folder, focusSearch);
    internal void OpenSettings()
    {
        if (settings != null) { settings.Activate(); return; }
        settings = new SettingsWindow(this);
        settings.Closed += (_, _) => settings = null;
        settings.Show();
    }
    internal void ApplySettings()
    {
        if (!ExplicitRoot) Config.ApplyAutostart();
        sidebar?.Position();
        foreach (var window in windows.Values) window.RefreshChrome();
        foreach (string failed in hotkeys?.Apply(Config.Hotkeys) ?? []) tray?.HotkeyFailure(failed);
        tray?.Refresh();
    }
    internal static MenuItem Item(string name, Action action)
    {
        var item = new MenuItem { Header = name };
        item.Click += (_, _) => action();
        return item;
    }
    internal static async Task<bool> CopyToClipboard(string text)
    {
        for (int attempt = 1; ; attempt++)
        {
            try
            {
                Clipboard.SetText(text);
                return true;
            }
            catch (COMException)
            {
                if (attempt == 5)
                {
                    MessageBox.Show("메모 경로를 클립보드에 복사하지 못했습니다.", "메모앱");
                    return false;
                }
                await Task.Delay(50);
            }
        }
    }
    internal MenuItem MoveMenu(Memo memo) =>
        MoveMenu([memo], folder => MoveMemo(memo, folder));

    internal MenuItem MoveMenu(IReadOnlyList<Memo> memos, Action<string> move)
    {
        var menu = new MenuItem { Header = "다른 폴더로 보내기" };
        foreach (string folder in Store.Folders.Prepend(""))
        {
            var item = Item(folder.Length == 0 ? "메모 루트" : folder, () => move(folder));
            item.IsEnabled = memos.Any(memo => !folder.Equals(Store.FolderOf(memo), StringComparison.OrdinalIgnoreCase));
            menu.Items.Add(item);
        }
        return menu;
    }
    internal void ExitApp()
    {
        foreach (var window in windows.Values.ToArray())
        {
            window.SaveGeometryIfPending();
            window.Flush();
        }
        Store.FlushPendingSaves();
        if (windows.Values.Any(window => window.Outside != null) &&
            MessageBox.Show("바깥에서 바뀐 메모가 있습니다. 창에서 아직 저장되지 않은 편집을 버리고 종료할까요?", "메모앱",
                MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
        Shutdown();
    }
    protected override void OnExit(ExitEventArgs e)
    {
        SystemEvents.DisplaySettingsChanged -= DisplayChanged;
        wait?.Unregister(null);
        signal?.Dispose();
        hotkeys?.Dispose();
        tray?.Dispose();
        Store?.Dispose();
        if (ownsMutex) mutex?.ReleaseMutex();
        mutex?.Dispose();
        base.OnExit(e);
    }
}
