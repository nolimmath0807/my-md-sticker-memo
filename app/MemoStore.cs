// 메모 파일을 저장하고 바깥에서 바뀐 내용을 감지합니다.
using System.Windows.Threading;

namespace MemoApp;

internal sealed class MemoStore : IDisposable
{
    public const string TrashFolder = ".휴지통";
    public readonly string Root;
    public readonly Dictionary<string, Memo> Memos = new(StringComparer.OrdinalIgnoreCase);
    readonly Dictionary<string, string> observed = new(StringComparer.OrdinalIgnoreCase);
    readonly FileSystemWatcher watcher;
    readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
    readonly DispatcherTimer debounce = new() { Interval = TimeSpan.FromMilliseconds(300) };
    readonly List<(string Old, string New)> renames = new();
    readonly List<(string Old, string New)> folderRenames = new();
    readonly HashSet<string> pending = new(StringComparer.OrdinalIgnoreCase);
    readonly object saveGate = new();
    Task saveQueue = Task.CompletedTask;
    bool rescan;
    bool reconciling;
    public event Action<Memo>? Added, Changed, Removed;
    public event Action<Memo, string>? Moved;
    public event Action? Refreshed;
    public event Action<string, string>? FolderRenamed;

    public MemoStore(string root)
    {
        Root = Path.GetFullPath(root);
        Directory.CreateDirectory(Root);
        Reconcile();
        debounce.Tick += (_, _) => ProcessChanges();
        watcher = new FileSystemWatcher(Root) { IncludeSubdirectories = true, NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName | NotifyFilters.LastWrite | NotifyFilters.Size };
        watcher.Created += (_, e) => Queue(e.FullPath);
        watcher.Changed += (_, e) => Queue(e.FullPath);
        watcher.Deleted += (_, e) => Queue(e.FullPath);
        watcher.Renamed += (_, e) => Queue(e.FullPath, e.OldFullPath);
        watcher.Error += (_, _) => Queue(null);
        watcher.EnableRaisingEvents = true;
        Reconcile();
    }

