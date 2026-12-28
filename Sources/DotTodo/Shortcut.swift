import AppKit
import Carbon.HIToolbox

enum ShortcutAction: UInt32 {
    case capture = 1, quickEntry = 2

    var title: String { self == .capture ? "框选识别" : "快速填写" }
    var preference: String { self == .capture ? "regionShortcut" : "quickEntryShortcut" }
    var standard: CaptureShortcut {
        CaptureShortcut(code: kVK_ANSI_D, modifiers: self == .capture ? optionKey : optionKey | shiftKey)!
    }
}

struct CaptureShortcut: Equatable {
    static let keys: [(String, Int)] = {
        let letters = [kVK_ANSI_A,kVK_ANSI_B,kVK_ANSI_C,kVK_ANSI_D,kVK_ANSI_E,kVK_ANSI_F,
                       kVK_ANSI_G,kVK_ANSI_H,kVK_ANSI_I,kVK_ANSI_J,kVK_ANSI_K,kVK_ANSI_L,
                       kVK_ANSI_M,kVK_ANSI_N,kVK_ANSI_O,kVK_ANSI_P,kVK_ANSI_Q,kVK_ANSI_R,
                       kVK_ANSI_S,kVK_ANSI_T,kVK_ANSI_U,kVK_ANSI_V,kVK_ANSI_W,kVK_ANSI_X,
                       kVK_ANSI_Y,kVK_ANSI_Z]
        let digits = [kVK_ANSI_0,kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,
                      kVK_ANSI_5,kVK_ANSI_6,kVK_ANSI_7,kVK_ANSI_8,kVK_ANSI_9]
        let function = [kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,kVK_F11,kVK_F12]
        let names = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map(String.init) + (1...12).map { "F\($0)" }
        return Array(zip(names, letters + digits + function))
    }()
    static let flags = [("⌃", controlKey), ("⌥", optionKey), ("⇧", shiftKey), ("⌘", cmdKey)]
    let code: Int
    let modifiers: Int
    let label: String

    init?(code: Int, modifiers: Int) {
        guard let key = Self.keys.first(where: { $0.1 == code }),
              modifiers & (controlKey | optionKey | cmdKey) != 0,
              modifiers & ~(controlKey | optionKey | cmdKey | shiftKey) == 0 else { return nil }
        self.code = code
        self.modifiers = modifiers
        label = Self.flags.filter { modifiers & $0.1 != 0 }.map { $0.0 }.joined() + key.0
    }

    static func load(_ defaults: UserDefaults, for action: ShortcutAction = .capture) -> Self {
        guard let pair = defaults.array(forKey: action.preference) as? [Int], pair.count == 2,
              let value = Self(code: pair[0], modifiers: pair[1]) else { return action.standard }
        return value
    }
}

@MainActor
final class ShortcutRegistration {
    let action: ShortcutAction
    private let defaults: UserDefaults
    private var token: EventHotKeyRef?
    private(set) var current: CaptureShortcut
    var active: Bool { token != nil }
    init(action: ShortcutAction = .capture, defaults: UserDefaults = .standard) {
        self.action = action
        self.defaults = defaults
        current = CaptureShortcut.load(defaults, for: action)
    }

    @discardableResult
    func install(_ shortcut: CaptureShortcut, save: Bool = false) -> Bool {
        if active && shortcut == current { return true }
        var next: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.code), UInt32(shortcut.modifiers),
            EventHotKeyID(signature: 0x444F5454, id: action.rawValue), GetApplicationEventTarget(),
            UInt32(kEventHotKeyExclusive), &next)
        guard status == noErr, let next else { return false }
        if let token, UnregisterEventHotKey(token) != noErr {
            UnregisterEventHotKey(next)
            return false
        }
        token = next
        current = shortcut
        if save {
            defaults.set([shortcut.code, shortcut.modifiers], forKey: action.preference)
        }
        return true
    }

    func stop() {
        if let token { UnregisterEventHotKey(token) }
        token = nil
    }
}

@MainActor
enum ShortcutDialog {
    static func present(for registration: ShortcutRegistration) {
        let alert = NSAlert()
        let standard = registration.action.standard
        alert.messageText = registration.action.title + "快捷键"
        alert.informativeText = "选择至少一个 ⌃、⌥ 或 ⌘，可叠加 ⇧。"
        alert.icon = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "快捷键")
        let buttons = NSSegmentedControl(labels: CaptureShortcut.flags.map { $0.0 },
                                         trackingMode: .selectAny, target: nil, action: nil)
        buttons.font = .systemFont(ofSize: 17)
        for (index, name) in ["Control", "Option", "Shift", "Command"].enumerated() {
            buttons.setWidth(42, forSegment: index)
            buttons.setToolTip(name, forSegment: index)
        }
        let keys = NSPopUpButton()
        keys.addItems(withTitles: CaptureShortcut.keys.map { $0.0 })
        keys.setAccessibilityLabel("主键")
        let stack = NSStackView(views: [buttons, keys])
        stack.spacing = 6
        stack.frame.size = NSSize(width: max(300, stack.fittingSize.width), height: 36)
        alert.accessoryView = stack
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "恢复 " + standard.label)
        func select(_ shortcut: CaptureShortcut) {
            for (index, flag) in CaptureShortcut.flags.enumerated() {
                buttons.setSelected(shortcut.modifiers & flag.1 != 0, forSegment: index)
            }
            keys.selectItem(at: CaptureShortcut.keys.firstIndex { $0.1 == shortcut.code }!)
        }
        select(registration.current)
        alert.window.level = .modalPanel
        NSApp.activate()
        while true {
            switch alert.runModal() {
            case .alertThirdButtonReturn:
                select(standard)
                alert.informativeText = "点保存后恢复默认快捷键 " + standard.label + "。"
            case .alertFirstButtonReturn:
                var modifiers = 0
                for (index, flag) in CaptureShortcut.flags.enumerated() where buttons.isSelected(forSegment: index) {
                    modifiers |= flag.1
                }
                let code = CaptureShortcut.keys[keys.indexOfSelectedItem].1
                guard let shortcut = CaptureShortcut(code: code, modifiers: modifiers) else {
                    alert.informativeText = "请至少选择一个 ⌃、⌥ 或 ⌘。"
                    continue
                }
                if registration.install(shortcut, save: true) { return }
                alert.informativeText = "\(shortcut.label) 被占用或不可用，请换一个组合。"
            default: return
            }
        }
    }
}
