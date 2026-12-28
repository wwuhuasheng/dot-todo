import SwiftUI

import UniformTypeIdentifiers



struct Capture: View {
    @ObservedObject var model: Draft
    let close: () -> Void
    @State private var review = false
    @State private var customBase: Date?
    private var base: Date { customBase ?? model.textCapturedAt ?? Date() }
    private func referenceDay(_ capturedAt: Date?) -> Date {
        Calendar.current.startOfDay(for: customBase ?? capturedAt ?? Date())
    }
    @State private var exampleBase: Date?
    @State private var examples: [Candidate] = []
    @State private var manual: [Candidate] = []
    @State private var demo = true
    @State private var reset = false
    @State private var batch: Batch?
    @State private var failed: Set<UUID> = []
    @State private var invalid = ""
    @State private var copyNotice = ""
    @State private var copyFeedback: Task<Void, Never>?

    private func copySelected() {
        let text = Candidate.copyText(for: chosen)
        guard !demo, !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let copied = pasteboard.setString(text, forType: .string)
        copyFeedback?.cancel()
        copyNotice = copied ? "已复制 \(chosen.count) 项" : "复制失败"
        copyFeedback = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copyNotice = "" }
        }
    }

    private func prepare(_ candidates: [Candidate]) {
        guard !demo, batch == nil, !candidates.isEmpty else { return }
        for item in candidates {
            if let reason = item.validation(at: Date()) {
                expanded = item.id
                invalid = item.cleanTitle + "：" + reason
                return
            }
        }
        batch = Batch(candidates, service: SystemStore())
    }
    private var rows: Binding<[Candidate]> { demo ? $examples : $manual }
    private var items: [Candidate] { rows.wrappedValue }

    private func restore() {
        expanded = nil
        exampleBase = base
        examples = Candidate.examples(now: base)
    }

    private func enter(_ useExamples: Bool) {
        demo = useExamples
        expanded = nil
        if demo && exampleBase == nil { restore() }
        review = true
        if !demo && manual.isEmpty { add() }
    }

    @State private var parseMessage = ""
    @State private var previousText = ""
    @State private var previousIDs: Set<UUID> = []
    @State private var previousBase: Date?
    @State private var repeatParse = false
    @State private var parsing: Task<Void, Never>?
    @State private var requestID = UUID()

    private func cancelParsing() {
        requestID = UUID()
        parsing?.cancel()
        parsing = nil
    }

    @State private var lastDrop: String?

    private func receive(_ text: String, screenshot: ScreenText? = nil) {
        review = false
        if text == previousText && previousBase == referenceDay(screenshot?.capturedAt) {
            cancelParsing()
            if let existing = manual.first(where: { previousIDs.contains($0.id) }) {
                enter(false)
                expanded = existing.id
            } else { repeatParse = true }
        } else { parseDraft(drop: text, screenshot: screenshot) }
    }

    private func parseDraft(drop: String? = nil, screenshot: ScreenText? = nil) {
        cancelParsing()
        let original = model.text
        let text = drop ?? original
        guard text.count <= 8000 else {
            if let screenshot { model.preview = screenshot; return }
            parseMessage = "请将长消息分成每段不超过 8000 字的内容。"
            return
        }
        let id = requestID
        let stamp = drop == nil ? model.textCapturedAt : screenshot?.capturedAt
        let date = referenceDay(stamp)
        let worker = Task.detached(priority: .userInitiated) {
            MessageParser.reviewItems(text, base: date, capturedAt: stamp)
        }
        parsing = Task { @MainActor in
            let results = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard id == requestID, !Task.isCancelled else { return }
            parsing = nil
            guard original == model.text, model.canImport else { return }
            if results.isEmpty, let screenshot { model.preview = screenshot; return }
            // Keep unfinished typing separate from the text being parsed.
            if let drop, original.isEmpty || original == lastDrop {
                model.text = drop
                model.textCapturedAt = stamp
                lastDrop = drop
            }
            Candidate.merge(results, into: &manual)
            guard !results.isEmpty else {
                parseMessage = manual.isEmpty ? "没有识别到明确安排，请试试更具体的文字。" : "没有识别到明确安排。之前的事项仍保留，已取消勾选。"
                return
            }
            previousIDs = Set(results.map(\.id))
            previousText = text
            previousBase = date
            enter(false)
            // Show a changed timetable together before opening individual editors.
            let overview = results.first?.changeSummary != nil || results.first?.recruitmentSummary != nil
            expanded = overview && results.count > 1 ? nil : results.first?.id
        }
    }

    private func add() {
        let item = Candidate(title: "", start: base)
        manual.insert(item, at: 0)
        expanded = item.id
    }
    @State private var expanded: UUID?
    @State private var summary = false
    private var chosen: [Candidate] { items.filter(\.included) }

    @State private var showDate = false
    private var busy: Bool { parsing != nil || model.scanning }
    private var blank: Bool { model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submitText() {
        guard !blank, !busy else { return }
        if previousText == model.text && previousBase == referenceDay(model.textCapturedAt) { repeatParse = true }
        else { parseDraft() }
    }

    private func escape() {
        if model.preview != nil { model.preview = nil }
        else if review { review = false }
        else if model.scanning { model.cancelScan() }
        else if parsing != nil { cancelParsing() }
        else { close() }
    }

    private var height: CGFloat {
        if model.preview != nil { return 510 }
        if review { return 484 }
        let size = (model.text + " ").boundingRect(with: NSSize(width: 380, height: 210),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 20)])
        return max(72, min(230, ceil(size.height) + 46))
    }

    private var more: some View {
        Menu {
            Button(manual.isEmpty ? "手动添加" : "继续核对（\(manual.count)）") { enter(false) }
            Button("基准日期 · " + base.formatted(date: .numeric, time: .omitted)) { showDate = true }
            Button("查看示例") { enter(true) }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 19))
                .frame(width: 26, height: 30)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
         .help("手动添加、基准日期和示例")
         .popover(isPresented: $showDate) {
             VStack(alignment: .leading, spacing: 10) {
                 DatePicker("基准日期", selection: Binding(get: { base }, set: { customBase = $0 }), displayedComponents: .date)
                 if customBase != nil {
                     Button("恢复跟随系统日期") { customBase = nil }
                 }
                 Text(TimeZone.current.identifier).font(.callout).foregroundStyle(.secondary)
                 Button("完成") { showDate = false }
             }.padding()
         }
    }

    private var input: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: "checkmark.circle").font(.system(size: 26, weight: .regular))
                .foregroundStyle(.secondary).frame(height: 32)
                .help("\(model.shortcutLabel) 框选屏幕上的安排 · 本机识别")
            QuickEditor(model: model, submit: submitText, cancel: escape)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 13) {
                if busy {
                    ProgressView().controlSize(.small)
                    Button(action: escape) { Image(systemName: "stop.circle") }.help("停止识别")
                } else {
                    Button(action: chooseImage) { Image(systemName: "paperclip") }
                        .help("选择图片 · ⇧⌘4 截屏后也可直接拖入")
                    more
                    if !blank {
                        Button(action: submitText) {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 27))
                                .foregroundStyle(Theme.accent)
                        }.keyboardShortcut(.return, modifiers: .command).help("解析事项 · Return")
                    }
                }
            }
            .font(.system(size: 18)).foregroundStyle(.secondary).buttonStyle(.plain).frame(height: 32)
        }.padding(.horizontal, 21).padding(.vertical, 20)
         .padding(.trailing, PanelCloseButton.reservedWidth)
    }

    private var reviewPanel: some View {
        VStack(spacing: 13) {
            cards
            Divider()
            HStack(spacing: 12) {
                Button { review = false } label: { Label("返回输入",systemImage: "chevron.left") }
                    .keyboardShortcut(.cancelAction).buttonStyle(.plain)
                Spacer()
                Text("已选 \(chosen.count) / \(items.count)").foregroundStyle(.secondary)
                if !demo {
                    Button(copyNotice.isEmpty ? "复制已选" : copyNotice, action: copySelected)
                        .buttonStyle(ActionStyle()).disabled(chosen.isEmpty)
                }
                Button(demo ? "模拟确认" : "选择保存位置") {
                    if demo { summary = true } else { prepare(chosen) }
                }.keyboardShortcut(.return, modifiers: .command)
                 .buttonStyle(ActionStyle(primary: true)).disabled(chosen.isEmpty)
            }
        }.padding(20)
    }

    private var panel: some View {
        ZStack {
            if let preview = model.preview {
                ScanReview(draft: model, result: preview).id(preview.id)
            } else if review { reviewPanel }
            else { input }
        }
        .frame(width: 620, height: height)
        .background(.regularMaterial)
        .overlay(alignment: .topTrailing) {
            PanelCloseButton(action: close)
                .disabled(model.saving)
                .padding(20)
        }
        .overlay {
            if model.hovering && model.canImport {
                ZStack {
                    Rectangle().fill(Theme.canvas)
                    Label("松开即可识别", systemImage: "text.viewfinder")
                        .font(.system(size: 18, weight: .medium))
                }.allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(model.hovering ? Theme.accent : Color.white.opacity(0.28),
                          lineWidth: model.hovering ? 2 : 1).allowsHitTesting(false))
        .onChange(of: height, initial: true) { _, value in
            DispatchQueue.main.async { model.resize?(value) }
        }
        .onExitCommand(perform: escape)
        .onDisappear { cancelParsing(); copyFeedback?.cancel() }
        .onChange(of: customBase) { _, _ in cancelParsing() }
        .onChange(of: model.text) { _, value in
            if value != lastDrop { lastDrop = nil }
            cancelParsing()
        }
        .onChange(of: model.droppedText) { _, drop in
            guard let drop else { return }
            model.droppedText = nil
            receive(drop)
        }
        .onChange(of: model.selection?.id) { _, _ in
            guard let screenshot = model.selection else { return }
            model.selection = nil
            receive(screenshot.messageText, screenshot: screenshot)
        }
        .onChange(of: manual.map { $0.identity() }) { _, _ in
            Candidate.refreshDuplicates(&manual)
        }
        .onChange(of: model.scanning) { _, active in
            if active { cancelParsing(); review = false }
        }
    }

    private var presentedPanel: some View {
        panel
        .alert("无法识别截图", isPresented: Binding(get: { !model.imageError.isEmpty },
            set: { if !$0 { model.imageError = "" } })) {
            Button("知道了") {}
        } message: { Text(model.imageError) }
        .onChange(of: model.revealInput) { _, _ in
            if batch == nil { review = false }
        }
        .sheet(isPresented: Binding(get: { batch != nil }, set: { if !$0 { batch = nil } })) {
            if let batch {
                SaveSheet(batch: batch, close: {
                    if batch.finished {
                        let attempted = Set(batch.items.map(\.id))
                        failed.subtract(attempted)
                        failed.formUnion(batch.failures.keys)
                        batch.updateAfterSave(&manual)
                        expanded = nil
                    }
                    self.batch = nil
                }, saving: $model.saving)
            }
        }
    }

    var body: some View {
        presentedPanel.alert("这段消息已解析过", isPresented: $repeatParse) {
            Button("取消", role: .cancel) {}
            if !manual.isEmpty { Button("继续核对") { enter(false) } }
            Button("再次追加") { parseDraft(drop: previousText == model.text ? nil : previousText) }
        } message: { Text("再次追加可能重复创建已保存的事项。") }
        .alert("本机解析", isPresented: Binding(get: { !parseMessage.isEmpty }, set: { if !$0 { parseMessage = "" } })) {
            Button("知道了") {}
        } message: { Text(parseMessage) }
        .alert("请检查事项", isPresented: Binding(get: { !invalid.isEmpty }, set: { if !$0 { invalid = "" } })) {
            Button("返回修改") {}
        } message: { Text(invalid) }
        .alert("重新生成示例？", isPresented: $reset) {
            Button("取消", role: .cancel) {}
            Button("重新生成", role: .destructive) { restore() }
        } message: {
            Text("将按当前基准日期替换所有示例编辑。手动录入的事项会保留。")
        }
        .alert("模拟完成 · 未写入系统", isPresented: $summary) {
            Button("继续核对") {}
        } message: {
            Text("日历 \(chosen.filter(\.event).count) 项，提醒事项 \(chosen.filter { !$0.event }.count) 项。")
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let parent = NSApp.keyWindow {
            panel.beginSheetModal(for: parent) { response in
                if response == .OK, let url = panel.url { model.scan(.file(url)) }
            }
        }
    }

    private var recentChange: Candidate? {
        guard !demo, expanded == nil else { return nil }
        return items.first { previousIDs.contains($0.id) && $0.changeSummary != nil }
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(demo ? "示例预览" : "核对事项").font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Text("待确认 \(items.filter { $0.issue != nil }.count)").foregroundStyle(.secondary)
                    .padding(.trailing, PanelCloseButton.reservedWidth)
            }
            HStack {
                if demo {
                    Text("固定示例 · 基于 " + (exampleBase ?? base).formatted(date: .numeric, time: .omitted))
                    Spacer()
                    Button("恢复初始示例") {
                        if examples.isEmpty { restore() } else { reset = true }
                    }
                } else {
                    if let change = recentChange {
                        Label("时间调整", systemImage: "clock.arrow.circlepath")
                            .font(.callout.bold()).foregroundStyle(Theme.accent)
                        if change.pendingYear != nil {
                            Text("原文没写年份，今年该日期已过。").font(.callout)
                        }
                    } else {
                        Text("选择位置时请求系统权限").font(.callout)
                    }
                    if !failed.isEmpty {
                        Button("重试失败项") { prepare(chosen.filter { failed.contains($0.id) }) }
                            .disabled(!chosen.contains { failed.contains($0.id) })
                    }
                    Spacer()
                    Button("添加事项", systemImage: "plus", action: add).buttonStyle(.plain).foregroundStyle(Theme.accent)
                }
            }.foregroundStyle(.secondary)
            if let explanation = recentChange?.changeSummary {
                Text(explanation).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if demo, let exampleBase, !Calendar.current.isDate(exampleBase, inSameDayAs: base) {
                Text("基准日期已变化。恢复初始示例可按新日期重新生成。").foregroundStyle(Theme.warning)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(rows) { $item in
                            ReviewCard(item: $item, demo: demo, failed: failed.contains(item.id), open: expanded == item.id) {
                                expanded = expanded == item.id ? nil : item.id
                            } remove: {
                                let id = item.id
                                expanded = nil
                                failed.remove(id)
                                rows.wrappedValue.removeAll { $0.id == id }
                            }.id(item.id)
                        }
                        if items.isEmpty { Text(demo ? "已移除全部示例" : "点击添加事项开始录入").padding() }
                    }.padding(.trailing, 6)
                }
                .onChange(of: previousIDs, initial: true) { _, _ in
                    if let first = recentChange { proxy.scrollTo(first.id, anchor: .top) }
                }
                .onChange(of: expanded, initial: true) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .top) }
                }
            }
        }
    }
}

