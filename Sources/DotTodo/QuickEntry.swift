import SwiftUI

@MainActor
final class QuickEntryWindow: NSWindow {
    let entry = EntryDraft()
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    var busy: Bool { attachedSheet != nil || entry.batch != nil || entry.saving }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 248),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        title = "快速填写"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: QuickEntryForm(draft: entry) { [weak self] in self?.close() })
        center()
    }

    func present() {
        if busy {
            NSApp.activate()
            return
        }
        makeKeyAndOrderFront(nil)
        NSApp.activate()
        entry.focusID = UUID()
    }
}

private struct QuickEntryForm: View {
    @ObservedObject var draft: EntryDraft
    let close: () -> Void
    @FocusState private var editingTitle: Bool

    var body: some View {
        let problem = draft.confirmed.validation(at: Date())
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: draft.item.event ? "calendar.badge.plus" : "checklist")
                    .font(.system(size: 21)).foregroundStyle(Theme.accent)
                TextField("填写日程或提醒事项", text: $draft.item.title)
                    .textFieldStyle(.plain).font(.system(size: 20, weight: .medium))
                    .focused($editingTitle)
                PanelCloseButton(action: close).disabled(draft.batch != nil)
            }
            HStack(spacing: 10) {
                Image(systemName: "mappin").frame(width: 23).foregroundStyle(.secondary)
                TextField("地点（可选）", text: $draft.item.location).textFieldStyle(.plain)
            }
            Divider()
            HStack {
                Picker("保存方式", selection: Binding(get: { draft.item.delivery },
                    set: { draft.item.chooseDelivery($0) })) {
                    Text("日历").tag(Candidate.Delivery.calendar)
                    Text("提醒事项").tag(Candidate.Delivery.reminder)
                    Text("两者都加").tag(Candidate.Delivery.both)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 264).disabled(draft.retry)
                Spacer()
                if draft.item.event {
                    Picker("时间方式", selection: $draft.item.allDay) {
                        Text("具体时间").tag(false)
                        Text("全天").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 156)
                }
            }
            ScheduleFields(item: $draft.item)
            Spacer(minLength: 0)
            HStack {
                if draft.retry { Text("仅重试未保存的一项").foregroundStyle(Theme.warning) }
                if let problem, !draft.item.cleanTitle.isEmpty {
                    Text(problem).foregroundStyle(Theme.warning)
                }
                Spacer()
                Text("⌘ ↩").foregroundStyle(.secondary)
                Button("选择保存位置") { draft.prepare(service: SystemStore()) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(ActionStyle(primary: true)).disabled(problem != nil || draft.batch != nil)
            }.font(.callout)
        }
        .padding(20)
        .frame(width: 560, height: 248)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.line))
        .onChange(of: draft.focusID, initial: true) { _, _ in editingTitle = true }
        .onExitCommand { if draft.batch == nil { close() } }
        .sheet(isPresented: Binding(get: { draft.batch != nil }, set: { if !$0 { draft.batch = nil } })) {
            if let batch = draft.batch {
                SaveSheet(batch: batch, close: {
                    if draft.finish() { DispatchQueue.main.async { close() } }
                }, saving: $draft.saving)
            }
        }
    }
}
