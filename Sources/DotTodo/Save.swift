import SwiftUI
import EventKit

struct Destination: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    var sourceID: String? = nil
    var localOnly = false

    static func from(_ calendar: EKCalendar) -> Destination {
        Destination(id: calendar.calendarIdentifier,
                    name: calendar.source.title + " / " + calendar.title,
                    sourceID: calendar.source.sourceIdentifier, localOnly: calendar.source.sourceType == .local)
    }
}

extension Candidate {
    func matchesEvent(title: String, start other: Date, allDay otherAllDay: Bool) -> Bool {
        guard event, allDay == otherAllDay,
              cleanTitle.caseInsensitiveCompare(title.trimmingCharacters(in:.whitespacesAndNewlines)) == .orderedSame else { return false }
        return Calendar.current.isDate(start, equalTo:other, toGranularity:allDay ? .day : .minute)
    }

    var minuteStart: Date { Calendar.current.dateInterval(of: .minute, for: start)?.start ?? start }

    func validation(at now: Date) -> String? {
        if let issue { return issue }
        if usesClock {
            if minuteStart <= now { return "请选择未来的时间" }
        } else if (event || dated) && start < Calendar.current.startOfDay(for: now) {
            return "截止日期已过"
        }
        return nil
    }

    // Split only after review. Each write has its own target, failure and retry.
    var writes: [Candidate] {
        guard alsoSave && event else { return [self] }
        var original = self
        original.alsoSave = false
        var reminder = Candidate(title: cleanTitle, dated: true, timed: !allDay, start: start, selected: selected)
        reminder.location = location
        reminder.senderName = senderName
        reminder.sourceText = sourceText
        reminder.reminderNote = reminderNote
        reminder.capturedAt = capturedAt
        return [original, reminder]
    }

    func makeEvent(in store: EKEventStore) -> EKEvent {
        let record = EKEvent(eventStore: store)
        record.title = cleanTitle
        if !location.isEmpty { record.location = location }
        if allDay {
            // EventKit on macOS treats an all-day end date as inclusive.
            let day = Calendar.current.dateInterval(of: .day, for: start)!
            record.isAllDay = true
            record.startDate = day.start
            let last = Calendar.current.dateInterval(of: .day, for: lastDay) ?? day
            record.endDate = last.end.addingTimeInterval(-1)
        } else {
            record.startDate = minuteStart
            record.endDate = minuteStart.addingTimeInterval(Double(minutes) * 60)
        }
        return record
    }

    func makeReminder(in store: EKEventStore) -> EKReminder {
        let record = EKReminder(eventStore: store)
        record.title = cleanTitle
        if !location.isEmpty { record.location = location }
        record.notes = reminderNote
        record.dueDateComponents = due
        if dated && timed { record.addAlarm(EKAlarm(absoluteDate: minuteStart)) }
        return record
    }

    var due: DateComponents? {
        guard !event && dated else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        var fields: Set<Calendar.Component> = [.year, .month, .day, .calendar]
        if timed { fields.formUnion([.hour, .minute, .timeZone]) }
        return cal.dateComponents(fields, from: minuteStart)
    }
}

protocol SaveService: Sendable {
    func destinations(event: Bool) async throws -> [Destination]
    func hasEvent(_ item: Candidate, in destination: Destination) async -> Bool
    func write(_ item: Candidate, to destination: Destination) async throws
}

enum SaveProblem: LocalizedError {
    case permission, missing, unpackaged, changed, noDuration
    var errorDescription: String? {
        switch self {
        case .noDuration: return "请确认日程时长或使用默认时长。"
        case .changed: return "目标已变更或不可写，请重新选择保存位置。"
        case .unpackaged: return "缺少权限用途说明，请打开 build 目录内的 Dot todo.app。"
        case .permission: return "请在系统设置 → 隐私与安全性中允许完整访问，再重试。"
        case .missing: return "没有可写目标，请检查账户或新建日历或列表后重试。"
        }
    }
}

