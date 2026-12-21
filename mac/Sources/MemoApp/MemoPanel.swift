// macOS 바탕화면에 띄우는 테두리 없는 마크다운 스티커 메모 창입니다.
import AppKit
import MemoAppCore

final class MemoPanelController: NSObject, NSWindowDelegate, NSTextViewDelegate, NSTextFieldDelegate {
    private unowned let app: AppDelegate
    private(set) var memo: Memo
    private var outside: Memo?
    private var updating = true
    private var dirty = false
    private var edgeTab = false
    private var lastInput = Date.distantPast
    private var textTimer: Timer?
    private var geometryTimer: Timer?

    let panel: MemoPanel
    private let rootView = NSView()
    private let barView = TitleBarView()
    private let newButton = NSButton()
    private let pinButton = NSButton()
    private let captionLabel = NSTextField(labelWithString: "")
    private let titleEditor = NSTextField()
    private let copyPathButton = NSButton()
    private let hideButton = NSButton()
    private let reloadButton = NSButton(title: "바깥에서 바뀜, 불러오기", target: nil, action: nil)
    private let scrollView = NSScrollView()
    private let editor = MemoTextView()

    var isEditing: Bool {
        dirty || Date().timeIntervalSince(lastInput) < 3.0
    }

    var hasOutsideChange: Bool { outside != nil }

