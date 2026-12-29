import Foundation

struct Candidate: Identifiable {
    let id = UUID()
    var title: String {
        didSet { if title != oldValue { selected = false } }
    }
    var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var event = false {
        didSet {
            guard oldValue != event else { return }
            alsoSave = false
            allDay = false
            selected = false
            timed = false
            minutes = 0
            uncertain = event || dated
        }
    }
    var dated = false {
        didSet {
            guard oldValue != dated else { return }
            timed = false
            selected = false
            uncertain = event || dated
        }
    }
    var timed = false {
        didSet {
            if oldValue != timed { uncertain = true; selected = false }
        }
    }
    enum Delivery { case calendar, reminder, both }
    var alsoSave = false
    var delivery: Delivery { alsoSave ? .both : event ? .calendar : .reminder }
    var allDay = false {
        didSet {
            guard allDay != oldValue else { return }
            selected = false
            uncertain = true
        }
    }
    var allDayCount = 1 {
        didSet { if oldValue != allDayCount { selected = false; uncertain = true } }
    }
    var lastDay: Date {
        Calendar.current.date(byAdding: .day, value: allDayCount - 1, to: start) ?? start
    }
    mutating func chooseLastDay(_ value: Date) {
        let cal = Calendar.current
        let difference = cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: value)).day ?? 0
        allDayCount = max(1, difference + 1)
    }
    var usesClock: Bool { event ? !allDay : timed }
    var location = "" {
        didSet { if oldValue != location { selected = false } }
    }
    var sourceText: String?
    var aiSummary: String?
    var summarized = false
    var guests: String?
    var periodHint: String?
    var changeSummary: String?
    var pendingYear: String?
    var deadlineSummary: String?
    var recruitmentSummary: String?
    var reminderNote: String? {
        didSet { if oldValue != reminderNote { selected = false } }
    }
    var noticeSummary: String? {
        if let aiSummary { return aiSummary }
        if let recruitmentSummary { return recruitmentSummary }
        if let changeSummary { return changeSummary }
        if let deadlineSummary { return deadlineSummary }
        guard summarized, !cleanTitle.isEmpty else { return nil }
        let place = location.isEmpty ? "" : "在" + location
        let speakers = guests.map { "，受邀嘉宾为" + $0 } ?? ""
        let period = needsClock && !allDay ? periodHint ?? "" : ""
        if !period.isEmpty { return cleanTitle + "于" + period + place + "举行" + speakers + "，具体时间未注明。" }
        return place + "举行" + cleanTitle + speakers + "。"
    }
    var senderName: String?
    var capturedAt: Date?
    var note: String?
    // A picker needs a Date even when the message supplies only part of it.
    // Keep missing components separate so a placeholder cannot reach EventKit.
    var needsDay = false
    var needsClock = false
    var suggestedHours: [Int] = []
    var duplicate = false
    var allowedDuplicate: Identity?
    var missingDay: Bool { needsDay && (event || dated) }
    var missingClock: Bool { needsClock && usesClock }
    var shared = false
    var start = Date() {
        didSet {
            if oldValue != start { uncertain = true; selected = false }
        }
    }
    var estimatedMinutes: Int?
    var minutes = 0 {
        didSet { if oldValue != minutes && oldValue > 0 { selected = false } }
    }
    var uncertain = false
    var selected = false

    var needsDuration: Bool { event && !allDay && minutes == 0 }
    var issue: String? {
        if cleanTitle.isEmpty { return "请填写标题" }
        if cleanTitle == "填写…" { return "请补全标题" }
        if missingDay { return pendingYear == nil ? "请补充日期" : "请确认年份" }
        if missingClock { return "请补充时间" }
        if duplicate { return "疑似重复" }
        if event && !allDay && minutes < 0 { return "时长无效" }
        if uncertain { return usesClock ? "请确认日期和时间" : "请确认日期" }
        return nil
    }
    mutating func chooseDelivery(_ choice: Delivery) {
        guard choice != delivery else { return }
        selected = false
        if choice == .reminder {
            let hadClock = !needsClock && !allDay
            event = false
            dated = true
            timed = hadClock
        } else if !event {
            // A date-only reminder stores midnight as a placeholder, never as user intent.
            needsClock = needsClock || !timed
            needsDay = needsDay || !dated
            if note == "请核对截止时间，或关闭截止日期" { note = nil }
            event = true
        }
        alsoSave = choice == .both
    }

    mutating func chooseDay(_ value: Date) {
        if pendingYear != nil { pendingYear = nil; note = nil }
        start = value
        needsDay = false
        uncertain = true
        selected = false
    }

    mutating func chooseClock(_ value: Date) {
        start = value
        needsClock = false
        uncertain = true
        selected = false
    }

    var included: Bool { selected && issue == nil }
    var detail: String {
        guard event || dated else { return "无截止日期" }
        let day = missingDay ? (pendingYear ?? "日期待定") : start.formatted(.dateTime.year().month().day().weekday())
        if event && allDay {
            if allDayCount > 1 && !missingDay {
                return start.formatted(date: .numeric, time: .omitted) + " – " + lastDay.formatted(date: .numeric, time: .omitted) + " 全天 · \(allDayCount) 天"
            }
            return day + " 全天"
        }
        guard usesClock else { return day + " 截止" }
        let time = missingClock ? (periodHint.map { $0 + " · 时间待定" } ?? "时间待定") : start.formatted(date: .omitted, time: .shortened)
        if !event { return day + " " + time + " 提醒" }
        if recruitmentSummary != nil && minutes > 0 && !missingClock {
            let end = start.addingTimeInterval(Double(minutes) * 60)
            return day + "  " + time + "–" + end.formatted(date: .omitted, time: .shortened)
        }
        return day + "  " + time + (minutes > 0 ? " · \(estimatedMinutes == minutes ? "约 " : "")\(minutes) 分钟" : "")
    }
    static func copyText(for items: [Candidate]) -> String {
        items.filter(\.included).map { item in
            let kind = item.alsoSave ? "日程和待办" : item.event ? "日程" : "待办"
            return "【" + kind + "】" + item.cleanTitle + (item.location.isEmpty ? "" : " · " + item.location) + "\n" + item.detail
        }.joined(separator: "\n\n")
    }

    static func examples(now: Date = Date(), calendar: Calendar = .current) -> [Candidate] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let meeting = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        let friday = calendar.nextDate(after: now, matching: DateComponents(weekday: 6), matchingPolicy: .nextTime) ?? tomorrow
        return [Candidate(title: "与供应商开会", event: true, start: meeting),
                Candidate(title: "发送修改后的方案", dated: true, start: friday, uncertain: true),
                Candidate(title: "与财务确认预算", start: now, selected: true)]
    }
}