    public bool IsTrash(Memo memo) => Relative(memo.Path).StartsWith(TrashFolder + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
    public string Relative(string path) => Path.GetRelativePath(Root, path);
    public string FolderOf(Memo memo) => Path.GetDirectoryName(Relative(memo.Path)) ?? "";
    bool VisibleSegments(string relative) => relative.Split(Path.DirectorySeparatorChar).All(s => !s.StartsWith('.'));
    bool Track(string path)
    {
        string relative = Relative(path);
        if (!Path.GetExtension(path).Equals(".md", StringComparison.OrdinalIgnoreCase)) return false;
        if (relative.StartsWith(TrashFolder + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            relative = relative[(TrashFolder.Length + 1)..];
        return VisibleSegments(relative);
    }
    IEnumerable<string> Directories(string path, bool includeTrash = false)
    {
        foreach (string folder in Directory.EnumerateDirectories(path))
        {
            if ((File.GetAttributes(folder) & FileAttributes.ReparsePoint) != 0) continue;
            string name = Path.GetFileName(folder);
            if (name.StartsWith('.') && !(includeTrash && name == TrashFolder)) continue;
            yield return folder;
            foreach (string child in Directories(folder)) yield return child;
        }
    }
    public IReadOnlyList<string> Folders => Directories(Root).Select(Relative).OrderBy(s => s).ToArray();

    void Queue(string? path, string? oldPath = null)
    {
        dispatcher.BeginInvoke(() =>
        {
            if (path != null && Track(path))
            {
                pending.Add(path);
                if (oldPath != null && Track(oldPath))
                {
                    renames.Add((oldPath, path));
                    pending.Add(oldPath);
                }
            }
            else if (path == null || VisibleSegments(Relative(path)) || (oldPath != null && Track(oldPath)))
            {
                rescan = true;
                if (path != null && oldPath != null && Directory.Exists(path))
                    folderRenames.Add((oldPath, path));
            }
            else return;
            debounce.Stop();
            debounce.Start();
        });
    }
    void ProcessChanges()
    {
        debounce.Stop();
        bool changed = renames.Count > 0 || folderRenames.Count > 0;
        foreach (var (old, next) in renames)
        {
            if (!File.Exists(old) && File.Exists(next) && !Memos.ContainsKey(next) && Memos.TryGetValue(old, out var memo))
                UpdatePath(memo, next);
        }
        renames.Clear();
        foreach (var (old, next) in folderRenames)
        {
            foreach (var memo in Memos.Values.Where(m => m.Path.StartsWith(old + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)).ToArray())
            {
                string target = next + memo.Path[old.Length..];
                if (Track(target) && !Memos.ContainsKey(target) && File.Exists(target))
                    UpdatePath(memo, target);
            }
        }
        folderRenames.Clear();
        if (rescan)
        {
            pending.Clear();
            rescan = false;
            ReconcileAsync();
            return;
        }
        if (pending.Count == 0)
        {
            if (changed) Refreshed?.Invoke();
            return;
        }
        string[] pathsToRead = pending.ToArray();
        pending.Clear();
        _ = Task.Run(() =>
        {
            if (!Directory.Exists(Root)) return;
            var snapshots = new List<(string Path, string? Raw, DateTime Modified)>(pathsToRead.Length);
            foreach (string path in pathsToRead)
            {
                if (!File.Exists(path))
                {
                    snapshots.Add((path, null, DateTime.MinValue));
                    continue;
                }
                string? raw = Read(path);
                if (raw != null)
                    snapshots.Add((path, raw, File.GetLastWriteTime(path)));
            }
            dispatcher.BeginInvoke(() =>
            {
                bool updated = changed;
                foreach (var (path, raw, modified) in snapshots)
                {
                    if (ApplySnapshot(path, raw, modified)) updated = true;
                }
                if (updated) Refreshed?.Invoke();
            });
        });
    }
    public void ReconcileAsync()
    {
        if (reconciling) return;
        reconciling = true;
        _ = Task.Run(() =>
        {
            try
            {
                if (!Directory.Exists(Root)) return;
                HashSet<string> paths;
                try
                {
                    paths = Directories(Root, true).Prepend(Root).SelectMany(folder => Directory.EnumerateFiles(folder, "*.md"))
                        .Where(Track).ToHashSet(StringComparer.OrdinalIgnoreCase);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    return;
                }
                var snapshots = new List<(string Path, string? Raw, DateTime Modified)>(paths.Count);
                foreach (string path in paths)
                {
                    string? raw = Read(path);
                    if (raw != null)
                        snapshots.Add((path, raw, File.GetLastWriteTime(path)));
                }
                dispatcher.BeginInvoke(() =>
                {
                    bool changed = false;
                    foreach (string missing in Memos.Keys.Where(path => !paths.Contains(path)).ToArray())
                        if (ApplySnapshot(missing, null, DateTime.MinValue)) changed = true;
                    foreach (var (path, raw, modified) in snapshots)
                        if (ApplySnapshot(path, raw, modified)) changed = true;
                    if (changed) Refreshed?.Invoke();
                });
            }
            finally { dispatcher.BeginInvoke(() => reconciling = false); }
        });
    }
    public void Reconcile()
    {
        if (!Directory.Exists(Root)) return;
        HashSet<string> paths;
        try
        {
            paths = Directories(Root, true).Prepend(Root).SelectMany(folder => Directory.EnumerateFiles(folder, "*.md"))
                .Where(Track).ToHashSet(StringComparer.OrdinalIgnoreCase);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return;
        }
        bool changed = false;
        foreach (string missing in Memos.Keys.Where(path => !paths.Contains(path)).ToArray())
            if (Refresh(missing)) changed = true;
        foreach (string path in paths)
            if (Refresh(path)) changed = true;
        if (changed) Refreshed?.Invoke();
    }
    bool ApplySnapshot(string path, string? raw, DateTime modified)
    {
        if (raw == null)
        {
            if (File.Exists(path)) return false;
            observed.Remove(path);
            if (Memos.Remove(path, out var removed)) { Removed?.Invoke(removed); return true; }
            return false;
        }
        if (observed.TryGetValue(path, out string? previous) && previous == raw) return false;
        observed[path] = raw;
        var memo = Memo.Parse(path, raw);
        memo.Modified = modified;
        bool existing = Memos.ContainsKey(path);
        Memos[path] = memo;
        if (existing) Changed?.Invoke(memo);
        else Added?.Invoke(memo);
        return true;
    }
    bool Refresh(string path)
    {
        if (!File.Exists(path))
            return ApplySnapshot(path, null, DateTime.MinValue);
        string? raw = Read(path);
        if (raw == null) return false;
        return ApplySnapshot(path, raw, File.GetLastWriteTime(path));
    }
    static string? Read(string path)
    {
        try
        {
            using var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream);
            return reader.ReadToEnd();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { return null; }
    }
    public Memo Create(string folder, Memo memo)
    {
        string directory = Directory.CreateDirectory(Path.Combine(Root, folder)).FullName;
        memo.Path = Memo.UniquePath(directory, memo.FileNameFor());
        Save(memo);
        Added?.Invoke(memo);
        return memo;
    }
    public bool CanWrite(Memo memo)
    {
        if (!File.Exists(memo.Path) || !observed.TryGetValue(memo.Path, out string? last)) return false;
        if (Read(memo.Path) == last) return true;
        Refresh(memo.Path);
        return false;
    }
    public void Save(Memo memo)
    {
        if (memo.AutoName && (!string.IsNullOrWhiteSpace(memo.Title) || Memo.FirstLine(memo.Body).Length > 0))
        {
            memo.AutoName = false;
            string directory = Path.GetDirectoryName(memo.Path)!;
            if (!string.Equals(memo.Path, Path.Combine(directory, memo.FileNameFor()), StringComparison.OrdinalIgnoreCase))
                Move(memo, Memo.UniquePath(directory, memo.FileNameFor()));
        }
        string raw = memo.Serialize();
        if (observed.TryGetValue(memo.Path, out string? current) && current == raw)
        {
            Memos[memo.Path] = memo;
            return;
        }
        string temp = Path.Combine(Path.GetDirectoryName(memo.Path)!, $".{Guid.NewGuid():N}.tmp");
        try
        {
            File.WriteAllText(temp, raw);
            File.Move(temp, memo.Path, true);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
        observed[memo.Path] = raw;
        Memos[memo.Path] = memo;
        memo.Modified = File.GetLastWriteTime(memo.Path);
        Refreshed?.Invoke();
    }
    public void SaveBackground(Memo memo)
    {
        if (memo.AutoName && (!string.IsNullOrWhiteSpace(memo.Title) || Memo.FirstLine(memo.Body).Length > 0))
        {
            Save(memo);
            return;
        }
        string raw = memo.Serialize();
        if (!observed.TryGetValue(memo.Path, out string? expectedLast)) return;
        if (expectedLast == raw)
        {
            Memos[memo.Path] = memo;
            return;
        }
        string path = memo.Path;
        observed[path] = raw;
        Memos[path] = memo;
        memo.Modified = DateTime.Now;
        lock (saveGate)
        {
            saveQueue = saveQueue.ContinueWith(_ =>
            {
                try
                {
                    if (!File.Exists(path)) return;
                    string? disk = Read(path);
                    if (disk != expectedLast && disk != raw)
                    {
                        DateTime mod = File.GetLastWriteTime(path);
                        dispatcher.BeginInvoke(() =>
                        {
                            if (ApplySnapshot(path, disk, mod)) Refreshed?.Invoke();
                        });
                        return;
                    }
                    string temp = Path.Combine(Path.GetDirectoryName(path)!, $".{Guid.NewGuid():N}.tmp");
                    try
                    {
                        File.WriteAllText(temp, raw);
                        File.Move(temp, path, true);
                    }
                    finally { if (File.Exists(temp)) File.Delete(temp); }
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
            }, TaskScheduler.Default);
        }
    }
    public void FlushPendingSaves()
    {
        Task current;
        lock (saveGate) current = saveQueue;
        current.Wait(TimeSpan.FromSeconds(3));
    }
    void UpdatePath(Memo memo, string next)
    {
        string old = memo.Path;
        Memos.Remove(old);
        if (observed.Remove(old, out string? raw)) observed[next] = raw;
        memo.Path = next;
        Memos[next] = memo;
        Moved?.Invoke(memo, old);
    }
    void Move(Memo memo, string next)
    {
        if (File.Exists(memo.Path)) File.Move(memo.Path, next);
        UpdatePath(memo, next);
    }
    public void Rename(Memo memo, string name)
    {
        memo.Title = name.Trim();
        memo.AutoName = false;
        string folder = Path.GetDirectoryName(memo.Path)!;
        if (!string.Equals(memo.Path, Path.Combine(folder, memo.FileNameFor()), StringComparison.OrdinalIgnoreCase))
            Move(memo, Memo.UniquePath(folder, memo.FileNameFor()));
        Save(memo);
    }
    public void MoveTo(Memo memo, string folder)
    {
        if (FolderOf(memo).Equals(folder, StringComparison.OrdinalIgnoreCase)) return;
        string destination = Directory.CreateDirectory(Path.Combine(Root, folder)).FullName;
        Move(memo, Memo.UniquePath(destination, Path.GetFileName(memo.Path)));
        Save(memo);
    }
    public void Trash(Memo memo)
    {
        memo.Origin = Relative(memo.Path);
        MoveTo(memo, TrashFolder);
    }
    public void Restore(Memo memo)
    {
        string origin = memo.Origin;
        string folder = Path.GetDirectoryName(origin) ?? "";
        if (Path.IsPathRooted(origin) || folder.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar).Any(s => s.StartsWith('.'))) folder = "";
        memo.Origin = "";
        string destination = Directory.CreateDirectory(Path.Combine(Root, folder)).FullName;
        string file = Path.GetFileName(origin);
        if (string.IsNullOrEmpty(file) || !file.EndsWith(".md", StringComparison.OrdinalIgnoreCase) || file.StartsWith('.'))
            file = Path.GetFileName(memo.Path);
        Move(memo, Memo.UniquePath(destination, file));
        Save(memo);
    }
    public void Purge(Memo memo) { File.Delete(memo.Path); Refresh(memo.Path); Refreshed?.Invoke(); }

    static string FolderName(string name)
    {
        name = name.Trim().TrimEnd('.', ' ');
        if (name.Length == 0) throw new IOException("폴더 이름을 입력해 주세요.");
        if (name.StartsWith('.') || name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
            throw new IOException("폴더 이름을 확인해 주세요.");
        return name;
    }
    string NewFolderPath(string parent, string name, string? current = null)
    {
        string path = Path.Combine(parent, FolderName(name));
        if (!string.Equals(path, current, StringComparison.OrdinalIgnoreCase) && Directory.Exists(path))
            throw new IOException("이미 있는 폴더입니다.");
        return path;
    }
    public string AddFolder(string parent, string name)
    {
        string directory = Path.Combine(Root, parent);
        string path = NewFolderPath(directory, name);
        if (!Directory.Exists(directory)) throw new IOException("상위 폴더를 찾을 수 없습니다.");
        Directory.CreateDirectory(path);
        Refreshed?.Invoke();
        return Relative(path);
    }
    static IEnumerable<FileSystemInfo> FolderEntries(DirectoryInfo directory)
    {
        if ((directory.Attributes & FileAttributes.ReparsePoint) != 0)
            throw new IOException("연결된 폴더는 삭제할 수 없습니다.");

        foreach (var entry in directory.EnumerateFileSystemInfos())
        {
            yield return entry;
            if (entry is DirectoryInfo child && (entry.Attributes & FileAttributes.ReparsePoint) == 0)
                foreach (var nested in FolderEntries(child)) yield return nested;
        }
    }

    public string[] FolderMemoPaths(string folder) =>
        FolderEntries(new DirectoryInfo(Path.Combine(Root, folder)))
            .OfType<FileInfo>()
            .Where(file => (file.Attributes & FileAttributes.ReparsePoint) == 0 &&
                file.Extension.Equals(".md", StringComparison.OrdinalIgnoreCase))
            .Select(file => file.FullName).ToArray();

    public void TrashFolderMemo(string path, Action<Memo> deleteOpenMemo)
    {
        if (!File.Exists(path)) return;
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("연결된 메모는 이동할 수 없습니다.");
        if (Memos.TryGetValue(path, out var memo))
        {
            deleteOpenMemo(memo);
            return;
        }

        string raw = Read(path) ?? throw new IOException("메모 파일을 읽을 수 없습니다.");
        Trash(Memo.Parse(path, raw));
    }

    public bool DeleteFolder(string folder)
    {
        var directory = new DirectoryInfo(Path.Combine(Root, folder));
        if (!directory.Exists) return true;

        var entries = FolderEntries(directory).ToArray();
        if (entries.Any(entry => (entry.Attributes & FileAttributes.ReparsePoint) != 0 ||
            (entry is FileInfo && !entry.Name.Equals("desktop.ini", StringComparison.OrdinalIgnoreCase))))
            return false;

        foreach (var file in entries.OfType<FileInfo>())
        {
            if (file.IsReadOnly) file.IsReadOnly = false;
            file.Delete();
        }
        foreach (var child in entries.OfType<DirectoryInfo>().Reverse())
            child.Delete();
        directory.Delete();
        return true;
    }

    public string RenameFolder(string folder, string name)
    {
        string from = Path.Combine(Root, folder);
        string to = NewFolderPath(Path.GetDirectoryName(from)!, name, from);
        if (string.Equals(from, to, StringComparison.Ordinal)) return folder;
        Directory.Move(from, to);
        string renamed = Relative(to);
        foreach (var memo in Memos.Values.Where(m => m.Path.StartsWith(from + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)).ToArray())
            UpdatePath(memo, to + memo.Path[from.Length..]);
        FolderRenamed?.Invoke(folder, renamed);
        Refreshed?.Invoke();
        return renamed;
    }
    public void Dispose() { watcher.Dispose(); debounce.Stop(); }
}
