// 메모의 머리말, 파일 이름과 8색 팔레트를 관리합니다.
import Foundation

public struct MemoColorStyle: Sendable {
    public let name: String
    public let bodyHex: String
    public let barHex: String
}

public struct Memo: Sendable {
    public var path: String = ""
    public var title: String = ""
    public var body: String = ""
    public var color: String = "yellow"
    public var pinned: String = "normal" // top, normal, desktop
    public var origin: String = ""
    public var x: Double = 100
    public var y: Double = 120
    public var width: Double = 320
    public var height: Double = 250
    public var folded: Bool = false
    public var hidden: Bool = false
    public var important: Bool = false
    public var locked: Bool = false
    public var autoName: Bool = false
    public var created: Date = Date()
    public var modified: Date = Date()
    public var extra: [(key: String, rawValue: String)] = []

    public init(
        path: String = "",
        title: String = "",
        body: String = "",
        color: String = "yellow",
        pinned: String = "normal",
        origin: String = "",
        x: Double = 100,
        y: Double = 120,
        width: Double = 320,
        height: Double = 250,
        folded: Bool = false,
        hidden: Bool = false,
        important: Bool = false,
        locked: Bool = false,
        autoName: Bool = false,
        created: Date = Date(),
        modified: Date = Date()
    ) {
        self.path = path
        self.title = title
        self.body = body
        self.color = color
        self.pinned = pinned
        self.origin = origin
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.folded = folded
        self.hidden = hidden
        self.important = important
        self.locked = locked
        self.autoName = autoName
        self.created = created
        self.modified = modified
    }

    public static let paletteOrder: [String] = [
        "yellow", "pink", "purple", "sky", "mint", "lime", "orange", "white"
    ]

    public static let palette: [String: MemoColorStyle] = [
        "yellow": MemoColorStyle(name: "노랑", bodyHex: "#FFF8DE", barHex: "#F7E6AB"),
        "pink": MemoColorStyle(name: "분홍", bodyHex: "#FFF0F5", barHex: "#F8D9E7"),
        "purple": MemoColorStyle(name: "보라", bodyHex: "#F5EFFF", barHex: "#E7DAF8"),
        "sky": MemoColorStyle(name: "하늘", bodyHex: "#EDF7FF", barHex: "#D5EBFC"),
        "mint": MemoColorStyle(name: "민트", bodyHex: "#EAF9F3", barHex: "#CFEFE3"),
        "lime": MemoColorStyle(name: "연두", bodyHex: "#F3F9E6", barHex: "#E1EEC3"),
        "orange": MemoColorStyle(name: "주황", bodyHex: "#FFF2E6", barHex: "#FADFC5"),
        "white": MemoColorStyle(name: "흰색", bodyHex: "#FFFFFF", barHex: "#F2F4F6")
    ]

