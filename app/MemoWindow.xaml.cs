// 메모 편집, 접기와 창 상태 저장을 처리합니다.
using System.Diagnostics;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

namespace MemoApp;

public partial class MemoWindow : Window
{
    readonly App app;
    Memo? outside;
    readonly DispatcherTimer textTimer = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly DispatcherTimer geometryTimer = new() { Interval = TimeSpan.FromMilliseconds(500) };
    readonly DispatcherTimer copyFeedbackTimer = new() { Interval = TimeSpan.FromMilliseconds(1200) };
    DateTime lastInput = DateTime.MinValue;
    long lastTitleClick;
    Point lastTitlePoint;
    bool updating = true, dirty, edgeTab, drag, titleEditing, closingFromApp, desktopRaised;
    internal Memo Memo { get; private set; }

    internal MemoWindow(App app, Memo memo)
    {
        this.app = app;
        Memo = memo;
        // WindowChrome보다 먼저 창 메시지를 처리하도록 등록합니다.
        SourceInitialized += (_, _) =>
        {
            var source = (HwndSource)PresentationSource.FromVisual(this)!;
            Native.RoundCorners(source.Handle);
            source.AddHook(WindowMessage);
        };
        ContentRendered += (_, _) =>
        {
            Native.RefreshFrame(this);
            InvalidateVisual();
        };
        InitializeComponent();
        textTimer.Tick += (_, _) => Flush();
        geometryTimer.Tick += (_, _) => SaveGeometry();
        copyFeedbackTimer.Tick += (_, _) =>
        {
            copyFeedbackTimer.Stop();
            CopyPathIcon.Visibility = Visibility.Visible;
            CopiedPathIcon.Visibility = Visibility.Collapsed;
        };
        LocationChanged += (_, _) => ScheduleGeometry();
        SizeChanged += (_, _) => ScheduleGeometry();
        Activated += (_, _) => app.RaiseSidebar();
        Deactivated += (_, _) =>
        {
            if (!desktopRaised) return;
            desktopRaised = false;
            if (Memo.Pinned == "desktop") Native.Stack(this, 1);
        };
        Closing += (_, e) =>
        {
            if (closingFromApp) return;
            e.Cancel = true;
            Dispatcher.BeginInvoke(() => app.HideMemo(Memo));
        };
        Closed += (_, _) => { textTimer.Stop(); geometryTimer.Stop(); copyFeedbackTimer.Stop(); };
        Bar.ContextMenu = BuildMenu(false);
        Editor.ContextMenu = BuildMenu(true);
        Apply(memo);
    }

    nint WindowMessage(nint hwnd, int msg, nint wp, nint lp, ref bool handled)
    {
        const int wmNcHitTest = 0x84;
        const int htClient = 1;
        const int htBottomRight = 17;
        if (msg == wmNcHitTest)
        {
            if (ResizeMode == ResizeMode.NoResize)
            {
                handled = true;
                return htClient;
            }

            if (ResizeGrip.IsVisible && PresentationSource.FromVisual(ResizeGrip) != null)
            {
                long position = lp.ToInt64();
                var screenPoint = new Point(unchecked((short)position), unchecked((short)(position >> 16)));
                var gripBounds = new Rect(ResizeGrip.PointToScreen(new Point(0, 0)),
                    ResizeGrip.PointToScreen(new Point(ResizeGrip.ActualWidth, ResizeGrip.ActualHeight)));
                if (gripBounds.Contains(screenPoint))
                {
                    handled = true;
                    return htBottomRight;
                }
            }
        }
        if (msg == 0x46 && Memo.Pinned == "desktop" && !desktopRaised) Native.KeepDesktop(lp);
        return 0;
    }

    internal void CloseFromApp()
    {
        closingFromApp = true;
        Close();
    }
    internal void BringForward()
    {
        desktopRaised = Memo.Pinned == "desktop";
        Native.Stack(this, Memo.Pinned == "top" ? -1 : 0);
        if (!Activate() && desktopRaised)
        {
            desktopRaised = false;
            Native.Stack(this, 1);
        }
    }
    internal void FocusEditor()
    {
        if (!Memo.Folded) Editor.Focus();
    }

    internal bool IsEditing => dirty || DateTime.UtcNow - lastInput < TimeSpan.FromSeconds(3);
    internal Memo? Outside => outside;
    internal void External(Memo next)
    {
        if (IsEditing)
        {
            outside = next;
            RefreshReload();
        }
        else Apply(next);
    }
    void RefreshReload() => ReloadButton.Visibility = outside != null && !Memo.Folded ? Visibility.Visible : Visibility.Collapsed;

