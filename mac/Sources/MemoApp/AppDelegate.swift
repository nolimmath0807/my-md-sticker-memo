// macOS 앱 수명 주기, 메뉴 막대 아이콘, 창 동기화 및 전체 명령을 연결합니다.
import AppKit
import MemoAppCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let commands: [(key: String, label: String)] = [
        ("new", "새 메모"),
        ("show", "모든 메모 보이기"),
        ("hide", "모든 메모 숨기기"),
        ("expand", "모두 펼치기"),
        ("fold", "모두 접기"),
        ("arrange", "모두 정렬"),
        ("sidebar", "사이드바 열기"),
        ("search", "메모 찾기")
    ]

    static let pinModes: [(mode: String, label: String)] = [
        ("top", "항상 위에"),
        ("normal", "보통"),
        ("desktop", "바탕화면에 고정")
    ]

    var config = AppSettings()
    var store: MemoStore!
    private var windows: [String: MemoPanelController] = [:] // key: lowercased path
    private var sidebar: SidebarPanelController?
    private var settingsController: SettingsWindowController?
    private var statusItem: NSStatusItem?
    private let hotkeys = HotkeyManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let root = AppSettings.defaultRoot()
        config = AppSettings.load(root: root)
        store = MemoStore(root: root)

        sidebar = SidebarPanelController(app: self)
        sidebar?.panel.orderFrontRegardless()

        store.onAdded = { [weak self] memo in self?.syncVisibility(memo) }
        store.onChanged = { [weak self] memo in self?.onChanged(memo) }
        store.onRemoved = { [weak self] memo in self?.closeMemo(path: memo.path) }
        store.onMoved = { [weak self] memo, oldPath in self?.onMoved(memo, oldPath: oldPath) }
        store.onRefreshed = { [weak self] in self?.sidebar?.refresh() }
        store.onFolderRenamed = { [weak self] old, next in self?.sidebar?.updateRenamedFolderOrder(old: old, next: next) }

        for memo in store.memos.values {
            syncVisibility(memo)
        }

        setupStatusItem()
        hotkeys.onPressed = { [weak self] command in self?.execute(command) }
        applySettings()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for controller in windows.values {
            controller.saveGeometryIfPending()
            controller.flush()
        }
        return .terminateNow
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            btn.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "메모앱")
            if btn.image == nil { btn.title = "📝" }
        }
        let menu = NSMenu()
        menu.addItem(BlockMenuItem(title: "새 메모") { [weak self] in self?.execute("new") })
        menu.addItem(BlockMenuItem(title: "사이드바 열기") { [weak self] in self?.execute("sidebar") })
        menu.addItem(BlockMenuItem(title: "메모 찾기") { [weak self] in self?.execute("search") })
        menu.addItem(.separator())
        menu.addItem(BlockMenuItem(title: "모든 메모 보이기") { [weak self] in self?.execute("show") })
        menu.addItem(BlockMenuItem(title: "모든 메모 숨기기") { [weak self] in self?.execute("hide") })
        menu.addItem(BlockMenuItem(title: "모두 펼치기") { [weak self] in self?.execute("expand") })
        menu.addItem(BlockMenuItem(title: "모두 접기") { [weak self] in self?.execute("fold") })
        menu.addItem(BlockMenuItem(title: "모두 정렬") { [weak self] in self?.execute("arrange") })
        menu.addItem(.separator())

        let pinAllMenu = NSMenu()
        for (mode, label) in Self.pinModes {
            pinAllMenu.addItem(BlockMenuItem(title: "모두 \(label)") { [weak self] in self?.pinAll(mode) })
        }
        let pinAllItem = NSMenuItem(title: "위치 일괄 변경", action: nil, keyEquivalent: "")
        pinAllItem.submenu = pinAllMenu
        menu.addItem(pinAllItem)

        menu.addItem(.separator())
        menu.addItem(BlockMenuItem(title: "설정…") { [weak self] in self?.openSettings() })
        menu.addItem(BlockMenuItem(title: "종료") { NSApp.terminate(nil) })
        item.menu = menu
        statusItem = item
    }

    @objc private func screensChanged() {
        for controller in windows.values {
            makeVisible(controller.memo, controller: controller)
        }
        sidebar?.position()
    }

    func primaryScreenHeight() -> Double {
        NSScreen.screens.first?.frame.height ?? 1080
    }

    func topDownScreens() -> [CGRect] {
        let primaryH = primaryScreenHeight()
        return NSScreen.screens.map { screen in
            Layout.appKitToTopDown(rect: screen.visibleFrame, primaryHeight: primaryH)
        }
    }

    private func onChanged(_ memo: Memo) {
        if let controller = windows[memo.path.lowercased()], controller.isEditing {
            controller.external(memo)
            return
        }
        syncVisibility(memo)
    }

    private func onMoved(_ memo: Memo, oldPath: String) {
        if let controller = windows.removeValue(forKey: oldPath.lowercased()) {
            windows[memo.path.lowercased()] = controller
            controller.refreshTitle()
        }
        syncVisibility(memo)
    }

    func syncVisibility(_ memo: Memo) {
        if memo.hidden || store.isTrash(memo) {
            closeMemo(path: memo.path)
            return
        }
        let key = memo.path.lowercased()
        if let existing = windows[key] {
            existing.external(memo)
            return
        }
        let controller = MemoPanelController(app: self, memo: memo)
        windows[key] = controller
        makeVisible(memo, controller: controller)
        controller.panel.orderFrontRegardless()
        sidebar?.raise()
    }

    private func makeVisible(_ memo: Memo, controller: MemoPanelController) {
        let screens = topDownScreens()
        let location = Layout.ensureVisible(
            title: CGRect(x: memo.x, y: memo.y, width: memo.width, height: 26),
            screens: screens
        )
        var updated = memo
        if !controller.hasOutsideChange &&
            (location.x != memo.x || location.y != memo.y) &&
            controller.flush() &&
            store.canWrite(memo) {
            updated.x = location.x
            updated.y = location.y
            store.save(&updated)
            controller.apply(updated)
            return
        }
        controller.refreshChrome()
    }

    private func closeMemo(path: String) {
        if let controller = windows.removeValue(forKey: path.lowercased()) {
            controller.panel.close()
        }
    }

    func newMemo(folder: String = "") {
        let point = Layout.cascade(index: windows.count)
        let area = topDownScreens().first ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var template = Memo()
        template.autoName = true
        template.x = area.minX + point.x
        template.y = area.minY + point.y
        let created = store.create(folder: folder, template: template)
        showMemo(created, focusEditor: true)
    }

    func showMemo(_ memo: Memo, focusEditor: Bool = false) {
        if memo.hidden {
            change(memo) { $0.hidden = false }
        }
        guard let controller = windows[memo.path.lowercased()] else { return }
        controller.bringForward()
        if focusEditor { controller.focusEditor() }
        sidebar?.raise()
    }

    func change(_ memo: Memo, _ mutate: (inout Memo) -> Void) {
        var current = store.memo(at: memo.path) ?? memo
        if let win = windows[current.path.lowercased()], !win.flush() { return }
        if !store.canWrite(current) { return }
        mutate(&current)
        store.save(&current)
        syncVisibility(current)
        windows[current.path.lowercased()]?.apply(current)
    }

    func hideMemo(_ memo: Memo) { change(memo) { $0.hidden = true } }
    func deleteMemo(_ memo: Memo) {
        var current = store.memo(at: memo.path) ?? memo
        if let win = windows[current.path.lowercased()], !win.flush() { return }
        if store.canWrite(current) { store.trash(&current) }
    }
    func renameMemo(_ memo: Memo, title: String) {
        var current = store.memo(at: memo.path) ?? memo
        if let win = windows[current.path.lowercased()], !win.flush() { return }
        if store.canWrite(current) { store.rename(&current, title: title) }
    }
    func moveMemo(_ memo: Memo, to folder: String) {
        var current = store.memo(at: memo.path) ?? memo
        if let win = windows[current.path.lowercased()], !win.flush() { return }
        if store.canWrite(current) { store.moveTo(&current, folder: folder) }
    }
    func openLocation(_ memo: Memo) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: memo.path)])
    }

    private func liveMemos() -> [Memo] {
        store.memos.values.filter { !store.isTrash($0) }
    }

    func showOnlyFolder(_ folder: String) {
        for memo in liveMemos() {
            let match = store.folderOf(memo).lowercased() == folder.lowercased()
            change(memo) { $0.hidden = !match }
        }
    }

    func hideFolder(_ folder: String) {
        for memo in liveMemos() where store.folderOf(memo).lowercased() == folder.lowercased() {
            hideMemo(memo)
        }
    }

    func pinAll(_ mode: String) {
        for memo in liveMemos() { change(memo) { $0.pinned = mode } }
    }

    func execute(_ command: String) {
        switch command {
        case "new":
            newMemo()
        case "show":
            for memo in liveMemos() where memo.hidden { change(memo) { $0.hidden = false } }
        case "hide":
            for memo in liveMemos() where !memo.hidden { hideMemo(memo) }
        case "expand", "fold":
            let fold = (command == "fold")
            for memo in liveMemos() where memo.folded != fold { change(memo) { $0.folded = fold } }
        case "arrange":
            let notes = liveMemos().filter { !$0.hidden }
            let area = topDownScreens().first ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let points = Layout.arrange(sizes: notes.map { CGSize(width: $0.width, height: $0.folded ? 26 : $0.height) }, area: area)
            for (memo, point) in zip(notes, points) {
                change(memo) { $0.x = point.x; $0.y = point.y }
            }
        case "sidebar":
            sidebar?.expand()
        case "search":
            sidebar?.expand(focusSearch: true)
        default:
            break
        }
    }

    func buildMoveMenu(for memos: [Memo], onMove: @escaping (String) -> Void) -> NSMenuItem {
        let menu = NSMenu()
        for folder in [""] + store.folders {
            let title = folder.isEmpty ? "메모 루트" : folder
            let item = BlockMenuItem(title: title) { onMove(folder) }
            item.isEnabled = memos.contains { store.folderOf($0).lowercased() != folder.lowercased() }
            menu.addItem(item)
        }
        let parent = NSMenuItem(title: "다른 폴더로 보내기", action: nil, keyEquivalent: "")
        parent.submenu = menu
        return parent
    }

    func openSettings() {
        if let existing = settingsController {
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = SettingsWindowController(app: self)
        controller.window?.delegate = self
        settingsController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applySettings() {
        config.applyAutostart()
        sidebar?.position()
        for controller in windows.values { controller.refreshChrome() }
        _ = hotkeys.apply(config.hotkeys)
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === settingsController?.window {
            settingsController = nil
        }
    }
}
