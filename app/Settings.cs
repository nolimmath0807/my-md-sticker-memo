// 메모 설정과 Windows 로그인 자동 실행을 관리합니다.
using Microsoft.Win32;
using System.Text.Json;

namespace MemoApp;

internal sealed class Settings
{
    public string Root { get; set; } = "";
    public List<string> FolderOrder { get; set; } = new();
    public string Side { get; set; } = "right";
    public double SidebarWidth { get; set; } = 340;
    public double HandleTop { get; set; } = 0.5;
    public bool AutoHide { get; set; } = true;
    public string Font { get; set; } = "Malgun Gothic";
    public bool Autostart { get; set; } = true;
    public Dictionary<string, string> Hotkeys { get; set; } = new() { ["new"] = "Alt+F1" };
    static string Pointer => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "메모앱", "root.txt");
    public static string DefaultRoot() => File.Exists(Pointer) && File.ReadAllText(Pointer).Trim() is { Length: > 0 } root
        ? root
        : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "메모");
    public static void SetRoot(string root)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Pointer)!);
        File.WriteAllText(Pointer, root);
    }
    public static Settings Load(string root)
    {
        string path = Path.Combine(root, ".설정.json");
        Settings settings = new();
        try { if (File.Exists(path)) settings = JsonSerializer.Deserialize<Settings>(File.ReadAllText(path)) ?? settings; }
        catch (JsonException) { }
        settings.Root = root;
        settings.FolderOrder ??= new();
        return settings;
    }
    public void Save()
    {
        FolderOrder = FolderOrder.Where(folder => !string.IsNullOrEmpty(folder) && !Path.IsPathRooted(folder) &&
            folder.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                .All(segment => segment.Length > 0 && !segment.StartsWith('.')) &&
            Directory.Exists(Path.Combine(Root, folder)))
            .Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        File.WriteAllText(Path.Combine(Root, ".설정.json"), JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
    }
    public void ApplyAutostart()
    {
        using var key = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
        if (Autostart) key.SetValue("MemoApp", $"\"{Environment.ProcessPath}\"");
        else key.DeleteValue("MemoApp", false);
    }
}
