import AppKit
import Carbon.HIToolbox

@main
struct ShortcutChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "DotTodoShortcutTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(CaptureShortcut.load(defaults).label == "⌥D")
        precondition(CaptureShortcut(code: kVK_ANSI_D, modifiers: shiftKey) == nil)
        precondition(CaptureShortcut(code: kVK_ANSI_D, modifiers: 0) == nil)
        precondition(CaptureShortcut(code: -1, modifiers: optionKey) == nil)
        defaults.set([999, 0], forKey: ShortcutAction.capture.preference)
        precondition(CaptureShortcut.load(defaults) == ShortcutAction.capture.standard)
        let all = controlKey | optionKey | shiftKey | cmdKey
        let first = CaptureShortcut(code: kVK_ANSI_J, modifiers: all)!
        let second = CaptureShortcut(code: kVK_ANSI_K, modifiers: all)!
        let manager = ShortcutRegistration(defaults: defaults)
        precondition(ShortcutAction.capture.rawValue != ShortcutAction.quickEntry.rawValue)
        let blocker = ShortcutRegistration(action: .quickEntry, defaults: defaults)
        precondition(blocker.current.label == "⌥⇧D")
        defer { manager.stop(); blocker.stop() }
        precondition(manager.install(first, save: true))
        precondition(manager.install(first, save: true))
        precondition(blocker.install(second, save: true))
        precondition(!manager.install(second, save: true))
        precondition(manager.active && manager.current == first && CaptureShortcut.load(defaults) == first)
        precondition(CaptureShortcut.load(defaults, for: .quickEntry) == second)
        precondition(!blocker.install(first, save: true))
        precondition(blocker.current == second)
        blocker.stop()
        precondition(manager.install(second, save: true))
        precondition(blocker.install(first, save: true))
        precondition(CaptureShortcut.load(defaults, for: .quickEntry) == first)
        precondition(CaptureShortcut.load(defaults, for: .capture) == second)
        manager.stop()
        let reopened = ShortcutRegistration(defaults: defaults)
        precondition(reopened.current == second && reopened.install(reopened.current))
        reopened.stop()
        print("Shortcut defaults, conflict rollback, reassignment and persistence passed")
    }
}