    init(app: AppDelegate, memo: Memo) {
        self.app = app
        self.memo = memo
        self.panel = MemoPanel(
            contentRect: NSRect(x: memo.x, y: memo.y, width: memo.width, height: memo.height),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        setupWindow()
        setupViews()
        apply(memo)
    }

    deinit {
        textTimer?.invalidate()
        geometryTimer?.invalidate()
    }

    private func setupWindow() {
        panel.delegate = self
        panel.isOpaque = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.minSize = NSSize(width: 100, height: 80)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
    }

    private func setupViews() {
        rootView.wantsLayer = true
        rootView.layer?.cornerRadius = 8
        rootView.layer?.masksToBounds = true
        panel.contentView = rootView

        barView.wantsLayer = true
        barView.translatesAutoresizingMaskIntoConstraints = false
        barView.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.app.change(self.memo) { $0.folded.toggle() }
        }
        barView.onDragFinished = { [weak self] in
            self?.saveGeometry()
        }
        barView.canDrag = { [weak self] in
            !(self?.memo.locked ?? false)
        }
        barView.contextMenuProvider = { [weak self] in
            self?.buildMenu(editing: false)
        }

        configureBarButton(newButton, title: "+", toolTip: "새 메모", action: #selector(newMemoClicked))
        configureBarButton(pinButton, title: "📌", toolTip: "항상 위에 고정", action: #selector(pinClicked))
        configureBarButton(copyPathButton, title: "⧉", toolTip: "경로 복사", action: #selector(copyPathClicked))
        configureBarButton(hideButton, title: "×", toolTip: "숨기기", action: #selector(hideClicked))

        captionLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        captionLabel.lineBreakMode = .byTruncatingTail
        captionLabel.translatesAutoresizingMaskIntoConstraints = false

        titleEditor.font = .systemFont(ofSize: 12, weight: .semibold)
        titleEditor.isHidden = true
        titleEditor.delegate = self
        titleEditor.translatesAutoresizingMaskIntoConstraints = false

        reloadButton.target = self
        reloadButton.action = #selector(reloadClicked)
        reloadButton.bezelStyle = .rounded
        reloadButton.isHidden = true
        reloadButton.translatesAutoresizingMaskIntoConstraints = false

        editor.delegate = self
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 8, height: 10)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.onCheckboxOrLinkClick = { [weak self] index, isCmd in
            self?.handleEditorClick(at: index, isCmd: isCmd) ?? false
        }
        editor.contextMenuProvider = { [weak self] in
            self?.buildMenu(editing: true)
        }

        scrollView.documentView = editor
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        rootView.addSubview(barView)
        rootView.addSubview(reloadButton)
        rootView.addSubview(scrollView)

        [newButton, pinButton, captionLabel, titleEditor, copyPathButton, hideButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            barView.addSubview($0)
        }

        NSLayoutConstraint.activate([
            barView.topAnchor.constraint(equalTo: rootView.topAnchor),
            barView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            barView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            barView.heightAnchor.constraint(equalToConstant: 26),

            newButton.leadingAnchor.constraint(equalTo: barView.leadingAnchor, constant: 2),
            newButton.centerYAnchor.constraint(equalTo: barView.centerYAnchor),
            newButton.widthAnchor.constraint(equalToConstant: 24),

            pinButton.leadingAnchor.constraint(equalTo: newButton.trailingAnchor),
            pinButton.centerYAnchor.constraint(equalTo: barView.centerYAnchor),
            pinButton.widthAnchor.constraint(equalToConstant: 24),

            captionLabel.leadingAnchor.constraint(equalTo: pinButton.trailingAnchor, constant: 4),
            captionLabel.trailingAnchor.constraint(equalTo: copyPathButton.leadingAnchor, constant: -4),
            captionLabel.centerYAnchor.constraint(equalTo: barView.centerYAnchor),

            titleEditor.leadingAnchor.constraint(equalTo: captionLabel.leadingAnchor),
            titleEditor.trailingAnchor.constraint(equalTo: captionLabel.trailingAnchor),
            titleEditor.centerYAnchor.constraint(equalTo: barView.centerYAnchor),

            copyPathButton.trailingAnchor.constraint(equalTo: hideButton.leadingAnchor),
            copyPathButton.centerYAnchor.constraint(equalTo: barView.centerYAnchor),
            copyPathButton.widthAnchor.constraint(equalToConstant: 24),

            hideButton.trailingAnchor.constraint(equalTo: barView.trailingAnchor, constant: -2),
            hideButton.centerYAnchor.constraint(equalTo: barView.centerYAnchor),
            hideButton.widthAnchor.constraint(equalToConstant: 24),

            reloadButton.topAnchor.constraint(equalTo: barView.bottomAnchor, constant: 4),
            reloadButton.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 8),
            reloadButton.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -8),

            scrollView.topAnchor.constraint(equalTo: barView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])
    }

    private func configureBarButton(_ button: NSButton, title: String, toolTip: String, action: Selector) {
        button.title = title
        button.toolTip = toolTip
        button.isBordered = false
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.target = self
        button.action = action
    }

    func external(_ next: Memo) {
        if isEditing {
            outside = next
            refreshReload()
        } else {
            apply(next)
        }
    }

    func apply(_ next: Memo) {
        updating = true
        memo = next
        outside = nil
        dirty = false
        textTimer?.invalidate()
        geometryTimer?.invalidate()
        if editor.string != next.body {
            editor.string = next.body
        }
        refreshChrome()
        updating = false
    }

    func refreshChrome() {
        let previous = updating
        updating = true
        defer { updating = previous }

        let screens = app.topDownScreens()
        let primaryHeight = app.primaryScreenHeight()
        let point = Layout.ensureVisible(
            title: CGRect(x: memo.x, y: memo.y, width: memo.width, height: 26),
            screens: screens
        )
        let monitorTop = Layout.monitorTop(at: point.x, screens: screens)
        edgeTab = memo.folded && abs(point.y - monitorTop) <= 10

        let targetW = edgeTab ? min(memo.width, 190) : memo.width
        let targetH = memo.folded ? 26.0 : max(80.0, memo.height)
        let targetY = edgeTab ? monitorTop : point.y
        panel.minSize = NSSize(width: 100, height: memo.folded ? 26 : 80)

        let appKitRect = Layout.topDownToAppKit(
            rect: CGRect(x: point.x, y: targetY, width: targetW, height: targetH),
            primaryHeight: primaryHeight
        )
        panel.setFrame(appKitRect, display: true)

        let resizable = !memo.locked && !memo.folded && !edgeTab
        if resizable {
            panel.styleMask.insert(.resizable)
        } else {
            panel.styleMask.remove(.resizable)
        }

        scrollView.isHidden = memo.folded
        newButton.isHidden = edgeTab
        copyPathButton.isHidden = edgeTab
        hideButton.isHidden = edgeTab

        let colors = Memo.palette[memo.color] ?? Memo.palette["yellow"]!
        rootView.layer?.backgroundColor = NSColor(hex: colors.bodyHex).cgColor
        barView.layer?.backgroundColor = NSColor(hex: colors.barHex).cgColor
        editor.font = NSFont(name: app.config.font, size: 14) ?? .systemFont(ofSize: 14)

        refreshPin()
        refreshTitle()
        refreshReload()
    }

    private func refreshPin() {
        switch memo.pinned {
        case "top":
            panel.level = .floating
            pinButton.contentTintColor = .systemBlue
        case "desktop":
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            pinButton.contentTintColor = .secondaryLabelColor
        default:
            panel.level = .normal
            pinButton.contentTintColor = .secondaryLabelColor
        }
    }

    func refreshTitle() {
        let title = memo.displayTitle
        panel.title = title
        captionLabel.stringValue = edgeTab ? "<<\(title)>>" : (memo.important ? "★ \(title)" : title)
    }

    private func refreshReload() {
        reloadButton.isHidden = !(outside != nil && !memo.folded)
    }

    func bringForward() {
        panel.orderFrontRegardless()
        if memo.pinned == "top" {
            panel.level = .floating
        }
    }

    func focusEditor() {
        if !memo.folded {
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(editor)
        }
    }

    func textDidChange(_ notification: Notification) {
        if updating { return }
        memo.body = editor.string
        dirty = true
        lastInput = Date()
        refreshTitle()
        textTimer?.invalidate()
        textTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            _ = self?.flush()
        }
    }

    @discardableResult
    func flush() -> Bool {
        textTimer?.invalidate()
        if outside != nil { return false }
        if !dirty { return true }
        if !app.store.canWrite(memo) { return false }
        app.store.save(&memo)
        dirty = false
        return true
    }

    func saveGeometryIfPending() {
        if geometryTimer?.isValid == true {
            saveGeometry()
        }
    }

    func saveGeometry() {
        geometryTimer?.invalidate()
        if updating || outside != nil || !app.store.canWrite(memo) { return }
        let topDown = Layout.appKitToTopDown(rect: panel.frame, primaryHeight: app.primaryScreenHeight())
        let w = memo.folded ? memo.width : max(100, topDown.width)
        let h = memo.folded ? memo.height : max(80, topDown.height)
        if abs(memo.x - topDown.minX) < 0.5 &&
            abs(memo.y - topDown.minY) < 0.5 &&
            abs(memo.width - w) < 0.5 &&
            abs(memo.height - h) < 0.5 {
            return
        }
        memo.x = topDown.minX
        memo.y = topDown.minY
        if !memo.folded {
            memo.width = w
            memo.height = h
        }
        if memo.folded && abs(topDown.minY - Layout.monitorTop(at: topDown.minX, screens: app.topDownScreens())) <= 10 {
            memo.y = Layout.monitorTop(at: topDown.minX, screens: app.topDownScreens())
            refreshChrome()
        }
        if dirty {
            _ = flush()
        } else {
            app.store.save(&memo)
        }
    }

    func windowDidMove(_ notification: Notification) { scheduleGeometry() }
    func windowDidResize(_ notification: Notification) { scheduleGeometry() }

    private func scheduleGeometry() {
        if updating { return }
        geometryTimer?.invalidate()
        geometryTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            self?.saveGeometry()
        }
    }

