// 여러 화면에서 메모의 표시 위치와 정렬을 계산합니다.
using System.Windows;

namespace MemoApp;

internal static class Layout
{
    public static Point Cascade(int index) => new(40 + index % 16 * 25, 60 + index % 16 * 25);
    public static Point EnsureVisible(Rect title, IReadOnlyList<Rect> screens)
    {
        if (screens.Any(screen => { var overlap = Rect.Intersect(title, screen); return overlap.Width >= 40 && overlap.Height >= 12; }))
            return title.TopLeft;
        return new Point(screens[0].Left + 30, screens[0].Top + 30);
    }
    public static double MonitorTopAt(double x, IReadOnlyList<Rect> screens) =>
        screens.FirstOrDefault(s => x >= s.Left && x < s.Right, screens[0]).Top;

    public static IEnumerable<Point> Arrange(IEnumerable<Size> sizes, Rect area)
    {
        double x = area.Left, y = area.Top, rowHeight = 0;
        int overflow = 0;
        foreach (var size in sizes)
        {
            if (x > area.Left && x + size.Width > area.Right)
            {
                x = area.Left;
                y += rowHeight + 8;
                rowHeight = 0;
            }
            if (y + size.Height > area.Bottom)
            {
                var offset = Cascade(overflow++);
                yield return area.TopLeft + (Vector)offset;
                continue;
            }
            yield return new Point(x, y);
            x += size.Width + 8;
            rowHeight = Math.Max(rowHeight, size.Height);
        }
    }
}
