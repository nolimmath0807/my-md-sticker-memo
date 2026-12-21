// 화면 가장자리 손잡이에서 펼쳐지는 사이드바(검색·폴더·휴지통·일괄 처리)입니다.
import AppKit
import MemoAppCore

final class SidebarPanelController: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static let allTab = "*"
    private unowned let app: AppDelegate
    let panel: MemoPanel

    private let rootView = NSView()
    private let handleButton = NSButton()
    private let bodyView = NSView()
    private let pinButton = NSButton()
    private let newButton = NSButton()
    private let addFolderButton = NSButton()
    private let settingsButton = NSButton()
    private let searchField = NSSearchField()
    private let batchBar = NSStackView()
    private let batchCountLabel = NSTextField(labelWithString: "")
    private let folderScroll = NSScrollView()
    private let folderStack = NSStackView()
    private let listScroll = NSScrollView()
    private let tableView = NSTableView()

    private var expanded = false
    private var selectedFolder = allTab
    private var displayedMemos: [Memo] = []
    private var promptOpen = false

    init(app: AppDelegate) {
        self.app = app
        self.panel = MemoPanel(
            contentRect: NSRect(x: 0, y: 0, width: 18, height: 84),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        setupWindow()
        setupViews()
        position()
    }

    private func setupWindow() {
        panel.delegate = self
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func windowDidResignKey(_ notification: Notification) {
        if app.config.autoHide && !promptOpen && expanded {
            collapse()
        }
    }

    private func setupViews() {
        rootView.wantsLayer = true
        panel.contentView = rootView

        handleButton.title = "◀"
        handleButton.isBordered = false
        handleButton.wantsLayer = true
        handleButton.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.95).cgColor
        handleButton.layer?.cornerRadius = 8
        handleButton.target = self
        handleButton.action = #selector(toggleFromHandle)
        handleButton.translatesAutoresizingMaskIntoConstraints = false

        bodyView.wantsLayer = true
        bodyView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        bodyView.layer?.cornerRadius = 10
        bodyView.isHidden = true
        bodyView.translatesAutoresizingMaskIntoConstraints = false

        rootView.addSubview(handleButton)
        rootView.addSubview(bodyView)

        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.spacing = 6
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        pinButton.title = "고정"
        pinButton.bezelStyle = .rounded
        pinButton.target = self
        pinButton.action = #selector(toggleAutoHide)

        newButton.title = "+ 새 메모"
        newButton.bezelStyle = .rounded
        newButton.target = self
        newButton.action = #selector(newMemoClicked)

        addFolderButton.title = "폴더+"
        addFolderButton.bezelStyle = .rounded
        addFolderButton.target = self
        addFolderButton.action = #selector(addRootFolder)

        settingsButton.title = "설정"
        settingsButton.bezelStyle = .rounded
        settingsButton.target = self
        settingsButton.action = #selector(openSettings)

        toolbar.addArrangedSubview(pinButton)
        toolbar.addArrangedSubview(newButton)
        toolbar.addArrangedSubview(addFolderButton)
        toolbar.addArrangedSubview(NSView())
        toolbar.addArrangedSubview(settingsButton)

        searchField.placeholderString = "제목 또는 본문 검색"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        batchBar.orientation = .horizontal
        batchBar.spacing = 6
        batchBar.isHidden = true
        batchBar.translatesAutoresizingMaskIntoConstraints = false
        let clearSelBtn = NSButton(title: "선택 해제", target: self, action: #selector(clearSelection))
        clearSelBtn.bezelStyle = .rounded
        batchBar.addArrangedSubview(batchCountLabel)
        batchBar.addArrangedSubview(NSView())
        batchBar.addArrangedSubview(clearSelBtn)

        folderStack.orientation = .vertical
        folderStack.alignment = .leading
        folderStack.spacing = 4
        folderStack.translatesAutoresizingMaskIntoConstraints = false

        folderScroll.documentView = folderStack
        folderScroll.hasVerticalScroller = true
        folderScroll.drawsBackground = false
        folderScroll.borderType = .noBorder
        folderScroll.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MemoColumn"))
        column.width = 220
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.allowsMultipleSelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.rowHeight = 28
        tableView.menu = NSMenu()
        tableView.menu?.delegate = self

        listScroll.documentView = tableView
        listScroll.hasVerticalScroller = true
        listScroll.borderType = .noBorder
        listScroll.translatesAutoresizingMaskIntoConstraints = false

        bodyView.addSubview(toolbar)
        bodyView.addSubview(searchField)
        bodyView.addSubview(batchBar)
        bodyView.addSubview(folderScroll)
        bodyView.addSubview(listScroll)

        NSLayoutConstraint.activate([
            handleButton.centerYAnchor.constraint(equalTo: rootView.centerYAnchor),
            handleButton.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            handleButton.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            handleButton.heightAnchor.constraint(equalToConstant: 84),

            bodyView.topAnchor.constraint(equalTo: rootView.topAnchor),
            bodyView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            bodyView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

            toolbar.topAnchor.constraint(equalTo: bodyView.topAnchor, constant: 10),
            toolbar.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor, constant: 10),
            toolbar.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -10),

            searchField.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 8),
            searchField.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -10),

            batchBar.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            batchBar.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor, constant: 10),
            batchBar.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -10),

            folderScroll.topAnchor.constraint(equalTo: batchBar.bottomAnchor, constant: 8),
            folderScroll.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor, constant: 8),
            folderScroll.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor, constant: -10),
            folderScroll.widthAnchor.constraint(equalToConstant: 106),

            listScroll.topAnchor.constraint(equalTo: batchBar.bottomAnchor, constant: 8),
            listScroll.leadingAnchor.constraint(equalTo: folderScroll.trailingAnchor, constant: 6),
            listScroll.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -8),
            listScroll.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor, constant: -10)
        ])
    }

    func position() {
        guard let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let leftSide = (app.config.side == "left")
        let width = expanded ? min(max(280, app.config.sidebarWidth), min(900, area.width * 0.6)) : 18
        let height = expanded ? area.height : min(84, area.height)
        let x = leftSide ? area.minX : area.maxX - width
        let y = expanded ? area.minY : min(max(area.minY + area.height * (1.0 - app.config.handleTop) - height / 2, area.minY), area.maxY - height)

        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        handleButton.title = leftSide ? "▶" : "◀"
        pinButton.title = app.config.autoHide ? "고정" : "고정 해제"
    }

    func expand(folder: String? = nil, focusSearch: Bool = false) {
        if let folder { selectedFolder = folder }
        expanded = true
        handleButton.isHidden = true
        bodyView.isHidden = false
        position()
        refresh()
        panel.makeKeyAndOrderFront(nil)
        if focusSearch {
            panel.makeFirstResponder(searchField)
        }
    }

    func collapse() {
        expanded = false
        bodyView.isHidden = true
        handleButton.isHidden = false
        position()
    }

    func raise() {
        if !promptOpen {
            panel.orderFrontRegardless()
        }
    }

    func refresh() {
        if !expanded { return }
        rebuildFolderTabs()
        rebuildRows()
    }

    private func orderedFolders() -> [String] {
        let existing = app.store.folders
        let lookup = Dictionary(uniqueKeysWithValues: existing.map { ($0.lowercased(), $0) })
        var ordered: [String] = []
        var seen = Set<String>()
        for entry in app.config.folderOrder {
            if let matched = lookup[entry.lowercased()], !seen.contains(matched.lowercased()) {
                ordered.append(matched)
                seen.insert(matched.lowercased())
            }
        }
        for folder in existing where !seen.contains(folder.lowercased()) {
            ordered.append(folder)
        }
        return ordered
    }

    private func rebuildFolderTabs() {
        folderStack.arrangedSubviews.forEach {
            folderStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let folders = orderedFolders()
        if selectedFolder != Self.allTab && selectedFolder != MemoStore.trashFolder &&
            !folders.contains(where: { $0.lowercased() == selectedFolder.lowercased() }) {
            selectedFolder = Self.allTab
        }

        addFolderTab(key: Self.allTab, label: "전체")
        for folder in folders {
            addFolderTab(key: folder, label: folder)
        }
        let addBtn = NSButton(title: "+ 새 폴더", target: self, action: #selector(addRootFolder))
        addBtn.bezelStyle = .recessed
        folderStack.addArrangedSubview(addBtn)
        addFolderTab(key: MemoStore.trashFolder, label: "휴지통")
    }

    private func addFolderTab(key: String, label: String) {
        let btn = BlockButton(title: label) { [weak self] in
            self?.selectedFolder = key
            self?.refresh()
        }
        btn.bezelStyle = .recessed
        btn.contentTintColor = (selectedFolder.lowercased() == key.lowercased()) ? .systemBlue : .labelColor
        btn.toolTip = label
        if key != MemoStore.trashFolder {
            let menu = NSMenu()
            let parent = (key == Self.allTab) ? "" : key
            menu.addItem(BlockMenuItem(title: "새 메모") { [weak self] in self?.app.newMemo(folder: parent) })
            menu.addItem(BlockMenuItem(title: "폴더 추가") { [weak self] in self?.promptNewFolder(parent: "") })
            if key != Self.allTab {
                menu.addItem(BlockMenuItem(title: "하위 폴더 추가") { [weak self] in self?.promptNewFolder(parent: parent) })
                menu.addItem(BlockMenuItem(title: "폴더 이름 바꾸기") { [weak self] in self?.promptRenameFolder(folder: key) })
                menu.addItem(BlockMenuItem(title: "이 폴더 메모만 보기") { [weak self] in self?.app.showOnlyFolder(key) })
                menu.addItem(BlockMenuItem(title: "이 폴더 메모 모두 숨기기") { [weak self] in self?.app.hideFolder(key) })
                menu.addItem(BlockMenuItem(title: "폴더 삭제") { [weak self] in self?.app.store.deleteFolder(key); self?.refresh() })
            }
            btn.menu = menu
        }
        folderStack.addArrangedSubview(btn)
    }

    private func rebuildRows() {
        let isTrash = (selectedFolder == MemoStore.trashFolder)
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        displayedMemos = app.store.memos.values
            .filter { memo in
                let inTrash = app.store.isTrash(memo)
                guard inTrash == isTrash else { return false }
                if !isTrash && selectedFolder != Self.allTab {
                    guard app.store.folderOf(memo).lowercased() == selectedFolder.lowercased() else { return false }
                }
                if !query.isEmpty {
                    return memo.displayTitle.localizedCaseInsensitiveContains(query) ||
                        memo.body.localizedCaseInsensitiveContains(query)
                }
                return true
            }
            .sorted { a, b in
                if a.important != b.important { return a.important && !b.important }
                return a.modified > b.modified
            }

        tableView.reloadData()
        updateBatchBar()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { displayedMemos.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let memo = displayedMemos[row]
        let cell = NSTableCellView()
        let dot = NSTextField(labelWithString: "●")
        dot.textColor = NSColor(hex: (Memo.palette[memo.color] ?? Memo.palette["yellow"]!).barHex)
        dot.font = .systemFont(ofSize: 11)

        let title = NSTextField(labelWithString: (memo.important ? "★ " : "") + memo.displayTitle)
        title.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: 12)
        title.alphaValue = (memo.hidden && selectedFolder != MemoStore.trashFolder) ? 0.45 : 1.0

        let stack = NSStackView(views: [dot, title])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateBatchBar()
    }

    private func updateBatchBar() {
        let count = tableView.selectedRowIndexes.count
        batchBar.isHidden = count < 2
        if count >= 2 {
            batchCountLabel.stringValue = "\(count)개 선택됨"
        }
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < displayedMemos.count else { return }
        if selectedFolder == MemoStore.trashFolder { return }
        app.showMemo(displayedMemos[row], focusEditor: false)
    }

    func controlTextDidChange(_ obj: Notification) {
        rebuildRows()
    }

    func updateRenamedFolderOrder(old: String, next: String) {
        for i in app.config.folderOrder.indices {
            if app.config.folderOrder[i].lowercased() == old.lowercased() {
                app.config.folderOrder[i] = next
            }
        }
        app.config.save()
    }

    @objc private func toggleFromHandle() { expand() }
    @objc private func toggleAutoHide() {
        app.config.autoHide.toggle()
        app.config.save()
        position()
    }
    @objc private func newMemoClicked() {
        let target = (selectedFolder == Self.allTab || selectedFolder == MemoStore.trashFolder) ? "" : selectedFolder
        app.newMemo(folder: target)
    }
    @objc private func addRootFolder() { promptNewFolder(parent: "") }
    @objc private func openSettings() { app.openSettings() }
    @objc private func clearSelection() { tableView.deselectAll(nil); updateBatchBar() }

    private func promptNewFolder(parent: String) {
        promptOpen = true
        defer { promptOpen = false }
        let alert = NSAlert()
        alert.messageText = parent.isEmpty ? "새 폴더 이름" : "'\(parent)' 하위 폴더 이름"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = input
        alert.addButton(withTitle: "만들기")
        alert.addButton(withTitle: "취소")
        if alert.runModal() == .alertFirstButtonReturn {
            do {
                let created = try app.store.createFolder(parent: parent, name: input.stringValue)
                app.config.folderOrder.append(created)
                app.config.save()
                selectedFolder = created
                refresh()
            } catch {
                let errAlert = NSAlert(error: error)
                errAlert.runModal()
            }
        }
    }

    private func promptRenameFolder(folder: String) {
        promptOpen = true
        defer { promptOpen = false }
        let alert = NSAlert()
        alert.messageText = "폴더 이름 바꾸기"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        input.stringValue = (folder as NSString).lastPathComponent
        alert.accessoryView = input
        alert.addButton(withTitle: "변경")
        alert.addButton(withTitle: "취소")
        if alert.runModal() == .alertFirstButtonReturn {
            do {
                let next = try app.store.renameFolder(folder: folder, newName: input.stringValue)
                selectedFolder = next
                refresh()
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}

extension SidebarPanelController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = tableView.clickedRow
        guard clicked >= 0, clicked < displayedMemos.count else { return }
        var targets: [Memo] = []
        if tableView.selectedRowIndexes.contains(clicked) {
            targets = tableView.selectedRowIndexes.compactMap { $0 < displayedMemos.count ? displayedMemos[$0] : nil }
        } else {
            targets = [displayedMemos[clicked]]
        }
        let isTrash = (selectedFolder == MemoStore.trashFolder)
        if isTrash {
            menu.addItem(BlockMenuItem(title: "되살리기") { [weak self] in
                for var m in targets { self?.app.store.restore(&m) }
                self?.refresh()
            })
            menu.addItem(BlockMenuItem(title: "완전 삭제") { [weak self] in
                for m in targets { self?.app.store.purge(m) }
                self?.refresh()
            })
            return
        }

        menu.addItem(BlockMenuItem(title: "보기") { [weak self] in
            for m in targets { self?.app.showMemo(m, focusEditor: false) }
        })
        menu.addItem(BlockMenuItem(title: "숨기기") { [weak self] in
            for m in targets { self?.app.hideMemo(m) }
        })
        menu.addItem(BlockMenuItem(title: "중요 표시 토글") { [weak self] in
            for m in targets { self?.app.change(m) { $0.important.toggle() } }
        })
        menu.addItem(app.buildMoveMenu(for: targets) { [weak self] folder in
            for m in targets { self?.app.moveMemo(m, to: folder) }
        })
        menu.addItem(BlockMenuItem(title: "삭제") { [weak self] in
            for m in targets { self?.app.deleteMemo(m) }
        })
    }
}

final class BlockButton: NSButton {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(clicked)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func clicked() { handler() }
}