    internal void Apply(Memo next)
    {
        updating = true;
        Memo = next;
        outside = null;
        dirty = false;
        textTimer.Stop();
        geometryTimer.Stop();
        int caret = Editor.CaretIndex;
        if (Editor.Text != next.Body) Editor.Text = next.Body;
        Editor.CaretIndex = Math.Min(caret, Editor.Text.Length);
        RefreshChrome();
        updating = false;
    }

    internal void RefreshChrome()
    {
        bool previous = updating;
        updating = true;
        try
        {
            var screens = Native.Screens(Native.Scale(this));
            var point = Layout.EnsureVisible(new Rect(Memo.X, Memo.Y, Memo.Width, 26), screens);
            double monitorTop = Layout.MonitorTopAt(point.X, screens);
            edgeTab = Memo.Folded && Math.Abs(point.Y - monitorTop) <= 10;
            Left = point.X;
            Top = edgeTab ? monitorTop : point.Y;
            MinHeight = Memo.Folded ? 26 : 80;
            Width = edgeTab ? Math.Min(Memo.Width, 190) : Memo.Width;
            Height = Memo.Folded ? 26 : Math.Max(80, Memo.Height);
            Bar.Height = Memo.Folded ? 26 : 24;
            Editor.Visibility = Memo.Folded ? Visibility.Collapsed : Visibility.Visible;
            NewButton.Visibility = edgeTab ? Visibility.Collapsed : Visibility.Visible;
            CopyPathButton.Visibility = edgeTab ? Visibility.Collapsed : Visibility.Visible;
            HideButton.Visibility = edgeTab ? Visibility.Collapsed : Visibility.Visible;
            bool canResize = !Memo.Locked && !Memo.Folded && !edgeTab;
            ResizeMode = canResize ? ResizeMode.CanResize : ResizeMode.NoResize;
            ResizeGrip.Visibility = canResize ? Visibility.Visible : Visibility.Collapsed;
            var colors = Memo.Palette[Memo.Color];
            var bodyBrush = Brush(colors.Body);
            Background = bodyBrush;
            RootPanel.Background = bodyBrush;
            Bar.Background = Brush(colors.Bar);
            Editor.FontFamily = app.Config.Font == "Malgun Gothic"
                ? (FontFamily)FindResource("AppFont")
                : new FontFamily(app.Config.Font);
            RefreshPin();
            if (Memo.Pinned == "desktop" && IsVisible && !desktopRaised) Native.Stack(this, 1);
            RefreshTitle();
            RefreshReload();
        }
        finally { updating = previous; }
        app.RaiseSidebar();
    }

    void RefreshPin()
    {
        Topmost = Memo.Pinned == "top";
        string label = Topmost ? "고정 해제" : "항상 위에 고정";
        AutomationProperties.SetName(PinButton, label);
        PinButton.ToolTip = label;
        PinIcon.Stroke = Brush(Topmost ? "#3182F6" : "#8B95A1");
        PinIcon.Fill = Topmost ? PinIcon.Stroke : Brushes.Transparent;
        if (Topmost) PinButton.Background = Brush("#1A3182F6");
        else PinButton.ClearValue(Control.BackgroundProperty);
        RaisePinned();
    }

    internal bool IsContextMenuOpen =>
        Bar.ContextMenu?.IsOpen == true || Editor.ContextMenu?.IsOpen == true;

    internal void RaisePinned()
    {
        if (IsVisible && Memo.Pinned == "top" && Native.IsUnderNonTopmost(this))
            Native.ReassertTopmost(this);
    }

