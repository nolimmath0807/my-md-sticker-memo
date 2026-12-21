// 사이드바에서 검색, 폴더와 휴지통을 관리합니다.
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace MemoApp;

public partial class SidebarWindow : Window
{
    const string All = "*";
    const string FolderDragFormat = "MemoApp.FolderTab";
    readonly App app;
    readonly DispatcherTimer ranking = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly HashSet<string> selection = new(StringComparer.OrdinalIgnoreCase);
    readonly List<(Memo Memo, Button Row, TextBlock Check)> visibleRows = new();
    string? anchor;
    FrameworkElement? dragTarget;
    Point dragStart;
    double startWidth, startHandleCenter;
    bool dragging;
    string? draggedFolder;
    int folderDropIndex;
    bool expanded;
    bool promptOpen;
    string selected = All;
    IReadOnlyList<string> renderedFolders = Array.Empty<string>();
    Button newFolderTab = null!;
    Button? editingTab;
    StackPanel? folderEditor;
    internal SidebarWindow(App app)
    {
        this.app = app;
        InitializeComponent();
        Position();
        Deactivated += (_, _) =>
        {
            if (app.Config.AutoHide && dragTarget == null && draggedFolder == null && !promptOpen) Collapse();
        };
        app.Store.FolderRenamed += UpdateRenamedFolderOrder;
        SourceInitialized += (_, _) => Position();
        ranking.Tick += (_, _) =>
        {
            if (promptOpen || app.IsAnyMemoEditing) return;
            app.RaisePinnedMemos();
            Raise();
        };
        ranking.Start();
        Closed += (_, _) =>
        {
            ranking.Stop();
            app.Store.FolderRenamed -= UpdateRenamedFolderOrder;
        };
    }
    internal void Raise()
    {
        if (!promptOpen) Native.ForceTopmost(this);
    }
    Rect WorkArea => Native.Screens(Native.Scale(this))[0];
    static double LimitWidth(double width, Rect area) =>
        Math.Clamp(width, 280, Math.Max(280, Math.Min(900, area.Width * 0.6)));

    internal void Position()
    {
        var area = WorkArea;
        bool left = app.Config.Side == "left";
        Width = expanded ? LimitWidth(app.Config.SidebarWidth, area) : 16;
        Height = expanded ? area.Height : Math.Min(80, area.Height);
        Left = left ? area.Left : area.Right - Width;
        Top = expanded ? area.Top : Math.Clamp(
            area.Top + area.Height * app.Config.HandleTop - Height / 2, area.Top, area.Bottom - Height);
        ResizeGrip.HorizontalAlignment = left ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        Handle.Tag = app.Config.Side;
        Pin.Content = app.Config.AutoHide ? "고정" : "고정 해제";
        Raise();
    }
    Point ScreenPointer()
    {
        var cursor = System.Windows.Forms.Cursor.Position;
        var scale = Native.Scale(this);
        return new Point(cursor.X / scale.X, cursor.Y / scale.Y);
    }

    void DragStart(object sender, MouseButtonEventArgs e)
    {
        var target = (FrameworkElement)sender;
        e.Handled = true;
        if (target == ResizeGrip && e.ClickCount == 2)
        {
            app.Config.SidebarWidth = 340;
            Position();
            app.Try(app.Config.Save);
            return;
        }
        if (!target.CaptureMouse()) return;

        dragTarget = target;
        dragStart = ScreenPointer();
        startWidth = Width;
        startHandleCenter = Top + Height / 2;
        dragging = false;
    }

    void UpdateDrag()
    {
        var pointer = ScreenPointer();
        var delta = pointer - dragStart;
        bool resizing = dragTarget == ResizeGrip;
        if (!dragging && (resizing ? delta.X == 0 : delta.LengthSquared < 16)) return;
        dragging = true;

        var area = WorkArea;
        if (resizing)
        {
            double change = app.Config.Side == "left" ? delta.X : -delta.X;
            app.Config.SidebarWidth = LimitWidth(startWidth + change, area);
        }
        else
        {
            var primary = System.Windows.Forms.Screen.PrimaryScreen;
            double middle = primary == null ? area.Left + area.Width / 2 :
                (primary.Bounds.Left + primary.Bounds.Width / 2.0) / Native.Scale(this).X;
            app.Config.Side = pointer.X < middle ? "left" : "right";
            double center = Math.Clamp(startHandleCenter + delta.Y, area.Top + Height / 2, area.Bottom - Height / 2);
            app.Config.HandleTop = (center - area.Top) / area.Height;
        }
        Position();
    }

