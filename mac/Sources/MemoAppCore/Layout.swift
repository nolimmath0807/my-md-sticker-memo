// 여러 화면에서 메모의 표시 위치와 정렬, 좌표계 변환을 계산합니다.
import CoreGraphics
import Foundation

public enum Layout {
    public static func cascade(index: Int) -> CGPoint {
        CGPoint(x: 40 + Double(index % 16) * 25, y: 60 + Double(index % 16) * 25)
    }

    public static func ensureVisible(title: CGRect, screens: [CGRect]) -> CGPoint {
        guard let first = screens.first else { return title.origin }
        let visible = screens.contains { screen in
            let overlap = title.intersection(screen)
            return !overlap.isNull && overlap.width >= 40 && overlap.height >= 12
        }
        return visible ? title.origin : CGPoint(x: first.minX + 30, y: first.minY + 30)
    }

    public static func monitorTop(at x: Double, screens: [CGRect]) -> Double {
        guard let first = screens.first else { return 0 }
        return (screens.first(where: { x >= $0.minX && x < $0.maxX }) ?? first).minY
    }

    public static func arrange(sizes: [CGSize], area: CGRect) -> [CGPoint] {
        var result: [CGPoint] = []
        var x = area.minX
        var y = area.minY
        var rowHeight: Double = 0
        var overflow = 0

        for size in sizes {
            if x > area.minX && x + size.width > area.maxX {
                x = area.minX
                y += rowHeight + 8
                rowHeight = 0
            }
            if y + size.height > area.maxY {
                let offset = cascade(index: overflow)
                overflow += 1
                result.append(CGPoint(x: area.minX + offset.x, y: area.minY + offset.y))
                continue
            }
            result.append(CGPoint(x: x, y: y))
            x += size.width + 8
            rowHeight = max(rowHeight, size.height)
        }
        return result
    }

    // macOS AppKit(좌하단 원점)과 저장 규격(주 화면 좌상단 기준 top-down) 사이를 변환합니다.
    public static func topDownToAppKit(rect: CGRect, primaryHeight: Double) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    public static func appKitToTopDown(rect: CGRect, primaryHeight: Double) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
