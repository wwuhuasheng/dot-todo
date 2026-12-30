import Foundation
import EventKit

@MainActor final class FakeStore: SaveService {
    var existing = Set<UUID>()
    func hasEvent(_ item: Candidate, in destination: Destination) async -> Bool { existing.contains(item.id) }
    var denied = Set<Bool>()
    var choices = [Destination(id: "test", name: "测试"), Destination(id: "another", name: "其他")]
    var requested: [Bool] = []
    var attempts: [UUID] = []
    var broken: UUID?
    var paused = false
    var release: CheckedContinuation<Void, Never>?
    func destinations(event: Bool) async throws -> [Destination] {
        requested.append(event)
        if denied.contains(event) { throw SaveProblem.permission }
        return choices
    }
    func write(_ item: Candidate, to destination: Destination) async throws {
        precondition(destination.id == "test")
        attempts.append(item.id)
        if paused { await withCheckedContinuation { release = $0 } }
        if item.id == broken { throw SaveProblem.missing }
    }
}

@main struct Checks {
    @MainActor static func main() async {
        let store = FakeStore()
        let future = Date().addingTimeInterval(86400)
        let event = Candidate(title: "会议", event: true, start: future, minutes: 30, selected: true)
        precondition(event.matchesEvent(title:" 会议 ",start:event.minuteStart,allDay:false))
        precondition(!event.matchesEvent(title:"会议",start:event.minuteStart.addingTimeInterval(60),allDay:false))
        precondition(!event.matchesEvent(title:"会议",start:event.start,allDay:true))
        let duplicateStore = FakeStore()
        var combined = event
        combined.alsoSave = true
        duplicateStore.existing = [combined.id]
        let duplicateBatch = Batch([combined],service:duplicateStore)
        await duplicateBatch.load()
        for row in duplicateBatch.items { duplicateBatch.targets[row.id] = "test" }
        await duplicateBatch.submit()
        precondition(duplicateStore.attempts.isEmpty && !duplicateBatch.ready && !duplicateBatch.finished)
        duplicateBatch.approved[combined.id] = duplicateStore.choices[0]
        await duplicateBatch.submit()
        precondition(duplicateBatch.finished && duplicateStore.attempts.count == 2)
        print("Calendar duplicate preflight and combined save passed")
        var task = Candidate(title: "待办", selected: true)
        precondition(task.due == nil)
        task.dated = true
        task.start = future
        precondition(task.due?.hour == nil && task.due?.minute == nil)
        task.timed = true
        task.uncertain = false
        task.selected = true
        precondition(task.due?.date == task.minuteStart)
        precondition(task.validation(at: future) != nil)
        store.denied = [true]
        let batch = Batch([event, task, Candidate(title: "未选")], service: store)
        await batch.load()
        precondition(!batch.ready && batch.items.count == 2)
        batch.targets[task.id] = "test"
        await batch.submit()
        await batch.submit()
        precondition(store.attempts == [task.id] && batch.failures.count == 1)
        store.denied = []
        store.requested = []
        let retry = Batch(batch.items.filter { batch.failures[$0.id] != nil }, service: store)
        await retry.load()
        precondition(store.requested == [true])
        retry.targets[event.id] = "test"
        await retry.submit()
        precondition(store.attempts == [task.id, event.id] && retry.failures.isEmpty)
        store.broken = event.id
        let partial = Batch([event, task], service: store)
        await partial.load()
        partial.targets = [event.id: "test", task.id: "test"]
        await partial.submit()
        precondition(partial.failures.count == 1 && partial.failures[event.id] != nil)
        precondition(store.attempts.suffix(2) == [event.id, task.id])
        let isolated = FakeStore()
        var blocked = MessageParser.parse("明天下午开会一小时，2月30日提交报告，买牛奶，买牛奶", base: Date())
        blocked.remove(at: 2)
        for index in blocked.indices {
            blocked[index].uncertain = false
            blocked[index].selected = true
        }
        let invalid = Batch(blocked, service: isolated)
        await invalid.load()
        await invalid.submit()
        precondition(invalid.items.isEmpty && isolated.requested.isEmpty && isolated.attempts.isEmpty)
        var parsed = MessageParser.parse("明天下午三点到四点半开会，明天交报告", base: Date())
        for index in parsed.indices {
            parsed[index].uncertain = false
            parsed[index].selected = true
        }
        let accepted = Batch(parsed, service: isolated)
        await accepted.load()
        for item in parsed { accepted.targets[item.id] = "test" }
        await accepted.submit()
        await accepted.submit()
        precondition(isolated.attempts == parsed.map(\.id))
        precondition(accepted.items.first?.minutes == 90 && accepted.items.last?.due?.hour == nil)
        let edits = FakeStore()
        var rows = MessageParser.parse("买牛奶，买苹果", base: Date())
        rows[0].selected = true
        rows[1].selected = true
        rows[1].title = "买牛奶"
        precondition(!rows[1].selected)
        rows[1].selected = true
        let collision = Batch(rows, service: edits)
        await collision.load()
        for row in rows { collision.targets[row.id] = "test" }
        await collision.submit()
        precondition(!collision.ready && edits.attempts.isEmpty)
        collision.targets[rows[1].id] = "another"
        precondition(collision.ready)
        Candidate.refreshDuplicates(&rows)
        precondition(rows[1].duplicate && !rows[1].selected)
        rows[1].allowedDuplicate = rows[1].identity()
        Candidate.refreshDuplicates(&rows)
        rows[1].selected = true
        let explicit = Batch(rows, service: edits)
        await explicit.load()
        for row in rows { explicit.targets[row.id] = "test" }
        await explicit.submit()
        precondition(explicit.completed == 2 && edits.attempts.count == 2)
        rows.removeFirst()
        Candidate.refreshDuplicates(&rows)
        precondition(!rows[0].duplicate && rows[0].allowedDuplicate == nil)
        Candidate.merge(MessageParser.parse("买豆浆", base: Date()), into: &rows)
        precondition(rows.count == 2 && !rows.contains(where: \.selected))
        let slow = FakeStore()
        slow.paused = true
        let concurrent = Batch([event], service: slow)
        await concurrent.load()
        concurrent.targets[event.id] = "test"
        let first = Task { await concurrent.submit() }
        while slow.release == nil { await Task.yield() }
        precondition(concurrent.submitting && !concurrent.finished && !concurrent.ready)
        slow.paused = false
        await concurrent.submit()
        slow.release?.resume()
        await first.value
        precondition(slow.attempts == [event.id] && concurrent.finished && concurrent.completed == 1)
        // Exercise the same EventKit builders used by SystemStore. No permission
        // requests, target enumeration, or commits in this test.
        let memory = EKEventStore()
        var example = event
        example.sourceText = "PRIVATE_SOURCE_ONLY"
        example.note = "PRIVATE_NOTE_ONLY"
        let native = example.makeEvent(in: memory)
        precondition(native.title == event.cleanTitle && native.notes == nil)
        precondition(native.startDate == event.minuteStart)
        precondition(native.endDate.timeIntervalSince(native.startDate) == 1800)
        let floating = Candidate(title: "无日期").makeReminder(in: memory)
        precondition(floating.dueDateComponents == nil && !floating.hasAlarms)
        let dayOnly = Candidate(title: "纯日期", dated: true, start: future).makeReminder(in: memory)
        precondition(dayOnly.dueDateComponents?.day == Calendar.current.component(.day, from: future))
        precondition(dayOnly.dueDateComponents?.hour == nil && dayOnly.dueDateComponents?.timeZone == nil)
        precondition(!dayOnly.hasAlarms)
        let alarm = task.makeReminder(in: memory)
        precondition(alarm.dueDateComponents?.date == task.minuteStart)
        precondition(alarm.alarms?.count == 1 && alarm.alarms?.first?.absoluteDate == task.minuteStart)
        precondition(alarm.notes == nil)
        let noticeDate = Calendar.current.date(from:DateComponents(year:2026,month:12,day:27,hour:23,minute:23))!
        let serviceText = "【招募】12.27社区辅导【活动时间】12月27日（周日）\n9:00-11:00【集合时间】8:40【集合地点】超市门口"
        var service = MessageParser.reviewItems(serviceText, base:noticeDate, capturedAt:noticeDate)
        precondition(service.count == 2 && service.allSatisfy { !$0.included })
        for index in service.indices {
            service[index].uncertain = false
            service[index].selected = true
            precondition(service[index].validation(at: noticeDate) != nil)
        }
        let program = service[0].makeEvent(in:memory)
        precondition(program.endDate.timeIntervalSince(program.startDate) == 7200 && program.location == nil)
        let meetup = service[1].makeReminder(in:memory)
        precondition(meetup.location == "超市门口" && meetup.dueDateComponents?.minute == 40)
        precondition(meetup.alarms?.first?.absoluteDate == program.startDate.addingTimeInterval(-1200))
        print("Activity interval, meetup alarm and past-time checks passed")
        let recruitText = "【实践队名】科创实践团【实践时间】暂定1.10-1.13【实践地点】济宁市【招募要求】招募5名队员，请联系QQ：123456789"
        let recruitStamp = Calendar.current.date(from: DateComponents(year:2026,month:12,day:27))!
        var recruits = MessageParser.reviewItems(recruitText, base:recruitStamp, capturedAt:nil)
        precondition(recruits.count == 2 && recruits[0].delivery == .both && recruits[1].delivery == .reminder)
        recruits[0].uncertain = false
        recruits[0].selected = true
        recruits[1].selected = true
        let tripBatch = Batch(recruits, service:FakeStore())
        precondition(!tripBatch.needsDuration && tripBatch.items.count == 3)
        let trip = tripBatch.items[0].makeEvent(in:memory)
        let dayAfter = Calendar.current.date(from: DateComponents(year:2027,month:1,day:14))!
        precondition(trip.isAllDay && trip.endDate.addingTimeInterval(1) == dayAfter && trip.notes == nil)
        let tripAlert = tripBatch.items[1].makeReminder(in:memory)
        precondition(tripAlert.dueDateComponents?.day == 10 && tripAlert.notes == nil)
        let contact = tripBatch.items[2].makeReminder(in:memory)
        precondition(contact.notes == "QQ 123456789" && contact.dueDateComponents == nil && !contact.hasAlarms)
        var revisedTrip = recruits[0]
        revisedTrip.chooseLastDay(dayAfter)
        precondition(revisedTrip.allDayCount == 5 && !revisedTrip.included && revisedTrip.uncertain)
        precondition(revisedTrip.identity() != recruits[0].identity())
        print("Four-day event, first-day reminder and separate registration contact passed")
        var both = MessageParser.parse("小林：希望你明天要带上门禁卡", base: Date())[0]
        both.chooseDelivery(.both)
        both.uncertain = false
        both.selected = true
        let pairStore = FakeStore()
        guard both.missingClock && !both.missingDay && !both.included &&
              Batch([both], service: pairStore).items.isEmpty else {
            print("Date-only request must require a time before saving both"); exit(1)
        }
        var fullDay = both
        fullDay.allDay = true
        precondition(!fullDay.selected && !fullDay.missingClock && fullDay.uncertain)
        precondition(fullDay.detail.contains("全天") && !fullDay.detail.contains("时间待定"))
        fullDay.uncertain = false
        fullDay.selected = true
        let dayPair = Batch([fullDay], service: pairStore)
        precondition(dayPair.items.count == 2)
        let dayEvent = dayPair.items[0].makeEvent(in: memory)
        let dayReminder = dayPair.items[1].makeReminder(in: memory)
        let interval = Calendar.current.dateInterval(of: .day, for: both.start)!
        precondition(dayEvent.isAllDay && dayEvent.startDate == interval.start)
        precondition(dayEvent.endDate.addingTimeInterval(1) == interval.end)
        precondition(dayReminder.dueDateComponents?.day == Calendar.current.component(.day, from: interval.start))
        precondition(dayReminder.dueDateComponents?.hour == nil && !dayReminder.hasAlarms)
        precondition(fullDay.validation(at: interval.start.addingTimeInterval(3600)) == nil)
        precondition(fullDay.validation(at: interval.end) != nil)
        fullDay.allDay = false
        precondition(fullDay.missingClock && !fullDay.selected && !fullDay.included)
        let requested = Calendar.current.date(bySettingHour: 10, minute: 15, second: 0, of: both.start)!
        both.chooseClock(requested)
        both.minutes = 30
        both.uncertain = false
        both.selected = true
        var switched = both
        switched.allDay = true
        precondition(switched.detail.contains("全天") && !switched.selected)
        switched.allDay = false
        precondition(switched.start == requested && switched.minutes == 30 && !switched.missingClock)
        switched.allDay = true
        switched.chooseDelivery(.reminder)
        precondition(!switched.event && switched.dated && !switched.timed && switched.due?.hour == nil)
        let pair = Batch([both], service: pairStore)
        precondition(pair.items.count == 2)
        let calendarItem = pair.items.first { $0.event }!
        let reminderItem = pair.items.first { !$0.event }!
        let appointment = calendarItem.makeEvent(in: memory)
        precondition(!appointment.isAllDay && appointment.title == "带上门禁卡" && appointment.notes == nil)
        precondition(appointment.startDate == requested && reminderItem.due?.date == requested)
        precondition(reminderItem.makeReminder(in: memory).alarms?.first?.absoluteDate == requested)
        pairStore.denied = [true]
        await pair.load()
        pair.targets[reminderItem.id] = "test"
        await pair.submit()
        precondition(pairStore.attempts == [reminderItem.id])
        let remaining = pair.items.filter { pair.failures[$0.id] != nil }
        let pairRetry = Batch(remaining, service: pairStore)
        precondition(pairRetry.items.count == 1 && pairRetry.items[0].event && !pairRetry.items[0].alsoSave)
        var meeting = MessageParser.parse("明天上午九点到十点开会", base: Date())[0]
        meeting.chooseDelivery(.both)
        meeting.selected = true
        let timedStore = FakeStore()
        let timedPair = Batch([meeting], service: timedStore)
        precondition(timedPair.items.count == 2 && timedPair.items.last?.due?.date == meeting.minuteStart)
        await timedPair.load()
        for item in timedPair.items { timedPair.targets[item.id] = "test" }
        timedStore.broken = timedPair.items.last?.id
        await timedPair.submit()
        var pending = [meeting, task]
        timedPair.updateAfterSave(&pending)
        precondition(pending.count == 2 && pending.contains { $0.id == task.id })
        let failedOnly = pending.filter { timedPair.failures[$0.id] != nil }
        precondition(failedOnly.count == 1 && !failedOnly[0].event && !failedOnly[0].alsoSave)
        timedStore.broken = nil
        let retrySingle = Batch(failedOnly, service: timedStore)
        await retrySingle.load()
        retrySingle.targets[failedOnly[0].id] = "test"
        await retrySingle.submit()
        precondition(timedStore.attempts.filter { $0 == meeting.id }.count == 1 && timedStore.attempts.count == 3)
        var lecture = MessageParser.reviewItems("【专题讲座】明天\n12:00，时长约1小\n时，地点在报告厅。", base: Date(), capturedAt: nil)[0]
        lecture.selected = true
        let lecturePair = Batch([lecture], service: FakeStore())
        precondition(!lecturePair.needsDuration && lecturePair.items.map(\.minutes) == [60, 0])
        let reserved = lecturePair.items[0].makeEvent(in: memory)
        precondition(reserved.location == "报告厅" && reserved.title == "专题讲座")
        precondition(Calendar.current.component(.hour, from: reserved.startDate) == 12)
        precondition(reserved.endDate.timeIntervalSince(reserved.startDate) == 3600)
        precondition(lecturePair.items[1].due?.date == reserved.startDate)
        lecture.minutes = 45
        precondition(!lecture.selected && !lecture.detail.contains("约") && lecture.detail.contains("45 分钟"))
        var visit = MessageParser.parse("明天下午两点见研修间见林小川", base: Date())[0]
        visit.chooseDelivery(.both)
        visit.selected = true
        let visitStore = FakeStore()
        let prompt = Batch([visit], service: visitStore)
        precondition(visit.included && prompt.needsDuration && !prompt.ready)
        await prompt.load()
        precondition(visitStore.requested.isEmpty)
        prompt.resolveDuration(nil)
        precondition(!prompt.needsDuration && prompt.items.count == 2)
        let savedVisit = prompt.items[0].makeEvent(in: memory)
        precondition(savedVisit.location == "研修间" && savedVisit.endDate.timeIntervalSince(savedVisit.startDate) == 1800)
        let visitReminder = prompt.items[1].makeReminder(in: memory)
        precondition(visitReminder.location == "研修间" && visitReminder.dueDateComponents?.date == savedVisit.startDate)
        let custom = Batch([visit, event], service: visitStore)
        custom.resolveDuration(45)
        precondition(custom.items.map(\.minutes) == [45, 0, 30])
        precondition(!dayPair.needsDuration && !timedPair.needsDuration)
        var exam = MessageParser.parse("后天考试", base: Date())[0]
        exam.chooseDelivery(.both)
        let precise = Calendar.current.date(bySettingHour: 14, minute: 37, second: 0, of: exam.start)!
        exam.chooseClock(precise)
        exam.uncertain = false
        exam.selected = true
        let examBatch = Batch([exam],service:FakeStore())
        examBatch.resolveDuration(nil)
        precondition(examBatch.items[0].makeEvent(in:memory).startDate == precise)
        let examReminder = examBatch.items[1].makeReminder(in:memory)
        precondition(examReminder.dueDateComponents?.date == precise && examReminder.alarms?.first?.absoluteDate == precise)
        print("14:37 event, due time and alarm passed")
        print("Uncommitted EventKit field checks passed")

        let copy = Candidate.copyText(for: [example, task, Candidate(title: "EXCLUDED"),
                                          Candidate(title: "INVALID", event: true, needsDay: true, selected: true)])
        precondition(copy.contains(event.cleanTitle) && copy.contains(task.cleanTitle))
        precondition(!copy.contains("PRIVATE") && !copy.contains("EXCLUDED") && !copy.contains("INVALID"))
        precondition(Candidate.copyText(for: []) == "")

        let mutable = FakeStore()
        mutable.denied = [false]
        let refresh = Batch([event, task], service: mutable)
        await refresh.load()
        refresh.targets[event.id] = "test"
        precondition(refresh.errors[false] != nil && refresh.ready && refresh.writableCount == 1)
        mutable.denied = []
        await refresh.load()
        precondition(refresh.errors.isEmpty && !refresh.ready && refresh.targets[event.id] == "test")
        refresh.targets[task.id] = "invalid"
        precondition(!refresh.ready)
        refresh.targets[task.id] = "another"
        precondition(refresh.ready)
        mutable.choices[1] = Destination(id: "another", name: "新名字")
        await refresh.load()
        precondition(refresh.invalidated == [task.id] && refresh.targets[task.id] == nil)
        precondition(refresh.targets[event.id] == "test" && !refresh.ready)
        refresh.targets[task.id] = "another"
        mutable.choices[1].sourceID = "new-source"
        await refresh.load()
        precondition(refresh.invalidated == [task.id] && refresh.targets[task.id] == nil)
        mutable.choices = []
        await refresh.load()
        precondition(refresh.errors.count == 2 && refresh.options.isEmpty && refresh.targets.isEmpty)
        await refresh.submit()
        precondition(mutable.attempts.isEmpty)
        mutable.choices = [Destination(id: "test", name: "测试")]
        await refresh.load()
        precondition(refresh.errors.isEmpty && !refresh.ready)
        refresh.targets[event.id] = "test"
        refresh.targets[task.id] = "test"
        mutable.denied = [true]
        await refresh.load()
        precondition(refresh.targets[event.id] == nil && refresh.ready && refresh.writableCount == 1)
        await refresh.submit()
        precondition(mutable.attempts == [task.id] && refresh.failures[event.id] != nil)
        let calls = mutable.requested.count
        await refresh.load()
        precondition(mutable.requested.count == calls)
        print("Target refresh and permission recovery checks passed")
        await checkQuickEntry()
        print("Save checks passed")
    }