    void PointerDragMove(object sender, MouseEventArgs e)
    {
        if (dragTarget == sender && e.LeftButton == MouseButtonState.Pressed) UpdateDrag();
    }

    void DragEnd(object sender, MouseButtonEventArgs e)
    {
        if (dragTarget != sender) return;
        e.Handled = true;
        UpdateDrag();
        bool open = dragTarget == Handle && !dragging;
        FinishDrag();
        if (open) Expand(null, false);
    }

    void DragCaptureLost(object sender, MouseEventArgs e)
    {
        if (dragTarget == sender) FinishDrag();
    }

    void FinishDrag()
    {
        var target = dragTarget;
        bool changed = dragging;
        dragTarget = null;
        dragging = false;
        if (target?.IsMouseCaptured == true) target.ReleaseMouseCapture();
        if (changed) app.Try(app.Config.Save);
    }

    internal void Expand(string? folder, bool focusSearch)
    {
        expanded = true;
        Panel.Visibility = Visibility.Visible;
        Handle.Visibility = Visibility.Collapsed;
        Position();
        Refresh(folder);
        Activate();
        if (focusSearch) Search.Focus();
    }
    void Collapse()
    {
        EndFolderEdit();
        expanded = false;
        Panel.Visibility = Visibility.Collapsed;
        Handle.Visibility = Visibility.Visible;
        Position();
    }
    internal void Refresh() => Refresh(null);
    internal void Refresh(string? folder)
    {
        if (folder != null && !string.Equals(selected, folder, StringComparison.OrdinalIgnoreCase))
        {
            ClearSelection();
            selected = folder;
        }
        if (!expanded || draggedFolder != null) return;
        var folders = OrderedFolders();
        if (folderEditor == null && folder == null && folders.SequenceEqual(renderedFolders))
        {
            RefreshRows();
            return;
        }
        if (selected != All && selected != MemoStore.TrashFolder && !folders.Contains(selected, StringComparer.OrdinalIgnoreCase))
        {
            ClearSelection();
            selected = All;
        }
        EndFolderEdit();
        renderedFolders = folders;
        Tabs.Children.Clear();
        AddTab(All, "전체");
        for (int i = 0; i < folders.Count; i++)
        {
            string name = folders[i];
            var tab = AddTab(name, name, i);
            if (folder != null && name == selected) tab.BringIntoView();
        }
        newFolderTab = new Button { Content = "+ 새 폴더", Style = (Style)FindResource("NewFolderTab") };
        AutomationProperties.SetName(newFolderTab, "+ 새 폴더");
        newFolderTab.Click += (_, _) => BeginFolderEdit(newFolderTab);
        Tabs.Children.Add(newFolderTab);
        AddTab(MemoStore.TrashFolder, "휴지통");
        RefreshRows();
    }
    Button AddTab(string folder, string label, int index = -1)
    {
        var tab = new Button
        {
            Content = new TextBlock { Text = label, TextWrapping = TextWrapping.Wrap },
            ToolTip = label, Style = (Style)FindResource("FolderTab"), Tag = selected == folder ? "active" : null
        };
        AutomationProperties.SetName(tab, label);
        tab.Click += (_, _) => Refresh(folder);
        if (folder != MemoStore.TrashFolder)
        {
            string parent = folder == All ? "" : folder;
            tab.ContextMenu = new ContextMenu();
            tab.ContextMenu.Items.Add(App.Item("새 메모", () => app.NewMemo(parent)));
            tab.ContextMenu.Items.Add(App.Item("폴더 추가", () => QueueFolderEdit(newFolderTab)));
            if (folder != All)
            {
                EnableFolderReordering(tab, folder, index);
                tab.ContextMenu.Items.Add(App.Item("하위 폴더 추가", () => QueueFolderEdit(newFolderTab, parent)));
                tab.ContextMenu.Items.Add(App.Item("폴더 이름 바꾸기", () => QueueFolderEdit(tab, folder: folder)));
                tab.ContextMenu.Items.Add(App.Item("이 폴더 메모만 바탕화면에 보기", () => app.ShowOnlyFolder(folder)));
                tab.ContextMenu.Items.Add(App.Item("이 폴더 메모 모두 숨기기", () => app.HideFolder(folder)));
                var delete = App.Item("폴더 삭제", () => DeleteFolder(folder));
                delete.Foreground = MemoWindow.Brush("#F04452");
                tab.ContextMenu.Items.Add(delete);
            }
        }
        Tabs.Children.Add(tab);
        return tab;
    }