struct ScheduleFields: View {
    @Binding var item: Candidate
    private var dayPicker: some View {
        DatePicker(item.event && item.deadlineSummary == nil ? "开始日期" : "截止日期", selection: Binding(
            get: { item.start }, set: { item.chooseDay($0) }
        ), displayedComponents: .date).labelsHidden()
    }

    private var clockPicker: some View { TimeSelector(item: $item) }

    var body: some View {
        HStack {
            if item.event {
                Text(item.deadlineSummary == nil ? "开始" : "截止")
                dayPicker
                if item.allDay {
                    if item.recruitmentSummary != nil || item.allDayCount > 1 {
                        Text("至")
                        DatePicker("结束日期", selection: Binding(
                            get: { item.lastDay }, set: { item.chooseLastDay($0) }
                        ), in: Calendar.current.startOfDay(for: item.start)..., displayedComponents: .date).labelsHidden()
                        Text("共 \(item.allDayCount) 天").font(.callout).foregroundStyle(.secondary)
                    } else if item.alsoSave {
                        Text("提醒事项只设日期").foregroundStyle(.secondary).font(.callout)
                    }
                } else {
                    clockPicker
                    Picker("时长", selection: $item.minutes) {
                        Text("可选").tag(0)
                        ForEach(Array(Set([15,30,45,60,90,120,item.minutes])).filter { $0 > 0 }.sorted(), id: \.self) {
                            Text("\($0) 分钟").tag($0)
                        }
                    }.frame(maxWidth: 172)
                }
            } else {
                Toggle("截止日期", isOn: $item.dated)
                if item.dated {
                    dayPicker
                    Toggle("定时提醒", isOn: $item.timed)
                    if item.timed { clockPicker }
                }
            }
        }
    }

}