extension Candidate {
    struct Identity: Hashable {
        let title: String
        let location: String
        let event: Bool
        let day: Date?
        let time: Date?
        let minutes: Int
        let allDay: Bool
        let allDayCount: Int
    }

    func identity(in calendar: Calendar = .current) -> Identity {
        let name = cleanTitle.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
        let day = (event || dated) && !missingDay ? calendar.startOfDay(for: start) : nil
        let time = usesClock && !missingClock ? calendar.dateInterval(of: .minute, for: start)?.start : nil
        return Identity(title: name, location: location.trimmingCharacters(in: .whitespacesAndNewlines), event: event, day: day, time: time, minutes: event && !allDay ? minutes : 0, allDay: event && allDay, allDayCount: event && allDay ? allDayCount : 1)
    }

    static func refreshDuplicates(_ items: inout [Candidate], calendar: Calendar = .current) {
        var seen = Set<Identity>()
        for i in items.indices {
            let key = items[i].identity(in: calendar)
            let repeated = !key.title.isEmpty && !seen.insert(key).inserted
            if !repeated || items[i].allowedDuplicate != key { items[i].allowedDuplicate = nil }
            items[i].duplicate = repeated && items[i].allowedDuplicate == nil
            if items[i].duplicate { items[i].selected = false }
        }
    }

    static func merge(_ results: [Candidate], into rows: inout [Candidate]) {
        for i in rows.indices { rows[i].selected = false }
        rows.append(contentsOf: results)
        refreshDuplicates(&rows)
    }
}