actor SystemStore: SaveService {
    private let store = EKEventStore()

    func destinations(event: Bool) async throws -> [Destination] {
        let kind: EKEntityType = event ? .event : .reminder
        let key = event ? "NSCalendarsFullAccessUsageDescription" : "NSRemindersFullAccessUsageDescription"
        guard Bundle.main.object(forInfoDictionaryKey: key) != nil else { throw SaveProblem.unpackaged }
        if EKEventStore.authorizationStatus(for: kind) != .fullAccess {
            let granted: Bool
            if event { granted = try await store.requestFullAccessToEvents() }
            else { granted = try await store.requestFullAccessToReminders() }
            guard granted else { throw SaveProblem.permission }
        }
        let targets = store.calendars(for: kind).filter(\.allowsContentModifications)
        guard !targets.isEmpty else { throw SaveProblem.missing }
        return targets.map(Destination.from).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // Restrict the lookup to the chosen calendar and the candidate's start day.
    func hasEvent(_ item: Candidate, in destination: Destination) -> Bool {
        guard item.event, EKEventStore.authorizationStatus(for:.event) == .fullAccess,
              let calendar = store.calendar(withIdentifier:destination.id),
              Destination.from(calendar) == destination,
              let day = Calendar.current.dateInterval(of:.day, for:item.start) else { return false }
        let predicate = store.predicateForEvents(withStart:day.start, end:day.end, calendars:[calendar])
        return store.events(matching:predicate).contains { existing in
            guard let start = existing.startDate, let title = existing.title else { return false }
            return item.matchesEvent(title:title, start:start, allDay:existing.isAllDay)
        }
    }

    func write(_ item: Candidate, to destination: Destination) throws {
        let kind: EKEntityType = item.event ? .event : .reminder
        guard EKEventStore.authorizationStatus(for: kind) == .fullAccess else { throw SaveProblem.permission }
        guard let target = store.calendars(for: kind).first(where: {
            $0.allowsContentModifications && Destination.from($0) == destination
        }) else { throw SaveProblem.changed }
        if item.event {
            guard !item.needsDuration else { throw SaveProblem.noDuration }
            let event = item.makeEvent(in: store)
            event.calendar = target
            try store.save(event, span: .thisEvent, commit: true)
        } else {
            let reminder = item.makeReminder(in: store)
            reminder.calendar = target
            try store.save(reminder, commit: true)
        }
    }
}

@MainActor final class Batch: ObservableObject {
    @Published private(set) var items: [Candidate]
    let service: SaveService
    @Published var options: [Bool: [Destination]] = [:]
    @Published var targets: [UUID: String] = [:]
    @Published var errors: [Bool: String] = [:]
    @Published private(set) var loading = false
    @Published private(set) var invalidated = Set<UUID>()
    @Published private(set) var submitting = false
    @Published private(set) var completed = 0
    @Published private(set) var finished = false
    @Published var failures: [UUID: String] = [:]

    init(_ items: [Candidate], service: SaveService) {
        self.items = items.filter(\.included).flatMap(\.writes)
        self.service = service
    }

    static let defaultMinutes = 30
    var needsDuration: Bool { items.contains(where: \.needsDuration) }

    func resolveDuration(_ minutes: Int?) {
        let value = minutes ?? Self.defaultMinutes
        guard needsDuration, !submitting, !finished, (1...1440).contains(value) else { return }
        var resolved = items
        for index in resolved.indices where resolved[index].needsDuration {
            resolved[index].minutes = value
        }
        items = resolved
    }

    func updateAfterSave(_ rows: inout [Candidate]) {
        guard finished else { return }
        let attempted = Set(items.map(\.id))
        rows.removeAll { attempted.contains($0.id) }
        rows.append(contentsOf: items.filter { failures[$0.id] != nil })
        Candidate.refreshDuplicates(&rows)
    }

    func destination(for item: Candidate) -> Destination? {
        guard let id = targets[item.id], errors[item.event] == nil else { return nil }
        return options[item.event]?.first { $0.id == id }
    }

    func load() async {
        guard !needsDuration, !loading, !submitting, !finished, !Task.isCancelled else { return }
        loading = true
        defer { loading = false }
        var available: [Bool: [Destination]] = [:]
        var problems: [Bool: String] = [:]
        for event in [true, false] where items.contains(where: { $0.event == event }) {
            guard !Task.isCancelled else { return }
            do {
                let list = try await service.destinations(event: event)
                guard !list.isEmpty else { throw SaveProblem.missing }
                available[event] = list
            } catch { problems[event] = error.localizedDescription }
        }
        guard !Task.isCancelled else { return }
        var removed = Set<UUID>()
        for item in items where targets[item.id] != nil {
            guard let old = destination(for: item), available[item.event]?.contains(old) == true else {
                removed.insert(item.id)
                continue
            }
        }
        invalidated = removed
        targets = targets.filter { !removed.contains($0.key) }
        options = available
        errors = problems
    }

    var writableCount: Int {
        items.filter { destination(for: $0) != nil }.count
    }

    private struct WriteKey: Hashable {
        let identity: Candidate.Identity
        let target: String
    }

    var conflicts: Set<UUID> {
        var seen = Set<WriteKey>()
        var duplicates = Set<UUID>()
        for item in items {
            guard let target = targets[item.id] else { continue }
            let key = WriteKey(identity: item.identity(), target: target)
            if !seen.insert(key).inserted && item.allowedDuplicate != key.identity {
                duplicates.insert(item.id)
            }
        }
        return duplicates
    }

    @Published private(set) var existing: [UUID:Destination] = [:]
    @Published var approved: [UUID:Destination] = [:]
    func needsDuplicateApproval(_ item: Candidate) -> Bool {
        guard let target = destination(for:item) else { return false }
        return existing[item.id] == target && approved[item.id] != target
    }

    var ready: Bool {
        !needsDuration && !loading && !submitting && !finished && writableCount > 0 && conflicts.isEmpty && !items.contains(where:needsDuplicateApproval) &&
        items.allSatisfy { errors[$0.event] != nil || destination(for: $0) != nil }
    }

    func submit() async {
        guard ready else { return }
        submitting = true
        let destinations = Dictionary(uniqueKeysWithValues: items.compactMap { item in
            destination(for: item).map { (item.id, $0) }
        })
        // Finish every lookup before writing either half of a combined item.
        var matches: [UUID:Destination] = [:]
        for item in items where item.event {
            if let target = destinations[item.id], await service.hasEvent(item, in:target) {
                matches[item.id] = target
            }
        }
        existing = matches
        guard !Task.isCancelled, !items.contains(where:needsDuplicateApproval) else {
            submitting = false
            return
        }
        for item in items {
            defer { completed += 1 }
            if let problem = item.validation(at: Date()) ?? errors[item.event] {
                failures[item.id] = problem
                continue
            }
            guard let target = destinations[item.id] else { failures[item.id] = "未选目标"; continue }
            do { try await service.write(item, to: target) }
            catch { failures[item.id] = error.localizedDescription }
        }
        finished = true
        submitting = false
    }
}

struct SaveSheet: View {
    @ObservedObject var batch: Batch
    let close: () -> Void
    @Binding var saving: Bool
    @State private var reload = 0
    var body: some View {
        if batch.needsDuration { durationStep }
        else { destinations }
    }

    private var durationStep: some View {
        let pending = batch.items.filter(\.needsDuration)
        return VStack(alignment: .leading, spacing: 16) {
            Text("日程安排多久？").font(.title2.bold())
            Text(pending.count == 1 ? pending[0].cleanTitle : "仅应用于未设置时长的 \(pending.count) 条日程")
                .lineLimit(2).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach([15, 45, 60, 90, 120], id: \.self) { minutes in
                    Button("\(minutes) 分钟") { batch.resolveDuration(minutes) }
                        .buttonStyle(ActionStyle())
                }
            }
            Divider()
            HStack {
                Button("返回核对", action: close).buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Spacer()
                Button("跳过，按 \(Batch.defaultMinutes) 分钟继续") { batch.resolveDuration(nil) }
                    .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .fixedSize()
        .background(Theme.canvas)
        .interactiveDismissDisabled()
    }

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(batch.finished ? "已保存 \(batch.items.count - batch.failures.count) 项，未保存 \(batch.failures.count) 项" : "选择保存位置")
                    .font(.title2.bold())
                Spacer()
                if !batch.finished && !batch.submitting {
                    Button("刷新位置", systemImage: "arrow.clockwise") { reload += 1 }
                        .disabled(batch.loading)
                        .help("调整系统权限或账户后，重新获取可写的日历和列表")
                }
            }
            Text(batch.finished ? "已保存的事项将移出待办区。失败项保留，可修改后重试。" : "要同步到 iPhone，请选同一 Apple 账户下的 iCloud 位置。共享成员可能看到标题。").foregroundStyle(.secondary)
            if !batch.finished && batch.items.contains(where: { batch.destination(for: $0)?.localOnly == true }) {
                Label("本机位置不会同步到手机。", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            }
            if batch.loading { ProgressView("正在获取可写目标…") }
            if !batch.errors.isEmpty && !batch.finished && !batch.submitting {
                Text("调整权限或账户后可刷新位置，也可返回核对页复制已选事项。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if batch.submitting {
                ProgressView("正在保存 · \(batch.completed) / \(batch.items.count)",
                             value: Double(batch.completed), total: Double(batch.items.count))
            }
            if batch.items.contains(where:batch.needsDuplicateApproval) {
                Text("日历已有同名同时间的日程，本次尚未写入。请核对标记项。").foregroundStyle(Theme.warning)
            }
            if !batch.conflicts.isEmpty {
                Text("相同事项指向同一目标，请返回核对或选择不同位置。").foregroundStyle(Theme.warning)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(batch.items) { item in
                        Text(item.cleanTitle).bold().fixedSize(horizontal: false, vertical: true)
                        if !item.location.isEmpty {
                            Label(item.location, systemImage: "mappin").foregroundStyle(.secondary)
                        }
                        Text((item.event ? "日历 · " : "提醒事项 · ") + item.detail).foregroundStyle(.secondary)
                        if batch.finished {
                            if let error = batch.failures[item.id] { Text(error).foregroundStyle(.red) }
                            else {
                                Label("已保存到 " + (batch.destination(for: item)?.name ?? "所选位置"), systemImage: "checkmark.circle")
                                    .foregroundStyle(Theme.accent)
                            }
                        } else if let error = batch.errors[item.event] {
                            Text(error + " 本次跳过。").foregroundStyle(Theme.warning)
                        } else if let options = batch.options[item.event] {
                            if batch.invalidated.contains(item.id) && batch.targets[item.id] == nil {
                                Text("原目标已变化，请重新选择。").foregroundStyle(Theme.warning)
                            }
                            Picker("保存到", selection: $batch.targets[item.id]) {
                                Text("请选择").tag(String?.none)
                                ForEach(options) { option in Text(option.name).tag(Optional(option.id)) }
                            }
                        }
                        if !batch.finished, let target = batch.destination(for:item), batch.existing[item.id] == target {
                            Toggle("日历已有同名同时间的日程，仍要添加", isOn:Binding(
                                get:{ batch.approved[item.id] == target },
                                set:{ batch.approved[item.id] = $0 ? target : nil }
                            )).foregroundStyle(Theme.warning)
                        }
                        Divider()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(batch.submitting || batch.loading || saving)
            HStack {
                Button(batch.finished ? "完成" : "返回核对", action: close).buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction).disabled(batch.submitting || saving)
                Spacer()
                if !batch.finished {
                    Button("确认保存 \(batch.writableCount) 项") {
                        guard batch.ready, !saving else { return }
                        saving = true
                        Task { @MainActor in
                            await batch.submit()
                            saving = false
                        }
                    }
                        .buttonStyle(ActionStyle(primary: true)).disabled(!batch.ready)
                }
            }
        }.padding(24).frame(width: 510, height: 440)
        .background(Theme.canvas.ignoresSafeArea()).tint(Theme.accent)
        .interactiveDismissDisabled()
        .task(id: reload) { await batch.load() }
    }
}

// A manual entry is confirmed directly, without OCR review or changing the capture draft.
@MainActor final class EntryDraft: ObservableObject {
    @Published var item: Candidate
    @Published var batch: Batch?
    @Published var saving = false
    @Published var retry = false
    @Published var focusID = UUID()

    init(now: Date = Date()) {
        var value = Candidate(title: "", event: true, start: Calendar.current.startOfDay(for: now))
        value.needsClock = true
        value.chooseDelivery(.both)
        item = value
    }

    var confirmed: Candidate {
        var value = item
        value.title = value.cleanTitle
        value.location = value.location.trimmingCharacters(in: .whitespacesAndNewlines)
        value.uncertain = false
        value.selected = true
        return value
    }

    func prepare(service: SaveService, now: Date = Date()) {
        let entry = confirmed
        guard batch == nil, !saving, entry.validation(at: now) == nil else { return }
        batch = Batch([entry], service: service)
    }

    func finish() -> Bool {
        guard let batch, !saving else { return false }
        self.batch = nil
        guard batch.finished else { return false }
        if batch.failures.isEmpty { return true }
        // After partial success only the failed destination can be retried.
        if batch.failures.count < batch.items.count,
           let remaining = batch.items.first(where: { batch.failures[$0.id] != nil }) {
            item = remaining
            retry = true
        }
        return false
    }
}
