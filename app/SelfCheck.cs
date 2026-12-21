// 파일 변환과 화면 배치의 기본 동작을 확인합니다.
using System.Windows;

namespace MemoApp;

internal static class SelfCheck
{
    public static int Run()
    {
        try
        {
            static void Check(bool value, string name)
            {
                if (!value) throw new InvalidOperationException(name);
                Console.WriteLine($"PASS {name}");
            }
            const string body = "한글 😀\r\n- [ ] 확인\n";
            var memo = Memo.Parse("test.md", "---\ntitle: \"한글 # 제목\" # 설명\npinned: top # 설명\ncustom: '원문'\n---\n" + body);
            var roundTrip = Memo.Parse(memo.Path, memo.Serialize());
            Check(roundTrip.Body == body && roundTrip.Title == "한글 # 제목" && roundTrip.Pinned == "top" &&
                roundTrip.Extra["custom"] == "'원문'" && Memo.Parse("test.md", body).Body == body, "Markdown round-trip");
            Check(new Memo { Title = "CON." }.FileNameFor() == "_CON.md" &&
                new Memo { Title = new string('가', 60) }.FileNameFor().Length == 53 &&
                new Memo { Title = "?", Body = "첫줄\n둘째" }.FileNameFor() == "첫줄.md", "File names");
            Rect primary = new(0, 0, 2560, 1392), secondary = new(-2560, 0, 2560, 1392);
            Check(Layout.EnsureVisible(new Rect(-3000, 40, 300, 24), [primary, secondary]).X == 30 &&
                Layout.EnsureVisible(new Rect(-1000, 40, 300, 24), [primary, secondary]).X == -1000 &&
                Layout.EnsureVisible(new Rect(-1000, 40, 300, 24), [primary]).X == 30, "Monitor visibility");
            var sizes = Enumerable.Repeat(new Size(510, 200), 14).ToArray();
            var rects = Layout.Arrange(sizes, primary).Zip(sizes, (p, s) => new Rect(p, s)).ToArray();
            Check(rects.SelectMany((a, i) => rects.Skip(i + 1).Select(b => !a.IntersectsWith(b))).All(b => b), "Non-overlapping arrangement");
            return 0;
        }
        catch (Exception error) { Console.Error.WriteLine($"FAIL {error.Message}"); return 1; }
    }
}
