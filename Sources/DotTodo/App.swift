import SwiftUI
import Carbon.HIToolbox

#if !ENTRY_CHECKS
@main
struct DotTodo {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Controller()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

#endif

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var status: NSStatusItem!
    private let shortcut = ShortcutRegistration()
    private let entryShortcut = ShortcutRegistration(action: .quickEntry)
    private var entryItem: NSMenuItem!
    private var entryWindow: QuickEntryWindow?
    private var restorePanel = false
    private var setupItem: NSMenuItem!
    private var backupItem: NSMenuItem!
    private var resetCaptureItem: NSMenuItem!
    private var captureItem: NSMenuItem!
    private var configuring = false
    private var handler: EventHandlerRef?
    private var window: NSWindow?
    private var picker: RegionCapture?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
                nil, &key) == noErr, key.signature == 0x444F5454, let action = ShortcutAction(rawValue: key.id)
            else { return OSStatus(eventNotHandledErr) }
            Task { @MainActor in (NSApp.delegate as? Controller)?.trigger(action) }
            return noErr
        }, 1, &type, nil, &handler)
        if result == noErr {
            shortcut.install(shortcut.current)
            entryShortcut.install(entryShortcut.current)
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Dot todo")
        status.button?.toolTip = "Dot todo"
        let menu = NSMenu()
        menu.addItem(withTitle: "Dot todo " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""), action: nil, keyEquivalent: "")
        captureItem = menu.addItem(withTitle: "", action: #selector(selectRegion), keyEquivalent: "")
        captureItem.target = self
        backupItem = menu.addItem(withTitle:"备用框选（需录屏权限）", action:#selector(backupRegion), keyEquivalent:"")
        backupItem.target = self
        entryItem = menu.addItem(withTitle: "", action: #selector(quickEntry), keyEquivalent: "")
        entryItem.target = self
        refreshShortcut()
        let settings = menu.addItem(withTitle: "自定义快捷键", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for action in [ShortcutAction.capture, .quickEntry] {
            let option = choices.addItem(withTitle: action.title + "…", action: #selector(configureShortcut(_:)), keyEquivalent: "")
            option.tag = Int(action.rawValue)
            option.target = self
            if handler == nil { option.action = nil }
        }
        settings.submenu = choices
        let mode = menu.addItem(withTitle:"框选方式", action:nil, keyEquivalent:"")
        let modes = NSMenu()
        setupItem = modes.addItem(withTitle:"", action:#selector(setupRegion), keyEquivalent:"")
        setupItem.target = self
        resetCaptureItem = modes.addItem(withTitle:"恢复系统录屏框选", action:#selector(resetRegion), keyEquivalent:"")
        resetCaptureItem.target = self
        mode.submenu = modes
        updateCaptureMenu()
        menu.addItem(withTitle: "AI 识别设置…", action: #selector(configureAI), keyEquivalent: "").target = self
        menu.addItem(withTitle: "显示输入框",
                     action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Dot todo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        status.menu = menu
        let main = NSMenu()
        let edit = NSMenu(title: "编辑")
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        for (title, action, key) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a"),("撤销","undo:","z")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        edit.addItem(.separator())
        edit.addItem(withTitle: "关闭窗口", action: #selector(closeCapture), keyEquivalent: "w").target = self
        NSApp.mainMenu = main
        show()
        if CommandLine.arguments.contains("--configure-ai") {
            DispatchQueue.main.async { [weak self] in self?.configureAI() }
        }
    }

    private func refreshShortcut() {
        let title = shortcut.active ? shortcut.current.label : "\(shortcut.current.label) 不可用"
        draft?.shortcutLabel = title
        captureItem.title = "框选识别      " + title
        entryItem.title = "快速填写      " + entryShortcut.current.label + (entryShortcut.active ? "" : " 不可用")
    }

    func trigger(_ action: ShortcutAction) {
        switch action {
        case .capture: selectRegion()
        case .quickEntry: quickEntry()
        }
    }

    @objc func quickEntry() {
        guard !configuring, picker == nil, window?.attachedSheet == nil, draft?.canImport != false else { return }
        if entryWindow == nil {
            entryWindow = QuickEntryWindow()
            entryWindow?.delegate = self
        }
        if window?.isVisible == true {
            restorePanel = true
            window?.orderOut(nil)
        }
        entryWindow?.present()
    }

    @objc private func configureShortcut(_ sender: NSMenuItem) {
        guard !configuring, picker == nil, window?.attachedSheet == nil, entryWindow?.busy != true else { return }
        configuring = true
        defer { configuring = false }
        ShortcutDialog.present(for: sender.tag == Int(ShortcutAction.quickEntry.rawValue) ? entryShortcut : shortcut)
        refreshShortcut()
    }

    @objc func configureAI() {
        guard !configuring, picker == nil, entryWindow?.busy != true, window?.attachedSheet == nil,
              draft?.canImport != false else { return }
        show()
        draft?.aiSettings = true
    }

    private func updateCaptureMenu() {
        let bound = RegionCapture.shortcutID != nil
        backupItem.isHidden = !bound
        resetCaptureItem.isHidden = !bound
        setupItem.title = bound ? "重新测试并绑定快捷指令…" : "测试并绑定快捷指令…"
    }

    @objc private func resetRegion() {
        guard !configuring, picker == nil else { return }
        UserDefaults.standard.removeObject(forKey:RegionCapture.preference)
        updateCaptureMenu()
    }

    @objc private func setupRegion() {
        guard !configuring, picker == nil, window?.attachedSheet == nil,
              entryWindow?.busy != true, draft?.canImport != false else { return }
        configuring = true
        Task { @MainActor in
            defer { configuring = false; picker = nil }
            let alert = NSAlert()
            alert.messageText = "测试「Dot todo 框选」"
            alert.informativeText = "请确认这是你创建的指令，且仅包含「截屏 → 交互 → 自定义」。测试时请拖选一小块区域。Dot todo 不会上传测试图片，通过后可绑定到 " + shortcut.current.label + "。"
            alert.addButton(withTitle:"开始测试")
            alert.addButton(withTitle:"取消")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let result = NSAlert()
            do {
                let id = try await Task.detached { try CaptureShortcutSetup.discover() }.value
                let selection = RegionCapture(shortcutID:id)
                picker = selection
                let data: Data? = try await withCheckedThrowingContinuation { continuation in
                    do {
                        try selection.start { continuation.resume(with:$0) }
                    } catch { continuation.resume(throwing:error) }
                }
                try await Task.detached { try CaptureShortcutSetup.validate(data) }.value
                let confirm = NSAlert()
                confirm.messageText = "刚才是否只框选了指定区域？"
                confirm.informativeText = "收到了可读取的图片。如果没有手动拖选，或截取了整个窗口，请取消并检查指令。绑定后，正常框选的图片将发送给配置的 AI 服务。"
                confirm.addButton(withTitle:"取消")
                confirm.addButton(withTitle:"确认绑定")
                NSApp.activate()
                guard confirm.runModal() == .alertSecondButtonReturn else { return }
                UserDefaults.standard.set(id.uuidString,forKey:RegionCapture.preference)
                updateCaptureMenu()
                result.messageText = "已绑定 " + shortcut.current.label
                result.informativeText = "可在菜单栏「框选方式」中恢复原设置。"
            } catch {
                result.messageText = "框选方式保持不变"
                result.informativeText = error is RegionCapture.Failure ? "快捷指令执行失败，请在系统「快捷指令」中单独运行检查。" : error.localizedDescription
            }
            NSApp.activate()
            result.runModal()
        }
    }

    @objc func selectRegion() { startRegion(using: RegionCapture.shortcutID) }
    @objc private func backupRegion() { startRegion(using: nil) }

    private func startRegion(using shortcutID: UUID?) {
        guard !configuring, picker == nil, entryWindow?.busy != true else { return }
        guard window?.attachedSheet == nil, draft?.canImport != false else {
            NSApp.activate()
            window?.makeKeyAndOrderFront(nil)
            return
        }
        guard shortcutID != nil || CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            show()
            draft?.imageError = "请在「系统设置 → 隐私与安全性 → 录屏与系统录音」允许 Dot todo 后重新打开。若已开启仍提示，移除旧的 Dot todo 条目，再添加当前版本。"
            return
        }
        let restoreEntry = entryWindow?.isVisible == true
        entryWindow?.orderOut(nil)
        let selection = RegionCapture(shortcutID: shortcutID)
        picker = selection
        let restore = window?.isVisible == true
        let wasKey = window?.isKeyWindow == true
        window?.orderOut(nil)
        do {
            try selection.start { [weak self] result in
                guard let self, self.picker === selection else { return }
                self.picker = nil
                switch result {
                case .success(.none):
                    if restoreEntry { self.entryWindow?.present() } else if restore {
                        if wasKey { self.window?.makeKeyAndOrderFront(nil) }
                        else { self.window?.orderFrontRegardless() }
                    }
                case .success(.some(let bytes)):
                    self.show()
                    self.draft?.scan(.data(bytes), parseSelection: true)
                case .failure(RegionCapture.Failure.shortcutFailed):
                    self.show()
                    self.draft?.imageError = "无法运行「Dot todo 框选」。请在快捷指令中检查该指令，或在菜单栏选「备用框选」。"
                case .failure:
                    self.show()
                    self.draft?.imageError = "未能读取框选区域，请缩小范围再试。"
                }
            }
        } catch {
            picker = nil
            show()
            draft?.imageError = "无法启动系统框选，请改用 ⇧⌘4 截图后拖入浮窗。"
        }
    }

    @objc func closeCapture() {
        if let entryWindow, entryWindow.isVisible {
            if !entryWindow.busy { entryWindow.close() }
            return
        }
        guard picker == nil, window?.attachedSheet == nil, draft?.saving != true else { return }
        window?.close()
    }
    @objc func show() {
        guard !configuring, picker == nil, entryWindow?.busy != true else { return }
        entryWindow?.orderOut(nil)
        restorePanel = false
        if window == nil {
            let model = Draft()
            draft = model
            refreshShortcut()
            let panel = QuickPanel(draft: model)
            panel.delegate = self
            window = panel
        } else if window?.attachedSheet == nil {
            draft?.revealInput = UUID()
        }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            window?.orderFrontRegardless()
        } else {
            NSApp.activate()
            window?.makeKeyAndOrderFront(nil)
        }
    }
    private var draft: Draft?
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender === entryWindow ? entryWindow?.busy != true : draft?.saving != true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard draft?.saving != true, entryWindow?.entry.saving != true else { return .terminateCancel }
        entryShortcut.stop()
        shortcut.stop()
        picker?.cancel()
        picker = nil
        return .terminateNow
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === entryWindow {
            entryWindow = nil
            if restorePanel { window?.makeKeyAndOrderFront(nil) }
            restorePanel = false
        } else if closing === window {
            draft?.cancelScan()
            window = nil
            draft = nil
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
}
