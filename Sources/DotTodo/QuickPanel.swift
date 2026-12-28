import SwiftUI

final class QuickPanel: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(draft: Draft) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 620, height: 72),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        title = "Dot todo"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        let content = DropHost(rootView: Capture(model: draft) { [weak self] in self?.close() })
        content.sizingOptions = []
        contentView = content
        content.registerForDraggedTypes(PanelDrop.types)
        draft.resize = { [weak self] height in
            guard let self, self.frame.height != height else { return }
            var next = self.frame
            next.origin.y = next.maxY - height
            next.size.height = height
            if let bounds = self.screen?.visibleFrame {
                next.origin.y = max(bounds.minY, min(next.minY, bounds.maxY - height))
            }
            self.setFrame(next, display: true)
            self.invalidateShadow()
        }
        center()
    }
}

// Both the margins and the native text editor use the same drop destination.
private final class DropHost: NSHostingView<Capture> {
    private var model: Draft { rootView.model }

    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingSource == nil && sender.draggingSourceOperationMask.contains(.copy)
            && window?.attachedSheet == nil && model.canImport
            && sender.draggingPasteboard.availableType(from: PanelDrop.types) != nil
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        model.hovering = accepts(sender)
        return model.hovering ? .copy : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts(sender) ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { model.hovering = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { model.hovering = false }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { accepts(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        model.hovering = false
        return accepts(sender) && PanelDrop.accept(sender.draggingPasteboard, model: model)
    }
}

struct QuickEditor: NSViewRepresentable {
    let model: Draft
    let submit: () -> Void
    let cancel: () -> Void

    final class Editor: NSTextView {
        weak var draft: Draft?
        var submit: (() -> Void)?
        var cancel: (() -> Void)?
        var hint = "" {
            didSet { if oldValue != hint { needsDisplay = true } }
        }
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty && !hasMarkedText() else { return }
            (hint as NSString).draw(at: textContainerOrigin, withAttributes: [
                .font: font ?? .systemFont(ofSize: 20),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
        }
        override func didChangeText() {
            super.didChangeText()
            needsDisplay = true
        }
        override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
            super.readablePasteboardTypes + PanelDrop.types
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { cancel?(); return }
            if [36, 76].contains(event.keyCode) && !hasMarkedText() {
                if event.modifierFlags.contains(.shift) { insertNewlineIgnoringFieldEditor(nil) }
                else { submit?() }
                return
            }
            super.keyDown(with: event)
        }
        override func paste(_ sender: Any?) {
            if let draft, NSPasteboard.general.string(forType: .string) == nil,
               let image = PanelDrop.imageInput(.general) { draft.scan(image); return }
            super.paste(sender)
        }
        private var host: DropHost? { window?.contentView as? DropHost }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard sender.draggingSource == nil, let host else { return super.draggingEntered(sender) }
            return host.draggingEntered(sender)
        }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard sender.draggingSource == nil, let host else { return super.draggingUpdated(sender) }
            return host.draggingUpdated(sender)
        }
        override func draggingExited(_ sender: NSDraggingInfo?) {
            guard sender?.draggingSource == nil, let host else { return super.draggingExited(sender) }
            host.draggingExited(sender)
        }
        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard sender.draggingSource == nil, let host else { return super.prepareForDragOperation(sender) }
            return host.prepareForDragOperation(sender)
        }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard sender.draggingSource == nil, let host else { return super.performDragOperation(sender) }
            return host.performDragOperation(sender)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var draft: Draft?
        func textDidChange(_ notification: Notification) {
            if let field = notification.object as? Editor { draft?.text = field.string }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        let field = Editor(frame: NSRect(x: 0, y: 0, width: 440, height: 30))
        context.coordinator.draft = model
        field.delegate = context.coordinator
        field.draft = model
        field.isRichText = false
        field.allowsUndo = true
        field.isAutomaticTextReplacementEnabled = false
        field.setAccessibilityLabel("拖入文字、截图，或输入安排")
        field.isAutomaticLinkDetectionEnabled = false
        field.isAutomaticDataDetectionEnabled = false
        field.isContinuousSpellCheckingEnabled = false
        field.drawsBackground = false
        field.font = NSFont.systemFont(ofSize: 20)
        field.textContainerInset = NSSize(width: 0, height: 2)
        field.textContainer?.lineFragmentPadding = 0
        field.textContainer?.widthTracksTextView = true
        field.autoresizingMask = [.width]
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.registerForDraggedTypes(field.readablePasteboardTypes)
        scroll.documentView = field
        DispatchQueue.main.async { [weak field] in
            if let field { field.window?.makeFirstResponder(field) }
        }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let field = scroll.documentView as? Editor else { return }
        field.hint = "拖入文字，或输入安排…"
        field.submit = submit
        field.cancel = cancel
        if field.string != model.text && !field.hasMarkedText() {
            field.string = model.text
            field.setSelectedRange(NSRange(location:field.string.utf16.count, length:0))
            field.scrollRangeToVisible(field.selectedRange())
        }
    }
}