private struct ReviewCard: View {
    @Binding var item: Candidate
    let demo: Bool
    let failed: Bool
    let open: Bool
    let toggle: () -> Void
    let remove: () -> Void

    private func selectHour(_ hour: Int) {
        let cal = Calendar.current
        guard let date = cal.date(bySettingHour: hour, minute: 0, second: 0, of: item.start),
              cal.component(.hour, from: date) == hour, cal.isDate(date, inSameDayAs: item.start) else { return }
        item.chooseClock(date)
    }

    @ViewBuilder private var decisions: some View {
        if item.duplicate {
            HStack {
                Label("已有同名事项，请核对原文和日期", systemImage: "doc.on.doc")
                Spacer()
                Button("仍然保留") {
                    item.allowedDuplicate = item.identity()
                    item.duplicate = false
                }
            }.font(.callout)
        }
        if item.missingDay || item.missingClock {
            HStack {
                Text(item.missingDay ? "请选择日期，或采用右侧日期。" : "点「选时间」，滚动或点击小时和分钟。")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if item.missingDay {
                    Button("用 " + item.start.formatted(date: .numeric, time: .omitted)) {
                        item.chooseDay(item.start)
                    }
                } else if item.missingClock {
                    ForEach(item.suggestedHours, id: \.self) { hour in
                        Button(String(format: "%02d:00", hour)) { selectHour(hour) }
                    }
                }
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Toggle("选择", isOn: $item.selected).labelsHidden().toggleStyle(.checkbox)
                    .disabled(item.issue != nil)
                Button(action: toggle) {
                    HStack(spacing: 12) {
                        Image(systemName: item.event ? "calendar" : "checklist")
                            .font(.title3).foregroundStyle(item.event ? Theme.warning : Theme.accent)
                            .frame(width: 36, height: 36).background(item.event ? Theme.warning.opacity(0.12) : Theme.wash, in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.cleanTitle.isEmpty ? "未命名" : item.cleanTitle).font(.headline).lineLimit(1)
                            Text((item.alsoSave ? "日历和提醒 · " : item.event ? "日历 · " : "提醒事项 · ") + item.detail + (item.shared ? " · 共享" : "")).lineLimit(1)
                                .foregroundStyle(.secondary).font(.callout)
                        }
                        Spacer()
                        if failed { Text("未保存").foregroundStyle(.red) }
                        if let issue = item.issue { Text(issue).font(.caption.bold()).foregroundStyle(Theme.warning) }
                        Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if !open, let brief = item.recruitmentSummary {
                VStack(alignment: .leading, spacing: 6) {
                    Text(brief).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if let note = item.note, item.uncertain {
                        Text(note).font(.callout).foregroundStyle(Theme.warning)
                    }
                    if let contact = item.reminderNote, !contact.isEmpty, item.delivery != .calendar {
                        Label(contact, systemImage: "person.crop.circle")
                            .font(.callout).foregroundStyle(Theme.accent).textSelection(.enabled)
                    }
                }.padding(.leading, 39)
            }
            if open {
                Divider()
                if let source = item.sourceText {
                    if item.senderName != nil || item.capturedAt != nil {
                        HStack(spacing: 14) {
                            if let sender = item.senderName {
                                Label("发件人 " + sender, systemImage: "person")
                                    .lineLimit(1).help("从消息文字识别，请核对姓名")
                            }
                            if let stamp = item.capturedAt {
                                Label("截图 " + stamp.formatted(date: .numeric, time: .shortened), systemImage: "camera")
                            }
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    if let brief = item.noticeSummary {
                        Label("自动总结", systemImage: "text.alignleft").font(.caption.bold()).foregroundStyle(Theme.accent)
                        Text(brief).font(.callout).fixedSize(horizontal: false, vertical: true)
                        DisclosureGroup("查看原文") {
                            Text(source).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text("原文 · " + source).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(source)
                    }
                    if let note = item.note, item.uncertain, note != "原文没有明确开始时间", note != "原文没有明确日期" {
                        Text(note).foregroundStyle(Theme.warning)
                    }
                }
                HStack {
                    TextField("事项标题", text: $item.title).textFieldStyle(.roundedBorder)
                    if !item.location.isEmpty || item.cleanTitle.hasPrefix("见") || item.cleanTitle.contains("见面") {
                        Image(systemName: "mappin").foregroundStyle(.secondary)
                        TextField("地点", text: $item.location).textFieldStyle(.roundedBorder).frame(width: item.summarized ? 218 : 148)
                    }
                }
                HStack {
                    Picker("保存方式", selection: Binding(
                        get: { item.delivery },
                        set: { item.chooseDelivery($0) }
                    )) {
                        Text("日历").tag(Candidate.Delivery.calendar)
                        Text("提醒事项").tag(Candidate.Delivery.reminder)
                        if !demo { Text("两者都加").tag(Candidate.Delivery.both) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: demo ? 180 : 262)
                    if item.event {
                        Picker("时间方式", selection: $item.allDay) {
                            Text("具体时间").tag(false)
                            Text("全天").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 144)
                    }
                    Spacer()
                    Button("移除", systemImage: "trash", role: .destructive, action: remove).buttonStyle(.plain).foregroundStyle(.red)
                }
                if item.reminderNote != nil && item.delivery != .calendar {
                    HStack {
                        Text("提醒备注").foregroundStyle(.secondary)
                        TextField("联系方式", text: Binding(get: { item.reminderNote ?? "" }, set: { item.reminderNote = $0 }))
                            .textFieldStyle(.roundedBorder)
                    }
                }
                ScheduleFields(item: $item)
                decisions
                HStack {
                    if demo {
                        Picker(item.event ? "模拟日历" : "模拟列表", selection: $item.shared) {
                            Text("个人").tag(false)
                            Text("共享").tag(true)
                        }.frame(width: 168)
                    }
                    Spacer()
                    if item.uncertain && !item.missingDay && !item.missingClock {
                        Button(item.usesClock ? "确认日期和时间" : "确认所选日期") { item.uncertain = false }.buttonStyle(ActionStyle(primary: true))
                    }
                }
                if item.shared {
                    Label("真实保存到共享目标时，其他成员可能看到内容。", systemImage: "person.2")
                        .font(.callout).foregroundStyle(Theme.warning)
                }
            }
        }
        .padding(13).background(open || item.recruitmentSummary != nil ? Theme.paper.opacity(0.78) : Color.clear, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(open || item.recruitmentSummary != nil ? Theme.line : .clear))
        .onChange(of: item.issue) { _, issue in if issue != nil { item.selected = false } }
    }
}
