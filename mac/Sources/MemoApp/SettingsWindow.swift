// 메모 저장 폴더, 로그인 자동 실행 및 단축키 설정 창을 제공합니다.
import AppKit
import MemoAppCore
import ServiceManagement

final class SettingsWindowController: NSWindowController {
    private unowned let app: AppDelegate
    private let rootField = NSTextField()
    private let fontField = NSTextField()
    private let autostartCheck = NSButton(checkboxWithTitle: "macOS 로그인 때 자동으로 시작", target: nil, action: nil)
    private let autoHideCheck = NSButton(checkboxWithTitle: "바깥을 누르면 사이드바 자동 숨기기", target: nil, action: nil)
    private var hotkeyFields: [String: NSTextField] = [:]

    init(app: AppDelegate) {
        self.app = app
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "메모앱 설정"
        window.center()
        super.init(window: window)
        buildUI()
        loadValues()
    }

    required init?(coder: NSCoder) { nil }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -18)
        ])

        let rootLabel = NSTextField(labelWithString: "메모 저장 폴더")
        rootLabel.font = .boldSystemFont(ofSize: 13)
        stack.addArrangedSubview(rootLabel)

        let rootRow = NSStackView()
        rootRow.orientation = .horizontal
        rootRow.spacing = 8
        rootField.isEditable = false
        rootField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let chooseBtn = NSButton(title: "폴더 선택…", target: self, action: #selector(pickFolder))
        rootRow.addArrangedSubview(rootField)
        rootRow.addArrangedSubview(chooseBtn)
        stack.addArrangedSubview(rootRow)
        rootRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let fontRow = NSStackView()
        fontRow.orientation = .horizontal
        fontRow.spacing = 8
        fontRow.addArrangedSubview(NSTextField(labelWithString: "기본 글꼴"))
        fontRow.addArrangedSubview(fontField)
        stack.addArrangedSubview(fontRow)
        fontRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        stack.addArrangedSubview(autostartCheck)
        stack.addArrangedSubview(autoHideCheck)

        let hkTitle = NSTextField(labelWithString: "전역 단축키 (예: Option+F1, Cmd+Shift+M)")
        hkTitle.font = .boldSystemFont(ofSize: 13)
        stack.addArrangedSubview(hkTitle)

        let grid = NSGridView()
        grid.rowSpacing = 6
        grid.columnSpacing = 10
        for (key, label) in AppDelegate.commands {
            let field = NSTextField()
            field.placeholderString = "비워두면 사용 안 함"
            hotkeyFields[key] = field
            grid.addRow(with: [NSTextField(labelWithString: label), field])
        }
        stack.addArrangedSubview(grid)
        grid.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        let saveBtn = NSButton(title: "저장", target: self, action: #selector(saveAndClose))
        saveBtn.keyEquivalent = "\r"
        let cancelBtn = NSButton(title: "취소", target: self, action: #selector(cancel))
        btnRow.addArrangedSubview(NSView())
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(saveBtn)
        stack.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func loadValues() {
        rootField.stringValue = app.config.root
        fontField.stringValue = app.config.font
        autostartCheck.state = app.config.autostart ? .on : .off
        autoHideCheck.state = app.config.autoHide ? .on : .off
        for (key, field) in hotkeyFields {
            field.stringValue = app.config.hotkeys[key] ?? ""
        }
    }

    @objc private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: rootField.stringValue)
        if panel.runModal() == .OK, let url = panel.url {
            rootField.stringValue = url.path
        }
    }

    @objc private func saveAndClose() {
        let nextRoot = rootField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let rootChanged = nextRoot != app.config.root
        app.config.font = fontField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if app.config.font.isEmpty { app.config.font = "Apple SD Gothic Neo" }
        app.config.autostart = (autostartCheck.state == .on)
        app.config.autoHide = (autoHideCheck.state == .on)
        for (key, field) in hotkeyFields {
            app.config.hotkeys[key] = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        app.config.save()
        if rootChanged {
            AppSettings.setRoot(nextRoot)
            let alert = NSAlert()
            alert.messageText = "저장 폴더가 변경되었습니다."
            alert.informativeText = "새 저장 폴더를 적용하려면 메모앱을 다시 실행해 주세요."
            alert.runModal()
        }
        app.applySettings()
        close()
    }

    @objc private func cancel() {
        close()
    }
}
