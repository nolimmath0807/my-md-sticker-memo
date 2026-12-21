// 메모 파일을 저장하고 바깥에서 바뀐 내용을 감지합니다.
import Foundation

public final class MemoStore {
    public static let trashFolder = ".휴지통"
    public let root: String
    public private(set) var memos: [String: Memo] = [:] // key: lowercased path
    private var observed: [String: String] = [:]        // key: lowercased path
    private var watchSources: [DispatchSourceFileSystemObject] = []
    private var pollTimer: Timer?
    private var debounceTimer: Timer?

    public var onAdded: ((Memo) -> Void)?
    public var onChanged: ((Memo) -> Void)?
    public var onRemoved: ((Memo) -> Void)?
    public var onMoved: ((Memo, String) -> Void)?
    public var onRefreshed: (() -> Void)?
    public var onFolderRenamed: ((String, String) -> Void)?

    public init(root: String, startWatching: Bool = true) {
        self.root = URL(fileURLWithPath: root).standardizedFileURL.path
        try? FileManager.default.createDirectory(atPath: self.root, withIntermediateDirectories: true)
        reconcile()
        if startWatching {
            setupWatchers()
            pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                self?.reconcile()
            }
        }
    }

    deinit {
        pollTimer?.invalidate()
        debounceTimer?.invalidate()
        stopWatchers()
    }

    public func isTrash(_ memo: Memo) -> Bool {
        let rel = relative(memo.path)
        return rel.lowercased().hasPrefix((Self.trashFolder + "/").lowercased())
    }

    public func relative(_ path: String) -> String {
        let stdRoot = root.hasSuffix("/") ? root : root + "/"
        let stdPath = URL(fileURLWithPath: path).standardizedFileURL.path
        if stdPath.lowercased().hasPrefix(stdRoot.lowercased()) {
            return String(stdPath.dropFirst(stdRoot.count))
        }
        return stdPath
    }

    public func folderOf(_ memo: Memo) -> String {
        let rel = relative(memo.path)
        let dir = (rel as NSString).deletingLastPathComponent
        return dir == "." ? "" : dir
    }

    public var folders: [String] {
        directories(at: root, includeTrash: false).map { relative($0) }.sorted()
    }

    public func memo(at path: String) -> Memo? {
        memos[path.lowercased()]
    }

    public func reconcile() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root) else { return }

        var scanDirs = [root] + directories(at: root, includeTrash: true)
        scanDirs = Array(Set(scanDirs))

        var foundPaths: [String: String] = [:] // lower -> original
        for dir in scanDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in items where name.lowercased().hasSuffix(".md") {
                let full = (dir as NSString).appendingPathComponent(name)
                if track(full) {
                    foundPaths[full.lowercased()] = full
                }
            }
        }

        var changed = false
        for key in Array(memos.keys) where foundPaths[key] == nil {
            if refresh(path: memos[key]?.path ?? key) { changed = true }
        }
        for (_, fullPath) in foundPaths {
            if refresh(path: fullPath) { changed = true }
        }
        if changed {
            onRefreshed?()
        }
    }

    @discardableResult
    private func refresh(path: String) -> Bool {
        let key = path.lowercased()
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else {
            observed.removeValue(forKey: key)
            if let removed = memos.removeValue(forKey: key) {
                onRemoved?(removed)
                return true
            }
            return false
        }

        guard let raw = readText(path: path) else { return false }
        if observed[key] == raw { return false }

        observed[key] = raw
        var memo = Memo.parse(path: path, text: raw)
        if let attrs = try? fm.attributesOfItem(atPath: path),
           let modDate = attrs[.modificationDate] as? Date {
            memo.modified = modDate
        }
        let existed = memos[key] != nil
        memos[key] = memo
        if existed {
            onChanged?(memo)
        } else {
            onAdded?(memo)
        }
        return true
    }

    public func create(folder: String, template: Memo = Memo()) -> Memo {
        var memo = template
        let targetDir = folder.isEmpty ? root : (root as NSString).appendingPathComponent(folder)
        try? FileManager.default.createDirectory(atPath: targetDir, withIntermediateDirectories: true)
        memo.path = Memo.uniquePath(directory: targetDir, fileName: memo.fileNameFor())
        save(&memo)
        onAdded?(memo)
        return memo
    }

    public func canWrite(_ memo: Memo) -> Bool {
        let key = memo.path.lowercased()
        guard FileManager.default.fileExists(atPath: memo.path),
              let last = observed[key] else { return false }
        if readText(path: memo.path) == last { return true }
        _ = refresh(path: memo.path)
        return false
    }

    public func save(_ memo: inout Memo) {
        if memo.autoName && (!memo.title.trimmingCharacters(in: .whitespaces).isEmpty || !Memo.firstLine(memo.body).isEmpty) {
            memo.autoName = false
            let dir = (memo.path as NSString).deletingLastPathComponent
            let targetName = memo.fileNameFor()
            if (memo.path as NSString).lastPathComponent.lowercased() != targetName.lowercased() {
                let next = Memo.uniquePath(directory: dir, fileName: targetName)
                moveFile(&memo, to: next)
            }
        }

        let raw = memo.serialize()
        let key = memo.path.lowercased()
        if observed[key] == raw {
            memos[key] = memo
            return
        }

        let dir = (memo.path as NSString).deletingLastPathComponent
        let tempPath = (dir as NSString).appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try raw.write(toFile: tempPath, atomically: false, encoding: .utf8)
            _ = try? FileManager.default.replaceItemAt(URL(fileURLWithPath: memo.path), withItemAt: URL(fileURLWithPath: tempPath))
            if FileManager.default.fileExists(atPath: tempPath) {
                try? FileManager.default.removeItem(atPath: memo.path)
                try FileManager.default.moveItem(atPath: tempPath, toPath: memo.path)
            }
        } catch {
            try? FileManager.default.removeItem(atPath: tempPath)
        }

        observed[key] = raw
        if let attrs = try? FileManager.default.attributesOfItem(atPath: memo.path),
           let mod = attrs[.modificationDate] as? Date {
            memo.modified = mod
        }
        memos[key] = memo
        onRefreshed?()
    }

    public func rename(_ memo: inout Memo, title: String) {
        memo.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        memo.autoName = false
        let dir = (memo.path as NSString).deletingLastPathComponent
        let nextName = memo.fileNameFor()
        if (memo.path as NSString).lastPathComponent.lowercased() != nextName.lowercased() {
            moveFile(&memo, to: Memo.uniquePath(directory: dir, fileName: nextName))
        }
        save(&memo)
    }

    public func moveTo(_ memo: inout Memo, folder: String) {
        if folderOf(memo).lowercased() == folder.lowercased() { return }
        let destDir = folder.isEmpty ? root : (root as NSString).appendingPathComponent(folder)
        try? FileManager.default.createDirectory(atPath: destDir, withIntermediateDirectories: true)
        let next = Memo.uniquePath(directory: destDir, fileName: (memo.path as NSString).lastPathComponent)
        moveFile(&memo, to: next)
        save(&memo)
    }

    public func trash(_ memo: inout Memo) {
        memo.origin = relative(memo.path)
        moveTo(&memo, folder: Self.trashFolder)
    }

    public func restore(_ memo: inout Memo) {
        let origin = memo.origin
        var folder = (origin as NSString).deletingLastPathComponent
        if folder == "." || folder.hasPrefix("/") || folder.split(separator: "/").contains(where: { $0.hasPrefix(".") }) {
            folder = ""
        }
        memo.origin = ""
        let destDir = folder.isEmpty ? root : (root as NSString).appendingPathComponent(folder)
        try? FileManager.default.createDirectory(atPath: destDir, withIntermediateDirectories: true)
        var fileName = (origin as NSString).lastPathComponent
        if fileName.isEmpty || !fileName.lowercased().hasSuffix(".md") || fileName.hasPrefix(".") {
            fileName = (memo.path as NSString).lastPathComponent
        }
        moveFile(&memo, to: Memo.uniquePath(directory: destDir, fileName: fileName))
        save(&memo)
    }

    public func purge(_ memo: Memo) {
        try? FileManager.default.removeItem(atPath: memo.path)
        _ = refresh(path: memo.path)
        onRefreshed?()
    }

    public func createFolder(parent: String, name: String) throws -> String {
        let clean = try sanitizeFolderName(name)
        let rel = parent.isEmpty ? clean : "\(parent)/\(clean)"
        let full = (root as NSString).appendingPathComponent(rel)
        if FileManager.default.fileExists(atPath: full) {
            throw NSError(domain: "MemoApp", code: 1, userInfo: [NSLocalizedDescriptionKey: "같은 이름의 폴더가 이미 있습니다."])
        }
        try FileManager.default.createDirectory(atPath: full, withIntermediateDirectories: true)
        onRefreshed?()
        return rel
    }

    public func renameFolder(folder: String, newName: String) throws -> String {
        let clean = try sanitizeFolderName(newName)
        let parent = (folder as NSString).deletingLastPathComponent
        let nextRel = (parent.isEmpty || parent == ".") ? clean : "\(parent)/\(clean)"
        if nextRel.lowercased() == folder.lowercased() { return folder }
        let oldFull = (root as NSString).appendingPathComponent(folder)
        let nextFull = (root as NSString).appendingPathComponent(nextRel)
        if FileManager.default.fileExists(atPath: nextFull) {
            throw NSError(domain: "MemoApp", code: 2, userInfo: [NSLocalizedDescriptionKey: "같은 이름의 폴더가 이미 있습니다."])
        }
        try FileManager.default.moveItem(atPath: oldFull, toPath: nextFull)
        reconcile()
        onFolderRenamed?(folder, nextRel)
        return nextRel
    }

    public func deleteFolder(_ folder: String) {
        let full = (root as NSString).appendingPathComponent(folder)
        let prefix = folder.lowercased() + "/"
        for var memo in memos.values where !isTrash(memo) {
            let f = folderOf(memo).lowercased()
            if f == folder.lowercased() || f.hasPrefix(prefix) {
                trash(&memo)
            }
        }
        removeEmptyDirectories(at: full)
        reconcile()
        onRefreshed?()
    }

    private func sanitizeFolderName(_ name: String) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean.hasPrefix(".") || clean.contains("/") || clean.contains(":") {
            throw NSError(domain: "MemoApp", code: 3, userInfo: [NSLocalizedDescriptionKey: "폴더 이름을 확인해 주세요."])
        }
        return clean
    }

    private func removeEmptyDirectories(at path: String) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(atPath: path) else { return }
        for child in children {
            let childPath = (path as NSString).appendingPathComponent(child)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: childPath, isDirectory: &isDir), isDir.boolValue {
                removeEmptyDirectories(at: childPath)
            }
        }
        if let after = try? fm.contentsOfDirectory(atPath: path), after.isEmpty {
            try? fm.removeItem(atPath: path)
        }
    }

    private func moveFile(_ memo: inout Memo, to next: String) {
        let old = memo.path
        let oldKey = old.lowercased()
        let nextKey = next.lowercased()
        if FileManager.default.fileExists(atPath: old) {
            try? FileManager.default.moveItem(atPath: old, toPath: next)
        }
        memos.removeValue(forKey: oldKey)
        if let raw = observed.removeValue(forKey: oldKey) {
            observed[nextKey] = raw
        }
        memo.path = next
        memos[nextKey] = memo
        onMoved?(memo, old)
    }

    private func track(_ path: String) -> Bool {
        var rel = relative(path)
        guard path.lowercased().hasSuffix(".md") else { return false }
        let trashPrefix = Self.trashFolder + "/"
        if rel.lowercased().hasPrefix(trashPrefix.lowercased()) {
            rel = String(rel.dropFirst(trashPrefix.count))
        }
        return rel.split(separator: "/").allSatisfy { !$0.hasPrefix(".") }
    }

    private func directories(at path: String, includeTrash: Bool) -> [String] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: path) else { return [] }
        var result: [String] = []
        for name in items {
            if name.hasPrefix(".") && !(includeTrash && name == Self.trashFolder) { continue }
            let full = (path as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue {
                result.append(full)
                result.append(contentsOf: directories(at: full, includeTrash: false))
            }
        }
        return result
    }

    private func readText(path: String) -> String? {
        try? String(contentsOfFile: path, encoding: .utf8)
    }

    private func setupWatchers() {
        stopWatchers()
        let dirs = [root] + directories(at: root, includeTrash: true)
        for dir in dirs {
            let fd = open(dir, O_EVTONLY)
            if fd < 0 { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in
                self?.scheduleReconcile()
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            watchSources.append(source)
        }
    }

    private func stopWatchers() {
        for source in watchSources { source.cancel() }
        watchSources.removeAll()
    }

    private func scheduleReconcile() {
        debounceTimer?.invalidate()
        debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            self?.reconcile()
        }
    }
}
