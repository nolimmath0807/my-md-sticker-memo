// 설정 입력을 저장하고 단축키와 사이드바에 반영합니다.
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;

namespace MemoApp;

public partial class SettingsWindow : Window
{
    readonly App app;
    readonly Dictionary<string, TextBox> hotkeyBoxes = new();
    internal SettingsWindow(App app)
    {
        this.app = app;
        InitializeComponent();
        var config = app.Config;
        RootBox.Text = config.Root;
        Browse.IsEnabled = !app.ExplicitRoot;
        AutoStartBox.IsEnabled = !app.ExplicitRoot;
        SideBox.SelectedIndex = config.Side == "left" ? 1 : 0;
        AutoHideBox.IsChecked = config.AutoHide;
        AutoStartBox.IsChecked = config.Autostart;
        FontBox.ItemsSource = Fonts.SystemFontFamilies.Select(font => font.Source).OrderBy(name => name);
        FontBox.Text = config.Font;
        foreach (var (key, label) in App.Commands)
        {
            var input = new TextBox { Text = config.Hotkeys.GetValueOrDefault(key, ""), IsReadOnly = true, Style = (Style)FindResource("FilledInput") };
            System.Windows.Automation.AutomationProperties.SetName(input, label);
            input.PreviewKeyDown += RecordKey;
            var text = new TextBlock { Text = label, Style = (Style)FindResource("FieldLabel"), Width = 160, VerticalAlignment = VerticalAlignment.Center };
            HotkeyRows.Children.Add(new DockPanel { Margin = new Thickness(0, 0, 0, 4), Children = { text, input } });
            hotkeyBoxes[key] = input;
        }
    }
    void BrowseClick(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFolderDialog { Title = "메모 저장 폴더 선택", InitialDirectory = RootBox.Text };
        if (dialog.ShowDialog(this) == true) RootBox.Text = dialog.FolderName;
    }
    static void RecordKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Tab && (Keyboard.Modifiers is ModifierKeys.None or ModifierKeys.Shift)) return;
        e.Handled = true;
        var box = (TextBox)sender;
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        if (key == Key.Back && Keyboard.Modifiers == ModifierKeys.None) { box.Clear(); return; }
        if (key is Key.None or Key.LeftAlt or Key.RightAlt or Key.LeftCtrl or Key.RightCtrl or Key.LeftShift or Key.RightShift or Key.LWin or Key.RWin or Key.Escape) return;
        var modifiers = Keyboard.Modifiers;
        var parts = new List<string>();
        if (modifiers.HasFlag(ModifierKeys.Control)) parts.Add("Ctrl");
        if (modifiers.HasFlag(ModifierKeys.Alt)) parts.Add("Alt");
        if (modifiers.HasFlag(ModifierKeys.Shift)) parts.Add("Shift");
        if (modifiers.HasFlag(ModifierKeys.Windows)) parts.Add("Win");
        parts.Add(key.ToString());
        box.Text = string.Join("+", parts);
    }
    void SaveClick(object sender, RoutedEventArgs e) => app.Try(() =>
    {
        var config = app.Config;
        bool rootChanged = !app.ExplicitRoot && !RootBox.Text.Equals(config.Root, StringComparison.OrdinalIgnoreCase);
        config.Side = SideBox.SelectedIndex == 1 ? "left" : "right";
        config.AutoHide = AutoHideBox.IsChecked == true;
        config.Autostart = AutoStartBox.IsChecked == true;
        config.Font = string.IsNullOrWhiteSpace(FontBox.Text) ? "Malgun Gothic" : FontBox.Text.Trim();
        config.Hotkeys = hotkeyBoxes.ToDictionary(pair => pair.Key, pair => pair.Value.Text);
        config.Save();
        app.ApplySettings();
        if (rootChanged)
        {
            var next = Settings.Load(RootBox.Text);
            next.Side = config.Side;
            next.AutoHide = config.AutoHide;
            next.Autostart = config.Autostart;
            next.Font = config.Font;
            next.Hotkeys = config.Hotkeys;
            next.Save();
            Settings.SetRoot(next.Root);
            MessageBox.Show(this, "메모앱을 종료한 뒤 다시 열면 새 폴더를 사용합니다.", "메모앱");
        }
        Close();
    });
    void CancelClick(object sender, RoutedEventArgs e) => Close();
}