    static readonly Dictionary<string, Brush> BrushCache = new(StringComparer.OrdinalIgnoreCase);
    internal static Brush Brush(string color)
    {
        if (BrushCache.TryGetValue(color, out var cached)) return cached;
        var brush = (Brush)new BrushConverter().ConvertFromString(color)!;
        brush.Freeze();
        BrushCache[color] = brush;
        return brush;
    }
    internal void RefreshTitle()
    {
        string nextTitle = Memo.DisplayTitle;
        if (Title != nextTitle) Title = nextTitle;
        string nextCaption = edgeTab ? $"<<{nextTitle}>>" : Memo.Important ? $"★ {nextTitle}" : nextTitle;
        if (Caption.Text != nextCaption) Caption.Text = nextCaption;
    }
    void Edited(object sender, TextChangedEventArgs e)
    {
        if (updating) return;
        Memo.Body = Editor.Text;
        dirty = true;
        lastInput = DateTime.UtcNow;
        RefreshTitle();
        textTimer.Stop();
        textTimer.Start();
    }
    internal bool Flush()
    {
        textTimer.Stop();
        if (outside != null) return false;
        if (!dirty) return true;
        if (!app.Store.Memos.ContainsKey(Memo.Path)) return false;
        app.Store.SaveBackground(Memo);
        dirty = false;
        return true;
    }
    void ScheduleGeometry()
    {
        if (updating || drag) return;
        geometryTimer.Stop();
        geometryTimer.Start();
    }
    internal void SaveGeometryIfPending()
    {
        if (geometryTimer.IsEnabled) SaveGeometry();
    }
    internal void SaveGeometry()
    {
        geometryTimer.Stop();
        if (updating || outside != null || !app.Store.Memos.ContainsKey(Memo.Path)) return;
        double width = Memo.Folded ? Memo.Width : Width;
        double height = Memo.Folded ? Memo.Height : Height;
        if (Math.Abs(Memo.X - Left) < 0.1 && Math.Abs(Memo.Y - Top) < 0.1 &&
            Math.Abs(Memo.Width - width) < 0.1 && Math.Abs(Memo.Height - height) < 0.1) return;
        Memo.X = Left;
        Memo.Y = Top;
        if (!Memo.Folded) { Memo.Width = Math.Max(100, Width); Memo.Height = Math.Max(80, Height); }
        if (Memo.Folded && Math.Abs(Top - Layout.MonitorTopAt(Left, Native.Screens(Native.Scale(this)))) <= 10)
        {
            Memo.Y = Layout.MonitorTopAt(Left, Native.Screens(Native.Scale(this)));
            RefreshChrome();
        }
        if (dirty) Flush();
        else app.Store.SaveBackground(Memo);
    }

    void BarDown(object sender, MouseButtonEventArgs e)
    {
        if (titleEditing || e.Handled) return;
        Point click = PointToScreen(e.GetPosition(this));
        long now = Environment.TickCount64;
        bool doubleClick = lastTitleClick != 0 && now - lastTitleClick <= Native.GetDoubleClickTime() &&
            Math.Abs(click.X - lastTitlePoint.X) <= 4 && Math.Abs(click.Y - lastTitlePoint.Y) <= 4;
        lastTitleClick = now;
        lastTitlePoint = click;
        if (edgeTab || e.ClickCount == 2 || doubleClick)
        {
            lastTitleClick = 0;
            e.Handled = true;
            app.Change(Memo, m => m.Folded = !m.Folded);
            return;
        }
        if (Memo.Locked) return;
        double x = Left, y = Top;
        drag = true;
        try { DragMove(); }
        finally { drag = false; }
        if (x != Left || y != Top)
        {
            lastTitleClick = 0;
            SaveGeometry();
        }
    }
    void NewClick(object sender, RoutedEventArgs e) => app.NewMemo(app.Store.FolderOf(Memo));
    void PinClick(object sender, RoutedEventArgs e) =>
        app.Change(Memo, memo => memo.Pinned = memo.Pinned == "top" ? "normal" : "top");

