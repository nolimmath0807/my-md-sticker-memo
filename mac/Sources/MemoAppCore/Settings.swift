// 메모 설정(.설정.json)과 macOS 로그인 자동 실행을 관리합니다.
import Foundation
import ServiceManagement

public struct AppSettings: Codable {
    public var root: String = ""
    public var folderOrder: [String] = []
    public var side: String = "right"
    public var sidebarWidth: Double = 340
    public var handleTop: Double = 0.5
    public var autoHide: Bool = true
    public var font: String = "Apple SD Gothic Neo"
    public var autostart: Bool = true
    public var hotkeys: [String: String] = ["new": "Option+F1"]

    enum CodingKeys: String, CodingKey {
        case root = "Root"
        case folderOrder = "FolderOrder"
        case side = "Side"
        case sidebarWidth = "SidebarWidth"
        case handleTop = "HandleTop"
        case autoHide = "AutoHide"
        case font = "Font"
        case autostart = "Autostart"
        case hotkeys = "Hotkeys"
    }

    public init() {}

    public static var pointerURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("MemoApp", isDirectory: true).appendingPathComponent("root.txt")
    }

    public static func defaultRoot() -> String {
        if let saved = try? String(contentsOf: pointerURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            return saved
        }
        // Google Drive 마운트 경로에 '메모' 폴더가 있으면 우선 사용합니다.
        let cloudStorage = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/CloudStorage", isDirectory: true)
        if let entries = try? FileManager.default.contentsOfDirectory(at: cloudStorage, includingPropertiesForKeys: nil) {
            for entry in entries where entry.lastPathComponent.hasPrefix("GoogleDrive-") {
                let candidate = entry.appendingPathComponent("내 드라이브/메모", isDirectory: true)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate.path
                }
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/메모", isDirectory: true).path
    }

    public static func setRoot(_ root: String) {
        let dir = pointerURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? root.write(to: pointerURL, atomically: true, encoding: .utf8)
    }

    public static func load(root: String) -> AppSettings {
        let path = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(".설정.json")
        var settings = AppSettings()
        if let data = try? Data(contentsOf: path),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        }
        settings.root = root
        return settings
    }

    public mutating func save() {
        let fm = FileManager.default
        var seen = Set<String>()
        folderOrder = folderOrder.filter { folder in
            guard !folder.isEmpty, !folder.hasPrefix("/") else { return false }
            let segments = folder.split(separator: "/").map(String.init)
            guard segments.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return false }
            let full = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(folder).path
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { return false }
            let key = folder.lowercased()
            if seen.contains(key) { return false }
            seen.insert(key)
            return true
        }

        let path = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(".설정.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: path, options: .atomic)
        }
    }

    public func applyAutostart() {
        if #available(macOS 13.0, *) {
            do {
                if autostart {
                    if SMAppService.mainApp.status != .enabled {
                        try SMAppService.mainApp.register()
                    }
                } else if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // swift run으로 직접 실행한 비상주 바이너리는 번들 식별자가 없어 무시합니다.
            }
        }
    }
}
