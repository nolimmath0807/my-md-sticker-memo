// UTF-16 LE 메모를 마크다운 파일로 가져옵니다.
using System.Text;

namespace MemoApp;

internal static class Importer
{
    public const string Folder = "가져온 메모";
    public static int Import(MemoStore store, string source)
    {
        int count = 0;
        foreach (string path in Directory.EnumerateFiles(source, "*.stf").OrderBy(p => p))
        {
            var position = Layout.Cascade(count);
            using var reader = new StreamReader(path, Encoding.Unicode, true);
            store.Create(Folder, new Memo
            {
                Body = reader.ReadToEnd().TrimEnd('\0'), Created = File.GetLastWriteTime(path),
                X = position.X, Y = position.Y
            });
            count++;
        }
        return count;
    }
}