    private func handleEditorClick(at charIndex: Int, isCmd: Bool) -> Bool {
        let text = editor.string as NSString
        let fullRange = NSRange(location: 0, length: text.length)
        if let boxRegex = try? NSRegularExpression(pattern: #"(?m)^\s*- (\[[ xX]\])"#) {
            for match in boxRegex.matches(in: editor.string, range: fullRange) {
                let boxRange = match.range(at: 1)
                if NSLocationInRange(charIndex, boxRange) {
                    let current = text.substring(with: boxRange)
                    let replacement = (current == "[ ]") ? "[x]" : "[ ]"
                    if editor.shouldChangeText(in: boxRange, replacementString: replacement) {
                        editor.replaceCharacters(in: boxRange, with: replacement)
                        editor.didChangeText()
                    }
                    return true
                }
            }
        }

        guard isCmd else { return false }
        if let urlRegex = try? NSRegularExpression(pattern: #"\[[^\]\r\n]+\]\((https?://[^\s)]+)\)|(https?://[^\s<>\])]+)"#, options: .caseInsensitive) {
            for match in urlRegex.matches(in: editor.string, range: fullRange) {
                if NSLocationInRange(charIndex, match.range) {
                    let r1 = match.range(at: 1)
                    let r2 = match.range(at: 2)
                    let rawURL = r1.location != NSNotFound ? text.substring(with: r1) : text.substring(with: r2)
                    if let url = URL(string: rawURL) {
                        NSWorkspace.shared.open(url)
                        return true
                    }
                }
            }
        }
        return false
    }