    public var displayTitle: String {
        let candidates = [
            title,
            Memo.firstLine(body),
            URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
            "새 메모"
        ]
        for item in candidates {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return "새 메모"
    }

    public static func firstLine(_ body: String) -> String {
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
        return (normalized.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parse(path: String, text: String) -> Memo {
        var memo = Memo(path: path, body: text)
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return memo }

        let afterStart = normalized.index(normalized.startIndex, offsetBy: 4)
        var headerEnd: Range<String.Index>?
        if normalized[afterStart...].hasPrefix("---\n") {
            headerEnd = afterStart..<normalized.index(afterStart, offsetBy: 4)
        } else if normalized[afterStart...] == "---" {
            headerEnd = afterStart..<normalized.endIndex
        } else if let found = normalized.range(of: "\n---\n", range: afterStart..<normalized.endIndex) {
            headerEnd = found
        } else if normalized.hasSuffix("\n---"),
                  let found = normalized.range(of: "\n---", options: .backwards, range: afterStart..<normalized.endIndex),
                  found.upperBound == normalized.endIndex {
            headerEnd = found
        }

        guard let endRange = headerEnd else { return memo }
        let header = String(normalized[afterStart..<endRange.lowerBound])
        memo.body = String(normalized[endRange.upperBound...])

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFallback = ISO8601DateFormatter()
        isoFallback.formatOptions = [.withInternetDateTime]

        for line in header.components(separatedBy: "\n") {
            guard let colonIndex = line.firstIndex(of: ":"), colonIndex > line.startIndex else { continue }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces)
            let raw = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            let value = unquote(raw)

            switch key {
            case "title":
                memo.title = value
            case "color":
                memo.color = Memo.palette[value] != nil ? value : "yellow"
            case "x":
                if let n = Double(value), n.isFinite { memo.x = n }
            case "y":
                if let n = Double(value), n.isFinite { memo.y = n }
            case "width":
                if let n = Double(value), n.isFinite { memo.width = max(100, n) }
            case "height":
                if let n = Double(value), n.isFinite { memo.height = max(80, n) }
            case "folded":
                memo.folded = (value.lowercased() == "true")
            case "hidden":
                memo.hidden = (value.lowercased() == "true")
            case "important":
                memo.important = (value.lowercased() == "true")
            case "locked":
                memo.locked = (value.lowercased() == "true")
            case "autoName":
                memo.autoName = (value.lowercased() == "true")
            case "pinned":
                memo.pinned = (value == "top" || value == "desktop") ? value : "normal"
            case "origin":
                memo.origin = value
            case "created":
                if let d = isoFormatter.date(from: value) ?? isoFallback.date(from: value) {
                    memo.created = d
                }
            default:
                memo.extra.append((key: key, rawValue: raw))
            }
        }
        return memo
    }

    public func serialize() -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let createdStr = iso.string(from: created)

        var lines: [String] = [
            "---",
            "title: \(jsonQuote(title))",
            "color: \(color)",
            "x: \(formatNumber(x))",
            "y: \(formatNumber(y))",
            "width: \(formatNumber(width))",
            "height: \(formatNumber(height))",
            "folded: \(folded ? "true" : "false")",
            "pinned: \(pinned)",
            "hidden: \(hidden ? "true" : "false")",
            "important: \(important ? "true" : "false")",
            "created: \(createdStr)",
            "locked: \(locked ? "true" : "false")",
            "autoName: \(autoName ? "true" : "false")",
            "origin: \(jsonQuote(origin))"
        ]
        for pair in extra {
            lines.append("\(pair.key): \(pair.rawValue)")
        }
        lines.append("---")
        return lines.joined(separator: "\n") + "\n" + body
    }

    public func fileNameFor() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmm"
        let candidates = [title, Memo.firstLine(body), df.string(from: created)]
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\t")

        for raw in candidates {
            let cleaned = raw
                .components(separatedBy: invalid)
                .joined(separator: " ")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            if cleaned.isEmpty || cleaned.hasPrefix(".") { continue }
            let clipped = String(cleaned.prefix(48)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !clipped.isEmpty {
                return clipped + ".md"
            }
        }
        return df.string(from: created) + ".md"
    }

    public static func uniquePath(directory: String, fileName: String) -> String {
        let dirURL = URL(fileURLWithPath: directory, isDirectory: true)
        let baseURL = URL(fileURLWithPath: fileName)
        let stem = baseURL.deletingPathExtension().lastPathComponent
        let ext = baseURL.pathExtension.isEmpty ? "md" : baseURL.pathExtension
        let fm = FileManager.default

        var candidate = dirURL.appendingPathComponent("\(stem).\(ext)").path
        if !fm.fileExists(atPath: candidate) { return candidate }

        var index = 2
        while true {
            candidate = dirURL.appendingPathComponent("\(stem) (\(index)).\(ext)").path
            if !fm.fileExists(atPath: candidate) { return candidate }
            index += 1
        }
    }

    private static func unquote(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: #"(?:^|\s+)#.*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if stripped.count >= 2, stripped.hasPrefix("\""), stripped.hasSuffix("\""),
           let data = stripped.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(String.self, from: data) {
            return decoded
        }
        if stripped.count >= 2, stripped.hasPrefix("'"), stripped.hasSuffix("'") {
            let inner = stripped.dropFirst().dropLast()
            return inner.replacingOccurrences(of: "''", with: "'")
        }
        return stripped
    }

    private func jsonQuote(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    private func formatNumber(_ value: Double) -> String {
        if value.rounded() == value, value >= -1_000_000, value <= 1_000_000 {
            return String(Int(value))
        }
        return String(value)
    }
}
