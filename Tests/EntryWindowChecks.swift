import AppKit
import Carbon.HIToolbox

@main @MainActor
struct EntryWindowChecks {
    // Route a Carbon event only to this test application. No system key injection or screen capture.
    static func openEntry() async {
        var ref: EventRef?
        let status = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                                 GetCurrentEventTime(), 0, &ref)
        precondition(status == noErr)
        guard let event = ref else { fatalError("No Carbon event") }
        defer { ReleaseEvent(event) }
        var key = EventHotKeyID(signature: 0x444F5454, id: ShortcutAction.quickEntry.rawValue)
        precondition(SetEventParameter(event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &key) == noErr)
        precondition(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr)
        try? await Task.sleep(for: .milliseconds(450))
    }

    static func snap(_ window: NSWindow, _ name: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError() }
        view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath:"build/" + name + ".png"))
    }

    static func main() {
        let app = NSApplication.shared
        let controller = Controller()
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(650))
            let input = app.windows.compactMap { $0 as? QuickPanel }.first!
            let editor = input.firstResponder as! QuickEditor.Editor
            editor.insertText("保留这条草稿", replacementRange: NSRange(location:0,length:0))
            await openEntry()
            let quick = app.windows.compactMap { $0 as? QuickEntryWindow }.first!
            precondition(quick.isVisible && !input.isVisible)
            guard let title = quick.firstResponder as? NSTextView else { fatalError("No title focus") }
            title.insertText("实验室周会", replacementRange: NSRange(location:0,length:0))
            try? await Task.sleep(for:.milliseconds(180))
            precondition(quick.entry.item.title == "实验室周会")
            quick.entry.item.location = "研修间"
            let tomorrow = Calendar.current.date(byAdding:.day,value:1,to:Date())!
            quick.entry.item.chooseClock(Calendar.current.date(bySettingHour:14,minute:37,second:0,of:tomorrow)!)
            await openEntry()
            precondition(app.windows.filter { $0 is QuickEntryWindow && $0.isVisible }.count == 1)
            precondition(quick.entry.item.title == "实验室周会")
            snap(quick, "entry-form")
            // No EventKit request: the optional duration step comes before loading destinations.
            // The test shell may be in the background. Send the command directly
            // to the form's key-equivalent chain, not another application's window.
            let event = NSEvent.keyEvent(with:.keyDown, location:.zero, modifierFlags:.command,
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:quick.windowNumber,
                context:nil, characters:"\r", charactersIgnoringModifiers:"\r", isARepeat:false,keyCode:36)!
            precondition(quick.performKeyEquivalent(with: event))
            for _ in 0..<60 where quick.attachedSheet == nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
            precondition(quick.busy && quick.entry.batch?.needsDuration == true && quick.attachedSheet != nil)
            controller.trigger(.capture)
            controller.show()
            await openEntry()
            precondition(quick.busy && quick.isVisible && !input.isVisible)
            controller.closeCapture()
            precondition(quick.isVisible && !quick.entry.finish())
            for _ in 0..<60 where quick.busy { try? await Task.sleep(for: .milliseconds(50)) }
            precondition(!quick.busy && quick.entry.item.title == "实验室周会")
            // AppKit finishes its dismissal animation after detaching the sheet.
            try? await Task.sleep(for: .milliseconds(450))
            controller.show()
            try? await Task.sleep(for: .milliseconds(350))
            precondition(input.isVisible && !quick.isVisible && editor.string == "保留这条草稿")
            await openEntry()
            precondition(quick.isVisible && quick.entry.item.location == "研修间")
            quick.entry.item.chooseDelivery(.reminder)
            try? await Task.sleep(for: .milliseconds(250))
            snap(quick, "entry-reminder")
            quick.entry.item.chooseDelivery(.calendar)
            quick.entry.item.allDay = true
            try? await Task.sleep(for: .milliseconds(250))
            snap(quick, "entry-allday")
            controller.closeCapture()
            try? await Task.sleep(for: .milliseconds(350))
            precondition(!quick.isVisible && input.isVisible && editor.string == "保留这条草稿")
            input.close()
            await openEntry()
            let newWindow = app.windows.compactMap { $0 as? QuickEntryWindow }.first { $0.isVisible }!
            precondition(newWindow.entry.item.title.isEmpty && newWindow.entry.item.delivery == .both)
            newWindow.close()
            controller.show()
            try? await Task.sleep(for: .milliseconds(350))
            controller.configureAI()
            try? await Task.sleep(for: .milliseconds(600))
            guard let panel = app.windows.compactMap({ $0 as? QuickPanel }).first(where: { $0.isVisible }),
                  let settings = panel.attachedSheet, settings.isVisible else { fatalError("Missing AI settings") }
            snap(settings, "ai-settings")
            print("Cloud settings sheet presented")
            print("Quick entry Carbon event, focus, repeated invocation, switching and drafts passed")
            exit(0)
        }
        withExtendedLifetime(controller) { app.run() }
    }
}
