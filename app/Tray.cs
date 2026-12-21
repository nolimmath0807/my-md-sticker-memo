// 알림 영역에서 메모 전체 명령과 가져오기를 제공합니다.
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace MemoApp;

internal sealed class Tray : IDisposable
{
    [DllImport("user32.dll")] static extern bool DestroyIcon(nint icon);
    readonly App app;
    readonly Forms.NotifyIcon icon;
    readonly Forms.ContextMenuStrip menu = new();
    readonly Icon image;
    public Tray(App app)
    {
        this.app = app;
        using var bitmap = new Bitmap(32, 32);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            using var fill = new SolidBrush(Color.FromArgb(255, 232, 137));
            using var line = new Pen(Color.FromArgb(115, 87, 43), 2);
            graphics.FillRectangle(fill, 3, 3, 25, 25);
            graphics.DrawRectangle(line, 3, 3, 25, 25);
            graphics.DrawLine(line, 9, 11, 22, 11);
            graphics.DrawLine(line, 9, 17, 19, 17);
        }
        nint handle = bitmap.GetHicon();
        using (var source = Icon.FromHandle(handle)) image = (Icon)source.Clone();
        DestroyIcon(handle);
        icon = new Forms.NotifyIcon { Text = "메모앱", Icon = image, Visible = true, ContextMenuStrip = menu };
        icon.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) app.OpenSidebar(); };
        Refresh();
    }
    public void Refresh()
    {
        while (menu.Items.Count > 0)
        {
            var item = menu.Items[0];
            menu.Items.RemoveAt(0);
            item.Dispose();
        }
        void Add(string label, Action action) => menu.Items.Add(label, null, (_, _) => action());
        foreach (var (key, label) in App.Commands)
        {
            app.Config.Hotkeys.TryGetValue(key, out string? keys);
            var item = new Forms.ToolStripMenuItem(label) { ShortcutKeyDisplayString = keys ?? "", ShowShortcutKeys = true };
            item.Click += (_, _) => app.Execute(key);
            menu.Items.Add(item);
        }
        menu.Items.Add(new Forms.ToolStripSeparator());
        foreach (var (mode, name) in App.PinModes) Add("모두 " + name, () => app.PinAll(mode));
        menu.Items.Add(new Forms.ToolStripSeparator());
        Add("휴지통", () => app.OpenSidebar(MemoStore.TrashFolder));
        Add("설정", app.OpenSettings);
        Add("기존 메모 가져오기…", Import);
        Add("종료", app.ExitApp);
    }
    void Import() => app.Try(() =>
    {
        var dialog = new OpenFolderDialog { Title = "가져올 메모 폴더 선택" };
        if (dialog.ShowDialog() != true) return;
        if (!Directory.EnumerateFiles(dialog.FolderName, "*.stf").Any())
        {
            MessageBox.Show("선택한 폴더에 STF 파일이 없습니다.", "메모앱");
            return;
        }
        if (MessageBox.Show("선택한 폴더에서 기존 메모를 가져올까요?", "메모앱", MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
        int count = Importer.Import(app.Store, dialog.FolderName);
        MessageBox.Show($"메모 {count}개를 가져왔습니다.", "메모앱");
        app.OpenSidebar(Importer.Folder);
    });
    public void HotkeyFailure(string keys) => icon.ShowBalloonTip(4500, "메모앱 단축키", $"{keys}을 다른 프로그램이 쓰고 있습니다.", Forms.ToolTipIcon.Warning);
    public void Dispose() { icon.Visible = false; icon.Dispose(); menu.Dispose(); image.Dispose(); }
}