// AppKit delivers trackpad motion in points and mouse wheels in discrete ticks.
private struct WheelSurface: NSViewRepresentable {
    let change: (Int) -> Void
    final class Surface: NSView {
        var change: (Int) -> Void = { _ in }
        var remainder: CGFloat = 0
        override var isFlipped: Bool { true }
        override func scrollWheel(with event: NSEvent) {
            let delta = event.scrollingDeltaY
            guard delta != 0 else { return }
            if event.hasPreciseScrollingDeltas {
                if event.phase == .began { remainder = 0 }
                remainder -= delta
                let steps = Int(remainder / 26)
                remainder -= CGFloat(steps) * 26
                if steps != 0 { change(steps) }
            } else {
                change(delta > 0 ? -1 : 1)
            }
        }
        override func mouseDown(with event: NSEvent) {
            let y = convert(event.locationInWindow, from: nil).y
            change(Int(y / (bounds.height / 5)) - 2)
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.change = change }
}

struct ClockWheel: View {
    @Binding var value: Int
    let count: Int
    let label: String

    private func shifted(_ delta: Int) -> Int {
        (value + delta % count + count) % count
    }
    var body: some View {
        VStack(spacing: 0) {
            ForEach(-2...2, id: \.self) { offset in
                Text(String(format: "%02d", shifted(offset)))
                    .font(.system(size: offset == 0 ? 22 : 17, weight: offset == 0 ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(offset == 0 ? Theme.accent : Theme.ink.opacity(abs(offset) == 1 ? 0.63 : 0.32))
                    .frame(width: 74, height: 30)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.wash).frame(height: 30))
        .overlay(WheelSurface { value = shifted($0) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(value))
        .accessibilityAdjustableAction { direction in value = shifted(direction == .increment ? 1 : -1) }
    }
}

struct TimeSelector: View {
    @Binding var item: Candidate
    @State private var open = false
    @State private var hour = 0
    @State private var minute = 0
    private var selection: Date? {
        let cal = Calendar.current
        guard let value = cal.date(bySettingHour: hour, minute: minute, second: 0, of: item.start),
              cal.isDate(value, inSameDayAs: item.start),
              cal.component(.hour, from: value) == hour,
              cal.component(.minute, from: value) == minute else { return nil }
        return value
    }
    var body: some View {
        Button {
            let cal = Calendar.current
            hour = item.missingClock ? item.suggestedHours.first ?? 9 : cal.component(.hour, from: item.start)
            minute = item.missingClock ? 0 : cal.component(.minute, from: item.start)
            open = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "clock")
                Text(item.missingClock ? "选时间" : item.start.formatted(date: .omitted, time: .shortened)).monospacedDigit()
            }.frame(minWidth: 74)
        }
        .popover(isPresented: $open) {
            VStack(spacing: 10) {
                HStack(spacing: 20) {
                    Text("小时").frame(width: 74)
                    Text("分钟").frame(width: 74)
                }.font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 0) {
                    ClockWheel(value: $hour, count: 24, label: "小时")
                    Text(":").font(.title2.bold()).frame(width: 20)
                    ClockWheel(value: $minute, count: 60, label: "分钟")
                }
                if selection == nil { Text("当天没有这个时间").foregroundStyle(Theme.warning) }
                HStack {
                    Button("取消") { open = false }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("确定") {
                        if let selection { item.chooseClock(selection); open = false }
                    }.keyboardShortcut(.defaultAction).disabled(selection == nil)
                }
            }.padding(16).frame(width: 204).background(Theme.canvas)
        }
    }
}