    void PanelSizeChanged(object sender, SizeChangedEventArgs e)
    {
        FolderTabs.MaxWidth = e.NewSize.Width * 0.45;
    }

    IReadOnlyList<string> OrderedFolders()
    {
        var folders = app.Store.Folders;
        var current = folders.ToDictionary(folder => folder, StringComparer.OrdinalIgnoreCase);
        var order = new List<string>(folders.Count);
        foreach (string folder in app.Config.FolderOrder)
            if (folder != null && current.Remove(folder, out string? actual)) order.Add(actual);
        order.AddRange(folders.Where(current.ContainsKey));
        return order;
    }

    void UpdateRenamedFolderOrder(string oldPath, string newPath)
    {
        string prefix = oldPath + Path.DirectorySeparatorChar;
        app.Config.FolderOrder = renderedFolders.Select(folder =>
            folder.Equals(oldPath, StringComparison.OrdinalIgnoreCase) ||
            folder.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)
                ? newPath + folder[oldPath.Length..]
                : folder).ToList();
        app.Try(app.Config.Save);
    }

    void EnableFolderReordering(Button tab, string folder, int index)
    {
        var up = App.Item("위로 이동", () => MoveFolder(folder, index - 1));
        var down = App.Item("아래로 이동", () => MoveFolder(folder, index + 1));
        up.IsEnabled = index > 0;
        down.IsEnabled = index < renderedFolders.Count - 1;
        tab.ContextMenu!.Items.Add(up);
        tab.ContextMenu.Items.Add(down);

        Point start = default;
        tab.PreviewMouseLeftButtonDown += (_, e) => start = e.GetPosition(FolderTabs);
        tab.PreviewMouseMove += (_, e) =>
        {
            if (draggedFolder != null || !tab.IsMouseCaptured || e.LeftButton != MouseButtonState.Pressed ||
                Math.Abs(e.GetPosition(FolderTabs).Y - start.Y) < 4) return;

            e.Handled = true;
            draggedFolder = folder;
            tab.ReleaseMouseCapture();
            DragDropEffects result;
            try
            {
                result = DragDrop.DoDragDrop(tab, new DataObject(FolderDragFormat, folder), DragDropEffects.Move);
            }
            finally
            {
                FolderInsertionLine.Visibility = Visibility.Collapsed;
                draggedFolder = null;
            }

            if (result == DragDropEffects.Move)
                MoveFolder(folder, folderDropIndex > index ? folderDropIndex - 1 : folderDropIndex);
            else
                Refresh();
        };
    }

    void MoveFolder(string folder, int destination)
    {
        var order = renderedFolders.ToList();
        int source = order.IndexOf(folder);
        if (source < 0 || destination < 0 || destination >= order.Count || source == destination)
        {
            Refresh();
            return;
        }
        order.RemoveAt(source);
        order.Insert(destination, folder);
        app.Config.FolderOrder = order;
        app.Try(app.Config.Save);
        Refresh();
        var movedTab = Tabs.Children.OfType<Button>().FirstOrDefault(tab => Equals(tab.ToolTip, folder));
        movedTab?.BringIntoView();
    }

    int FolderInsertionIndex(double y)
    {
        for (int i = 0; i < renderedFolders.Count; i++)
        {
            var tab = (FrameworkElement)Tabs.Children[i + 1];
            double top = tab.TranslatePoint(new Point(), Tabs).Y;
            if (y < top + tab.ActualHeight / 2) return i;
        }
        return renderedFolders.Count;
    }

    bool IsFolderDrag(DragEventArgs e) =>
        draggedFolder != null && e.Data.GetDataPresent(FolderDragFormat);

    void FolderDragOver(object sender, DragEventArgs e)
    {
        e.Handled = true;
        e.Effects = DragDropEffects.None;
        if (!IsFolderDrag(e)) return;

        double y = e.GetPosition(FolderTabs).Y;
        if (y < 16) FolderTabs.LineUp();
        else if (y > FolderTabs.ViewportHeight - 16) FolderTabs.LineDown();

        int index = FolderInsertionIndex(e.GetPosition(Tabs).Y);
        var next = (FrameworkElement)Tabs.Children[index + 1];
        Canvas.SetTop(FolderInsertionLine, next.TranslatePoint(new Point(), Tabs).Y - 1);
        FolderInsertionLine.Visibility = Visibility.Visible;
        e.Effects = DragDropEffects.Move;
    }

    void FolderDragLeave(object sender, DragEventArgs e)
    {
        FolderInsertionLine.Visibility = Visibility.Collapsed;
    }

    void FolderDrop(object sender, DragEventArgs e)
    {
        e.Handled = true;
        e.Effects = DragDropEffects.None;
        if (!IsFolderDrag(e)) return;

        folderDropIndex = FolderInsertionIndex(e.GetPosition(Tabs).Y);
        e.Effects = DragDropEffects.Move;
    }

    void DeleteFolder(string folder)
    {
        try
        {
            var store = app.Store;
            string[] memos = store.FolderMemoPaths(folder);
            string message = memos.Length == 0
                ? $"'{folder}' 폴더를 지울까요?"
                : $"'{folder}' 폴더와 안의 메모 {memos.Length}개를 휴지통으로 보낼까요? 휴지통에서 되살리면 원래 폴더가 다시 만들어집니다.";
            ShowPrompt("폴더 삭제", FolderMessage(message), "삭제", onAccept: () =>
            {
                bool deleted;
                try
                {
                    foreach (string path in memos) store.TrashFolderMemo(path, app.DeleteMemo);
                    deleted = store.DeleteFolder(folder);
                    if (deleted) app.Config.Save();
                }
                finally { Refresh(All); }

                if (!deleted)
                    ShowPrompt("폴더 삭제", FolderMessage($"'{folder}' 폴더에 메모나 다른 파일이 남아 있어 폴더를 유지했습니다."), showCancel: false);
            });
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            ShowPrompt("폴더 삭제", FolderMessage(error.Message), showCancel: false);
        }
    }

    static TextBlock FolderMessage(string message) => new()
    {
        Text = message, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 8)
    };

    void QueueFolderEdit(Button tab, string parent = "", string? folder = null)
    {
        Dispatcher.InvokeAsync(() => BeginFolderEdit(tab, parent, folder), DispatcherPriority.Input);
    }

    void BeginFolderEdit(Button tab, string parent = "", string? folder = null)
    {
        EndFolderEdit();
        int index = Tabs.Children.IndexOf(tab);
        if (!expanded || index < 0) return;

        var input = new TextBox
        {
            Style = (Style)FindResource("FilledInput"), Padding = new Thickness(5, 0, 5, 0),
            Text = folder == null ? "" : Path.GetFileName(folder)
        };
        AutomationProperties.SetName(input, "폴더 이름");
        var hint = new TextBlock
        {
            Foreground = MemoWindow.Brush("#F04452"), FontSize = 12, TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(4, 0, 4, 4), Visibility = Visibility.Collapsed
        };
        var editor = new StackPanel();
        if (parent.Length > 0)
            editor.Children.Add(new TextBlock
            {
                Text = parent + Path.DirectorySeparatorChar, ToolTip = parent,
                Foreground = (Brush)FindResource("MutedBrush"), FontSize = 12,
                TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(4, 0, 4, 0)
            });
        editor.Children.Add(input);
        editor.Children.Add(hint);

        input.TextChanged += (_, _) => hint.Visibility = Visibility.Collapsed;
        input.LostKeyboardFocus += (_, _) =>
        {
            if (folderEditor == editor) EndFolderEdit();
        };
        input.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter) return;
            e.Handled = true;
            try
            {
                if (folder == null)
                {
                    var order = OrderedFolders().ToList();
                    string created = app.Store.AddFolder(parent, input.Text);
                    order.Add(created);
                    app.Config.FolderOrder = order;
                    Refresh(created);
                    app.Try(app.Config.Save);
                }
                else app.RenameFolder(folder, input.Text);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException)
            {
                hint.Text = error.Message;
                hint.Visibility = Visibility.Visible;
                hint.BringIntoView();
            }
        };

        editingTab = tab;
        folderEditor = editor;
        Tabs.Children.RemoveAt(index);
        Tabs.Children.Insert(index, editor);
        input.Focus();
        input.SelectAll();
        editor.BringIntoView();
    }

    void EndFolderEdit(bool restoreFocus = false)
    {
        if (folderEditor is not { } editor || editingTab is not { } tab) return;
        folderEditor = null;
        editingTab = null;
        int index = Tabs.Children.IndexOf(editor);
        if (index < 0) return;
        Tabs.Children.RemoveAt(index);
        Tabs.Children.Insert(index, tab);
        if (restoreFocus) tab.Focus();
    }

    void SidebarMouseDown(object sender, MouseButtonEventArgs e)
    {
        if (folderEditor is { IsMouseOver: false }) EndFolderEdit();
    }

    void RefreshRows()
    {
        if (!expanded) return;
        bool focusInList = Rows.IsKeyboardFocusWithin;
        Rows.Children.Clear();
        visibleRows.Clear();
        bool trash = selected == MemoStore.TrashFolder;
        string query = Search.Text.Trim();
        foreach (var memo in app.Store.Memos.Values
            .Where(m => app.Store.IsTrash(m) == trash && (trash || selected == All || app.Store.FolderOf(m).Equals(selected, StringComparison.OrdinalIgnoreCase)))
            .Where(m => m.DisplayTitle.Contains(query, StringComparison.CurrentCultureIgnoreCase) || m.Body.Contains(query, StringComparison.CurrentCultureIgnoreCase))
            .OrderByDescending(m => m.Important).ThenByDescending(m => m.Modified))
        {
            var line = new DockPanel { Opacity = memo.Hidden && !trash ? 0.45 : 1 };
            var dot = new TextBlock { Text = "●", Foreground = MemoWindow.Brush(Memo.Palette[memo.Color].Bar), Margin = new Thickness(0, 0, 6, 0) };
            var check = new TextBlock
            {
                Text = "✓", Foreground = (Brush)FindResource("PrimaryBrush"),
                Margin = new Thickness(0, 0, 5, 0)
            };
            DockPanel.SetDock(check, Dock.Right);
            line.Children.Add(check);
            line.Children.Add(dot);
            line.Children.Add(new TextBlock { Text = (memo.Important ? "★ " : "") + memo.DisplayTitle, TextTrimming = TextTrimming.CharacterEllipsis });
            var row = new Button
            {
                Content = line, Style = (Style)FindResource("MemoRow"),
                ToolTip = memo.DisplayTitle, ContextMenu = new ContextMenu()
            };
            AutomationProperties.SetName(row, memo.DisplayTitle);
            AutomationProperties.SetHelpText(row, memo.Hidden && !trash ? "숨긴 메모" : "");
            if (!trash) row.Click += (_, _) => app.ShowMemo(memo);
            row.PreviewMouseLeftButtonDown += (_, e) => SelectByClick(memo, row, e);
            row.ContextMenuOpening += (_, _) => PopulateMenu(row.ContextMenu!, memo, trash);
            visibleRows.Add((memo, row, check));
            Rows.Children.Add(row);
        }
        selection.IntersectWith(visibleRows.Select(entry => entry.Memo.Path));
        UpdateSelection();
        if (focusInList) MemoList.Focus();
    }

    void SelectByClick(Memo memo, Button row, MouseButtonEventArgs e)
    {
        var modifiers = Keyboard.Modifiers;
        bool shift = modifiers.HasFlag(ModifierKeys.Shift);
        bool control = modifiers.HasFlag(ModifierKeys.Control);
        if (!shift && !control)
        {
            ClearSelection();
            anchor = memo.Path;
            return;
        }

        e.Handled = true;
        row.Focus();
        if (shift)
        {
            int start = visibleRows.FindIndex(entry => selection.Comparer.Equals(entry.Memo.Path, anchor));
            int end = visibleRows.FindIndex(entry => ReferenceEquals(entry.Memo, memo));
            if (start < 0)
            {
                anchor = memo.Path;
                start = end;
            }
            if (!control) selection.Clear();
            for (int i = Math.Min(start, end); i <= Math.Max(start, end); i++)
                selection.Add(visibleRows[i].Memo.Path);
        }
        else
        {
            if (!selection.Remove(memo.Path)) selection.Add(memo.Path);
            anchor = memo.Path;
        }
        UpdateSelection();
    }

    void SidebarKeyDown(object sender, System.Windows.Input.KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            if (folderEditor != null) EndFolderEdit(restoreFocus: true);
            else ClearSelection();
            e.Handled = true;
        }
        else if (e.Key == Key.A && Keyboard.Modifiers == ModifierKeys.Control && MemoList.IsKeyboardFocusWithin)
        {
            selection.UnionWith(visibleRows.Select(entry => entry.Memo.Path));
            UpdateSelection();
            e.Handled = true;
        }
    }

    void ClearSelection()
    {
        selection.Clear();
        anchor = null;
        UpdateSelection();
    }

    void UpdateSelection()
    {
        foreach (var (memo, row, check) in visibleRows)
        {
            bool active = selection.Contains(memo.Path);
            if (active) row.Background = (Brush)FindResource("ActiveBrush");
            else row.ClearValue(Control.BackgroundProperty);
            check.Visibility = active ? Visibility.Visible : Visibility.Collapsed;
        }
        SelectionBar.Visibility = selection.Count >= 2 ? Visibility.Visible : Visibility.Collapsed;
        SelectionCount.Text = $"{selection.Count}개 선택";
    }

    void PopulateMenu(ContextMenu menu, Memo memo, bool trash)
    {
        menu.Items.Clear();
        if (selection.Count >= 2 && selection.Contains(memo.Path))
        {
            PopulateBatchMenu(menu, visibleRows.Select(entry => entry.Memo)
                .Where(item => selection.Contains(item.Path)).ToArray(), trash);
            return;
        }

        menu.Items.Add(App.Item("경로 복사", async () => await App.CopyToClipboard(memo.Path)));
        if (trash)
        {
            menu.Items.Add(App.Item("되살리기", () => app.Try(() => app.Store.Restore(memo))));
            menu.Items.Add(App.Item("완전 삭제", () =>
            {
                if (MessageBox.Show("이 메모를 완전히 삭제할까요?", "메모앱", MessageBoxButton.YesNo) == MessageBoxResult.Yes)
                    app.Try(() => app.Store.Purge(memo));
            }));
            return;
        }

        menu.Items.Add(App.Item("보기", () => app.ShowMemo(memo)));
        menu.Items.Add(App.Item("숨기기", () => app.HideMemo(memo)));
        menu.Items.Add(App.Item("제목 입력", () => AfterPrompt("제목 입력", memo.Title, title => app.RenameMemo(memo, title), true)));
        menu.Items.Add(App.Item(memo.Important ? "중요 표시 해제" : "중요 표시", () => app.Change(memo, m => m.Important = !m.Important)));
        menu.Items.Add(app.MoveMenu(memo));
        menu.Items.Add(App.Item("삭제", () => app.DeleteMemo(memo)));
    }

    void PopulateBatchMenu(ContextMenu menu, Memo[] memos, bool trash)
    {
        MenuItem BatchItem(string label, Action<Memo> action) =>
            App.Item(label, () => app.RunMemoBatch(memos, action));

        menu.Items.Add(App.Item($"경로 {memos.Length}개 복사", async () =>
            await App.CopyToClipboard(string.Join(Environment.NewLine, memos.Select(memo => memo.Path)))));
        if (trash)
        {
            menu.Items.Add(BatchItem("되살리기", app.Store.Restore));
            menu.Items.Add(App.Item("완전 삭제", () =>
            {
                if (MessageBox.Show($"선택한 메모 {memos.Length}개를 완전히 삭제할까요?", "메모앱", MessageBoxButton.YesNo) == MessageBoxResult.Yes)
                    app.RunMemoBatch(memos, app.Store.Purge);
            }));
            return;
        }

        menu.Items.Add(BatchItem("보기", memo => app.ShowMemo(memo)));
        menu.Items.Add(BatchItem("숨기기", app.HideMemo));
        menu.Items.Add(BatchItem("접기", memo => app.Change(memo, m => m.Folded = true)));
        menu.Items.Add(BatchItem("펼치기", memo => app.Change(memo, m => m.Folded = false)));
        bool markImportant = !memos.All(m => m.Important);
        menu.Items.Add(BatchItem(markImportant ? "중요 표시" : "중요 표시 해제",
            memo => app.Change(memo, m => m.Important = markImportant)));

        var colors = new MenuItem { Header = "색상" };
        foreach (var (color, value) in Memo.Palette)
            colors.Items.Add(BatchItem(value.Name, memo => app.Change(memo, m => m.Color = color)));
        menu.Items.Add(colors);

        menu.Items.Add(app.MoveMenu(memos, folder => app.RunMemoBatch(memos, memo => app.MoveMemo(memo, folder))));
        menu.Items.Add(BatchItem("삭제", app.DeleteMemo));
    }

    void AfterPrompt(string title, string value, Action<string> action, bool emptyAllowed = false)
    {
        var input = new TextBox { Text = value, Margin = new Thickness(0, 0, 0, 8), Style = (Style)FindResource("FilledInput") };
        ShowPrompt(title, input, canAccept: () => emptyAllowed || !string.IsNullOrWhiteSpace(input.Text),
            onAccept: () => app.Try(() => action(input.Text)));
    }

    void ShowPrompt(string title, FrameworkElement body, string confirmLabel = "확인",
        bool showCancel = true, Func<bool>? canAccept = null, Action? onAccept = null)
    {
        var ok = new Button { Content = confirmLabel, IsDefault = true, Style = (Style)FindResource("PrimaryButton") };
        var buttons = new StackPanel
        {
            Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
            Children = { ok }
        };
        if (showCancel)
            buttons.Children.Add(new Button
            {
                Content = "취소", IsCancel = true, Style = (Style)FindResource("SecondaryButton"),
                Margin = new Thickness(6, 0, 0, 0)
            });
        var content = new Border
        {
            Style = (Style)FindResource("Card"), Padding = new Thickness(16), Margin = new Thickness(12),
            Child = new StackPanel { Children = { body, buttons } }
        };
        var area = WorkArea;
        const double width = 300;
        double adjacentLeft = app.Config.Side == "left" ? Left + Width : Left - width;
        var dialog = new Window
        {
            Owner = this, Title = title, Content = content, Width = width, SizeToContent = SizeToContent.Height,
            ResizeMode = ResizeMode.NoResize, WindowStartupLocation = WindowStartupLocation.Manual,
            Left = Math.Clamp(adjacentLeft, area.Left, Math.Max(area.Left, area.Right - width)),
            Top = Top + Height / 2,
            ShowInTaskbar = false, Topmost = true,
            Background = (System.Windows.Media.Brush)FindResource("PageBrush"),
            FontFamily = (System.Windows.Media.FontFamily)FindResource("AppFont"),
            Foreground = (System.Windows.Media.Brush)FindResource("TextBrush")
        };
        ok.Click += (_, _) => { if (canAccept?.Invoke() != false) dialog.DialogResult = true; };
        dialog.Loaded += (_, _) =>
        {
            dialog.Top = Math.Clamp(Top + (Height - dialog.ActualHeight) / 2,
                area.Top, Math.Max(area.Top, area.Bottom - dialog.ActualHeight));
            if (body is TextBox input)
            {
                input.Focus();
                input.SelectAll();
            }
        };
        bool wasPromptOpen = promptOpen;
        promptOpen = true;
        try
        {
            if (dialog.ShowDialog() == true) onAccept?.Invoke();
        }
        finally
        {
            Activate();
            promptOpen = wasPromptOpen;
        }
    }
    void SearchChanged(object sender, TextChangedEventArgs e)
    {
        if (SelectionBar == null) return;
        ClearSelection();
        RefreshRows();
    }
    void ClearSelectionClick(object sender, RoutedEventArgs e)
    {
        ClearSelection();
        MemoList.Focus();
    }
    void HandleClick(object sender, RoutedEventArgs e) => Expand(null, false);
    void CollapseClick(object sender, RoutedEventArgs e) => Collapse();
    void NewClick(object sender, RoutedEventArgs e) => app.NewMemo(selected is All or MemoStore.TrashFolder ? "" : selected);
    void AddFolderClick(object sender, RoutedEventArgs e) => BeginFolderEdit(newFolderTab);
    void SettingsClick(object sender, RoutedEventArgs e) => app.OpenSettings();
    void PinClick(object sender, RoutedEventArgs e) => app.Try(() => { app.Config.AutoHide = !app.Config.AutoHide; app.Config.Save(); Position(); });
}