    async void CopyPathClick(object sender, RoutedEventArgs e) => await CopyPath();
    async Task CopyPath()
    {
        if (!await App.CopyToClipboard(Memo.Path) || closingFromApp) return;
        CopyPathIcon.Visibility = Visibility.Collapsed;
        CopiedPathIcon.Visibility = Visibility.Visible;
        copyFeedbackTimer.Stop();
        copyFeedbackTimer.Start();
    }
    void HideClick(object sender, RoutedEventArgs e) => app.HideMemo(Memo);
    void ReloadClick(object sender, RoutedEventArgs e)
    {
        if (outside is not { } next) return;
        lastInput = DateTime.MinValue;
        Apply(next);
        app.SyncVisibility(next);
    }
    void EditorKey(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        string before = Editor.Text[..Editor.SelectionStart];
        int lineStart = before.LastIndexOf('\n') + 1;
        var match = Regex.Match(before[lineStart..], @"^(\s*- )(?:\[[ xX]\] )?");
        if (!match.Success) return;
        Editor.SelectedText = Environment.NewLine + (match.Length > match.Groups[1].Length ? match.Groups[1].Value + "[ ] " : match.Value);
        Editor.Select(Editor.SelectionStart + Editor.SelectionLength, 0);
        e.Handled = true;
    }
    void EditorClick(object sender, MouseButtonEventArgs e)
    {
        int index = Editor.GetCharacterIndexFromPoint(e.GetPosition(Editor), false);
        if (index < 0) return;
        foreach (Match box in Regex.Matches(Editor.Text, @"(?m)^\s*- (?<box>\[[ xX]\])"))
        {
            Group marker = box.Groups["box"];
            if (index < marker.Index || index >= marker.Index + marker.Length) continue;
            Editor.Select(marker.Index + 1, 1);
            Editor.SelectedText = marker.Value == "[ ]" ? "x" : " ";
            Editor.Select(marker.Index + 1, 0);
            e.Handled = true;
            return;
        }
        if (!Keyboard.Modifiers.HasFlag(ModifierKeys.Control)) return;
        foreach (Match link in Regex.Matches(Editor.Text, @"\[[^\]\r\n]+\]\((?<url>https?://[^\s)]+)\)|(?<url>https?://[^\s<>\])]+)", RegexOptions.IgnoreCase))
        {
            if (index < link.Index || index >= link.Index + link.Length) continue;
            if (Uri.TryCreate(link.Groups["url"].Value, UriKind.Absolute, out var uri))
                app.Try(() => Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true }));
            e.Handled = true;
            return;
        }
    }

    void BeginTitle()
    {
        titleEditing = true;
        Caption.Visibility = Visibility.Collapsed;
        TitleEditor.Text = Memo.Title;
        TitleEditor.Visibility = Visibility.Visible;
        TitleEditor.Focus();
        TitleEditor.SelectAll();
    }
    void TitleKey(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        EndTitle();
        e.Handled = true;
    }
    void TitleLost(object sender, KeyboardFocusChangedEventArgs e) => EndTitle();
    void EndTitle()
    {
        if (!titleEditing) return;
        titleEditing = false;
        TitleEditor.Visibility = Visibility.Collapsed;
        Caption.Visibility = Visibility.Visible;
        app.RenameMemo(Memo, TitleEditor.Text);
    }

    ContextMenu BuildMenu(bool editing)
    {
        var menu = new ContextMenu();
        menu.Opened += (_, _) =>
        {
            menu.Items.Clear();
            if (editing)
            {
                menu.Items.Add(App.Item("잘라내기", Editor.Cut));
                menu.Items.Add(App.Item("복사", Editor.Copy));
                menu.Items.Add(App.Item("붙여넣기", Editor.Paste));
                menu.Items.Add(new Separator());
            }
            menu.Items.Add(App.Item("새 메모", () => app.NewMemo(app.Store.FolderOf(Memo))));
            menu.Items.Add(App.Item("제목 입력", () => Dispatcher.BeginInvoke(BeginTitle)));
            var colors = new MenuItem { Header = "색상 변경" };
            foreach (var (color, value) in Memo.Palette)
                colors.Items.Add(App.Item(value.Name, () => app.Change(Memo, m => m.Color = color)));
            menu.Items.Add(colors);
            menu.Items.Add(App.Item(Memo.Folded ? "펼치기" : "접기", () => app.Change(Memo, m => m.Folded = !m.Folded)));
            menu.Items.Add(App.Item(Memo.Important ? "중요 표시 해제" : "중요 표시", () => app.Change(Memo, m => m.Important = !m.Important)));
            var pin = new MenuItem { Header = "위치" };
            foreach (var (mode, name) in App.PinModes)
            {
                var item = App.Item(name, () => app.Change(Memo, m => m.Pinned = mode));
                item.IsChecked = Memo.Pinned == mode;
                pin.Items.Add(item);
            }
            menu.Items.Add(pin);
            menu.Items.Add(App.Item(Memo.Locked ? "좌표 고정 해제" : "좌표 고정", () => app.Change(Memo, m => m.Locked = !m.Locked)));
            menu.Items.Add(app.MoveMenu(Memo));
            menu.Items.Add(App.Item("파일 위치 열기", () => app.OpenLocation(Memo)));
            menu.Items.Add(App.Item("경로 복사", async () => await CopyPath()));
            menu.Items.Add(App.Item("숨기기", () => app.HideMemo(Memo)));
            menu.Items.Add(App.Item("삭제", () => app.DeleteMemo(Memo)));
        };
        return menu;
    }
}