    private func buildMenu(editing: Bool) -> NSMenu {
        let menu = NSMenu()
        if editing {
            menu.addItem(withTitle: "잘라내기", action: #selector(NSText.cut(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "")
            menu.addItem(.separator())
        }
        menu.addItem(makeItem("새 메모") { [weak self] in
            guard let self else { return }
            self.app.newMemo(folder: self.app.store.folderOf(self.memo))
        })
        menu.addItem(makeItem("제목 입력") { [weak self] in
            self?.beginTitleEdit()
        })

        let colorMenu = NSMenu()
        for key in Memo.paletteOrder {
            let style = Memo.palette[key]!
            let item = makeItem(style.name) { [weak self] in
                guard let self else { return }
                self.app.change(self.memo) { $0.color = key }
            }
            item.state = memo.color == key ? .on : .off
            colorMenu.addItem(item)
        }
        let colorParent = NSMenuItem(title: "색상 변경", action: nil, keyEquivalent: "")
        colorParent.submenu = colorMenu
        menu.addItem(colorParent)

        menu.addItem(makeItem(memo.folded ? "펼치기" : "접기") { [weak self] in
            guard let self else { return }
            self.app.change(self.memo) { $0.folded.toggle() }
        })
        menu.addItem(makeItem(memo.important ? "중요 표시 해제" : "중요 표시") { [weak self] in
            guard let self else { return }
            self.app.change(self.memo) { $0.important.toggle() }
        })

        let pinMenu = NSMenu()
        for (mode, label) in AppDelegate.pinModes {
            let item = makeItem(label) { [weak self] in
                guard let self else { return }
                self.app.change(self.memo) { $0.pinned = mode }
            }
            item.state = memo.pinned == mode ? .on : .off
            pinMenu.addItem(item)
        }
        let pinParent = NSMenuItem(title: "위치", action: nil, keyEquivalent: "")
        pinParent.submenu = pinMenu
        menu.addItem(pinParent)

        menu.addItem(makeItem(memo.locked ? "좌표 고정 해제" : "좌표 고정") { [weak self] in
            guard let self else { return }
            self.app.change(self.memo) { $0.locked.toggle() }
        })
        menu.addItem(app.buildMoveMenu(for: [memo]) { [weak self] folder in
            guard let self else { return }
            self.app.moveMemo(self.memo, to: folder)
        })
        menu.addItem(makeItem("파일 위치 열기") { [weak self] in
            guard let self else { return }
            self.app.openLocation(self.memo)
        })
        menu.addItem(makeItem("경로 복사") { [weak self] in
            self?.copyPathClicked()
        })
        menu.addItem(makeItem("숨기기") { [weak self] in
            guard let self else { return }
            self.app.hideMemo(self.memo)
        })
        menu.addItem(makeItem("삭제") { [weak self] in
            guard let self else { return }
            self.app.deleteMemo(self.memo)
        })
        return menu
    }

    private func makeItem(_ title: String, handler: @escaping () -> Void) -> NSMenuItem {
        let item = BlockMenuItem(title: title, handler: handler)
        return item
    }

    private func beginTitleEdit() {
        captionLabel.isHidden = true
        titleEditor.stringValue = memo.title
        titleEditor.isHidden = false
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(titleEditor)
        titleEditor.selectText(nil)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !titleEditor.isHidden else { return }
        let nextTitle = titleEditor.stringValue
        titleEditor.isHidden = true
        captionLabel.isHidden = false
        app.renameMemo(memo, title: nextTitle)
    }

    @objc private func newMemoClicked() { app.newMemo(folder: app.store.folderOf(memo)) }
    @objc private func pinClicked() { app.change(memo) { $0.pinned = $0.pinned == "top" ? "normal" : "top" } }
    @objc private func hideClicked() { app.hideMemo(memo) }
    @objc private func copyPathClicked() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(memo.path, forType: .string)
    }
    @objc private func reloadClicked() {
        guard let next = outside else { return }
        lastInput = .distantPast
        apply(next)
        app.syncVisibility(next)
    }
}

final class MemoPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class TitleBarView: NSView {
    var onDoubleClick: (() -> Void)?
    var onDragFinished: (() -> Void)?
    var canDrag: (() -> Bool)?
    var contextMenuProvider: (() -> NSMenu?)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        guard canDrag?() ?? true, let win = window else { return }
        win.performDrag(with: event)
        onDragFinished?()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?()
    }
}

final class MemoTextView: NSTextView {
    var onCheckboxOrLinkClick: ((Int, Bool) -> Bool)?
    var contextMenuProvider: (() -> NSMenu?)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        let isCmd = event.modifierFlags.contains(.command)
        if let handler = onCheckboxOrLinkClick, handler(index, isCmd) {
            return
        }
        super.mouseDown(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        let before = ns.substring(to: sel.location)
        let lineStart = (before as NSString).range(of: "\n", options: .backwards).location
        let start = lineStart == NSNotFound ? 0 : lineStart + 1
        let currentLine = String(before[before.index(before.startIndex, offsetBy: start)...])
        if let regex = try? NSRegularExpression(pattern: #"^(\s*- )(?:\[[ xX]\] )?"#),
           let match = regex.firstMatch(in: currentLine, range: NSRange(location: 0, length: (currentLine as NSString).length)) {
            let prefix = (currentLine as NSString).substring(with: match.range(at: 1))
            let hasCheckbox = match.range.length > (prefix as NSString).length
            let insertion = "\n" + (hasCheckbox ? prefix + "[ ] " : prefix)
            insertText(insertion, replacementRange: sel)
            return
        }
        super.insertNewline(sender)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?()
    }
}

final class BlockMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        self.target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { handler() }
}

extension NSColor {
    convenience init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