    @MainActor static func checkQuickEntry() async {
        let future = Date().addingTimeInterval(86400)
        let direct = EntryDraft()
        let mock = FakeStore()
        precondition(direct.item.delivery == .both && direct.item.needsClock)
        direct.prepare(service: mock)
        precondition(direct.batch == nil)
        direct.item.title = "  周会  "
        direct.prepare(service: mock)
        precondition(direct.batch == nil)
        direct.item.chooseClock(Date().addingTimeInterval(-120))
        direct.prepare(service: mock)
        precondition(direct.batch == nil)
        direct.item.chooseClock(future)
        direct.item.location = "  研修间 "
        direct.prepare(service: mock)
        let both = direct.batch!
        precondition(both.items.count == 2 && both.needsDuration && both.items.allSatisfy {
            $0.title == "周会" && $0.location == "研修间" && $0.start == future
        })
        precondition(!direct.finish() && direct.item.cleanTitle == "周会" && mock.requested.isEmpty)
        direct.prepare(service: mock)
        let again = direct.batch!
        again.resolveDuration(nil)
        await again.load()
        for item in again.items { again.targets[item.id] = "test" }
        let failedReminder = again.items.first { !$0.event }!
        mock.broken = failedReminder.id
        await again.submit()
        precondition(!direct.finish() && direct.retry && direct.item.delivery == .reminder)
        direct.prepare(service: mock)
        let remaining = direct.batch!
        precondition(remaining.items.map(\.id) == [failedReminder.id])
        mock.broken = nil
        await remaining.load()
        remaining.targets[failedReminder.id] = "test"
        await remaining.submit()
        precondition(direct.finish() && mock.attempts.count == 3)
        let allDayDraft = EntryDraft()
        allDayDraft.item.title = "全天培训"
        allDayDraft.item.allDay = true
        allDayDraft.prepare(service: mock)
        precondition(allDayDraft.batch!.items.count == 2 && !allDayDraft.batch!.needsDuration)
        precondition(allDayDraft.batch!.items.last?.due?.hour == nil)
        let undated = EntryDraft()
        undated.item.chooseDelivery(.reminder)
        undated.item.title = "买牛奶"
        undated.item.dated = false
        undated.prepare(service: mock)
        precondition(undated.batch?.items.count == 1 && undated.batch?.items.first?.due == nil)
        print("Quick entry validation, duration, all-day, undated and partial retry passed")
    }
}
