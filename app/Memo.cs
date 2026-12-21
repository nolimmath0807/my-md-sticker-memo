// 메모의 머리말, 파일 이름과 색상을 관리합니다.
using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace MemoApp;

internal sealed class Memo
{
    public string Path = "", Title = "", Body = "", Color = "yellow", Pinned = "normal", Origin = "";
    public double X = 100, Y = 120, Width = 320, Height = 250;
    public bool Folded, Hidden, Important, Locked, AutoName;
    public DateTime Created = DateTime.Now, Modified = DateTime.Now;
    public Dictionary<string, string> Extra = new();
    public string DisplayTitle => First(Title, FirstLine(Body), System.IO.Path.GetFileNameWithoutExtension(Path), "새 메모");
    public static string FirstLine(string body) => body.Split('\n', 2)[0].Trim();
    static string First(params string[] values) => values.First(v => !string.IsNullOrWhiteSpace(v));

    public static readonly Dictionary<string, (string Name, string Body, string Bar)> Palette = new()
    {
        ["yellow"] = ("노랑", "#FFF8DE", "#F7E6AB"), ["pink"] = ("분홍", "#FFF0F5", "#F8D9E7"),
        ["purple"] = ("보라", "#F5EFFF", "#E7DAF8"), ["sky"] = ("하늘", "#EDF7FF", "#D5EBFC"),
        ["mint"] = ("민트", "#EAF9F3", "#CFEFE3"), ["lime"] = ("연두", "#F3F9E6", "#E1EEC3"),
        ["orange"] = ("주황", "#FFF2E6", "#FADFC5"), ["white"] = ("흰색", "#FFFFFF", "#F2F4F6")
    };

    public static Memo Parse(string path, string text)
    {
        var memo = new Memo { Path = path, Body = text };
        var front = Regex.Match(text, @"\A---\r?\n(?<header>[\s\S]*?)^---(?:\r?\n|\z)", RegexOptions.Multiline);
        if (!front.Success) return memo;
        memo.Body = text[front.Length..];
        foreach (string line in front.Groups["header"].Value.Split('\n'))
        {
            int colon = line.IndexOf(':');
            if (colon < 1) continue;
            string key = line[..colon].Trim(), raw = line[(colon + 1)..].Trim();
            var match = Regex.Match(raw, """^("(?:\\.|[^"\\])*"|'(?:''|[^'])*')\s*(?:#.*)?$""");
            string value = Regex.Replace(raw, @"(?:^|\s+)#.*$", "").Trim();
            if (match.Success)
            {
                string quoted = match.Groups[1].Value;
                try { value = quoted[0] == '"' ? JsonSerializer.Deserialize<string>(quoted)! : quoted[1..^1].Replace("''", "'"); }
                catch (JsonException) { value = quoted[1..^1]; }
            }
            double Number(double fallback) => double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out double n) && double.IsFinite(n) ? n : fallback;
            bool flag = bool.TryParse(value, out bool parsed) && parsed;
            switch (key)
            {
                case "title": memo.Title = value; break;
                case "color": memo.Color = Palette.ContainsKey(value) ? value : "yellow"; break;
                case "x": memo.X = Number(memo.X); break;
                case "y": memo.Y = Number(memo.Y); break;
                case "width": memo.Width = Math.Max(100, Number(memo.Width)); break;
                case "height": memo.Height = Math.Max(80, Number(memo.Height)); break;
                case "folded": memo.Folded = flag; break;
                case "hidden": memo.Hidden = flag; break;
                case "important": memo.Important = flag; break;
                case "locked": memo.Locked = flag; break;
                case "autoName": memo.AutoName = flag; break;
                case "pinned": memo.Pinned = value is "top" or "desktop" ? value : "normal"; break;
                case "origin": memo.Origin = value; break;
                case "created": if (DateTime.TryParse(value, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var date)) memo.Created = date; break;
                default: memo.Extra[key] = raw; break;
            }
        }
        return memo;
    }

    public string Serialize()
    {
        static string Quote(string text) => JsonSerializer.Serialize(text, new JsonSerializerOptions { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping });
        static string Bool(bool value) => value ? "true" : "false";
        return FormattableString.Invariant($"---\ntitle: {Quote(Title)}\ncolor: {Color}\nx: {X}\ny: {Y}\nwidth: {Width}\nheight: {Height}\nfolded: {Bool(Folded)}\npinned: {Pinned}\nhidden: {Bool(Hidden)}\nimportant: {Bool(Important)}\ncreated: {Created:O}\nlocked: {Bool(Locked)}\nautoName: {Bool(AutoName)}\norigin: {Quote(Origin)}\n")
            + string.Concat(Extra.Select(pair => $"{pair.Key}: {pair.Value}\n")) + "---\n" + Body;
    }

    public string FileNameFor()
    {
        foreach (string candidate in new[] { Title, FirstLine(Body), Created.ToString("yyyyMMdd_HHmm") })
        {
            string name = new(candidate.Where(c => !char.IsControl(c) && !"<>:\"/\\|?*".Contains(c)).Take(50).ToArray());
            if (name.Length > 0 && char.IsHighSurrogate(name[^1])) name = name[..^1];
            name = name.Trim().TrimEnd('.', ' ').TrimStart('.');
            if (name.Length == 0) continue;
            if (Regex.IsMatch(name.Split('.')[0], @"^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])$", RegexOptions.IgnoreCase)) name = "_" + name;
            return name[..Math.Min(50, name.Length)] + ".md";
        }
        throw new InvalidOperationException();
    }

    public static string UniquePath(string folder, string file)
    {
        string path = System.IO.Path.Combine(folder, file);
        for (int i = 2; File.Exists(path) || Directory.Exists(path); i++)
            path = System.IO.Path.Combine(folder, $"{System.IO.Path.GetFileNameWithoutExtension(file)} ({i}){System.IO.Path.GetExtension(file)}");
        return path;
    }
}
