import Foundation

enum MessageParser {
    // Consume the entire duration before interpreting any of its components.
    private static func duration(in text: String) -> (String, Int)? {
        let number = #"(?:[0-9]{1,4}|[零〇一二两三四五六七八九十]{1,3})"#
        let prefix = #"(?:预计\s*)?(?:(?:时长|持续|历时|用时|耗时)\s*[:为]?\s*)?(?:预计|大约|约)?"#
        let hourPattern = number + #"(?:\.[0-9]{1,2})?\s*个?\s*半?\s*小\s*时(?:\s*又?\s*"# + number + #"\s*分(?:钟)?)?"#
        let amount = "(?:" + hourPattern + #"|半个?小\s*时|"# + number + #"\s*分\s*钟)"#
        let pattern = #"(?<![0-9.])"# + prefix + #"\s*"# + amount + #"(?:\s*左右)?"#
        guard let range = text.range(of: pattern, options: .regularExpression),
              text[range.upperBound...].range(of: #"^\s*[后前内]"#, options: .regularExpression) == nil,
              text[..<range.lowerBound].range(of: #"(?:提前|推迟|延后|倒计时|会前|路上|车程)\s*$"#, options: .regularExpression) == nil
        else { return nil }
        let token = String(text[range])
        let value = token.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "^" + prefix + "|左右$", with: "", options: .regularExpression)
        if value == "半小时" || value == "半个小时" { return (token, 30) }
        let parts = value.components(separatedBy: "小时")
        if parts.count == 1 {
            return (token, ClockReading.numberValue(String(value.dropLast(2))) ?? 0)
        }
        if parts[0].contains(".") {
            guard parts[1].isEmpty, let hours = Double(parts[0]), hours <= 24 else { return (token, 0) }
            return (token, Int((hours * 60).rounded()))
        }
        let hours = ClockReading.numberValue(parts[0].filter { !"个半".contains($0) }) ?? 0
        let mins = parts[1].filter { !"又分钟".contains($0) }
        let extra = mins.isEmpty ? 0 : ClockReading.numberValue(mins) ?? 60
        guard hours <= 24, extra < 60 else { return (token, 0) }
        return (token, hours * 60 + extra + (parts[0].hasSuffix("半") ? 30 : 0))
    }

    private struct Clause {
        var source: String
        var inheritedDay: String?
        var durations: [(String, Int)] = []
        var venue = ""
        var venueSource = ""
        var condition = ""
        var requirement = ""
    }

    private static let period = "(?:凌晨|早上|上午|中午|下午|晚上)"
    private static let timePrefix = period + #"?(?:[0-9一二两三四五六七八九十]{1,3}(?:点(?:半|一刻|三刻|[0-9一二三四五六七八九十]+分?)?|[:：][0-9]{2}))"#
    private static let bullet = #"^(?:[•●·-]|[0-9]{1,2}[、)）]|[0-9]{1,2}\.(?![0-9])|[一二三四五六七八九十]+、)\s*"#

    private static func dateToken(_ line: String) -> String? {
        line.range(of: datePattern, options: .regularExpression).map { String(line[$0]) }
    }

    private static let hostingVerb = "(?:举办|举行|召开|开展|组织)"
    private static let titledNotice = #"^【[^【】]{2,60}】\s*(?:"# + datePattern + ")"
    private static let venuePrefix = "^(?:" + datePattern + ")\\s*(?:" + timePrefix + ")?\\s*在"
    private static let venueOnly = venuePrefix + #"[^，,。；]{1,40}(?:馆|楼|厅|室|场|中心|园|门口|教室|[0-9])$"#

    // Only share a day with a new time in the same sentence or an explicit list.
    private static func clauses(_ text: String, listDay: String?) -> [Clause] {
        var output: [Clause] = []
        // Keep a question mark on its clause until intent has been checked.
        let sentences = text.replacingOccurrences(of: "([？?])", with: "$1。", options: .regularExpression)
        for sentence in sentences.components(separatedBy: CharacterSet(charactersIn: "。；;！!\n")) {
            var parts: [Clause] = []
            var day = listDay
            let separated = sentence.replacingOccurrences(of: "然后(?=" + timePrefix + "|" + datePattern + ")", with: "，", options: .regularExpression)
            for raw in separated.components(separatedBy: CharacterSet(charactersIn: "，,")) {
                let part = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !part.isEmpty else { continue }
                let line = normalizeSchedule(part)
                let explicit = dateToken(line)
                if !parts.isEmpty {
                    let last = parts.count - 1
                    if line.range(of: "^(?:算了|还是|临时|又)?(?:取消|不开|不去了|作废|不用了|不办|不做|不发|不交|不约)了?[吧啊]?$", options: .regularExpression) != nil {
                        parts.removeLast()
                        continue
                    }
                    let lengthField = line.hasPrefix("会议时长") ? String(line.dropFirst(2)) : line
                    if explicit == nil, let length = duration(in: lengthField), length.0 == lengthField {
                        parts[last].durations.append((part, length.1))
                        continue
                    }
                    if line.range(of: "^(?:时间|会议|还是|临时)?(?:" + ScheduleChange.change + "|推迟|延期|延后|改期)", options: .regularExpression) != nil {
                        parts[last].source += "，" + part
                        day = nil
                        continue
                    }
                    if explicit == nil, let prefix = line.range(of: #"^(?:地点|位置)\s*(?:在|是|:)\s*"#, options: .regularExpression) {
                        let venue = String(line[prefix.upperBound...])
                        if !venue.isEmpty && venue != "待定" {
                            parts[last].venue = venue
                            parts[last].venueSource = "，" + part
                        }
                        continue
                    }
                    let previous = normalizeSchedule(parts[last].source)
                    if explicit != nil, ["如有异议","若有异议","如有疑问","如需报名"].contains(previous),
                       line.range(of: #"^(?:请(?:大家)?|务必)?(?:于|在).{1,48}前"#, options: .regularExpression) != nil {
                        parts[last] = Clause(source: part, condition: previous)
                        day = explicit
                        continue
                    }
                    if explicit == nil, previous.contains("前"),
                       line.range(of: #"^(?:要求|须|需|请注明).{1,80}(?:姓名|实名|学号|属实)"#, options: .regularExpression) != nil {
                        parts[last].requirement = part
                        continue
                    }
                    // A venue followed by an organizer and activity describes one event.
                    if explicit == nil, previous.range(of: venueOnly, options: .regularExpression) != nil ||
                       previous.range(of: titledNotice, options: .regularExpression) != nil,
                       line.range(of: "^.{0,100}?" + hostingVerb + ".+", options: .regularExpression) != nil,
                       line.range(of: timePrefix, options: .regularExpression) == nil {
                        parts[last].source += "，" + part
                        continue
                    }
                    if explicit == nil, previous.range(of: "^(?:" + datePattern + ")\\s*(?:" + timePrefix + "|" + period + ")?$", options: .regularExpression) != nil {
                        parts[last].source += "，" + part
                        continue
                    }
                }
                if let explicit { day = explicit }
                let startsWithTime = line.range(of: "^(?:" + timePrefix + "|" + period + ")", options: .regularExpression) != nil
                parts.append(Clause(source: part, inheritedDay: explicit == nil ? (startsWithTime ? day : listDay) : nil))
            }
            output += parts
        }
        return output
    }

    // Keep decimal amounts and version numbers out of numeric calendar dates.
    private static let numericDate = #"(?<![0-9a-zA-Z.．/])(?:[0-9]{4}[.．/])?[0-9]{1,2}[.．/][0-9]{1,2}(?!\s*小\s*时)(?:[日号]|(?=$|[\s，,]|上午|下午|早上|晚上|中午|凌晨|开会|会议|评审|面试|培训|考试|答辩|体检))"#
    private static let dateNumber = #"(?:[0-9]{1,2}|[零〇一二两三四五六七八九十]{1,3})"#
    private static let monthDay = #"(?<![0-9])(?:[0-9]{4}年\s*)?"# + dateNumber + #"月\s*"# + dateNumber + #"(?:\s*[日号]|(?![0-9]))"#
    private static let isoDate = #"(?<![0-9A-Za-z-])[0-9]{4}-[0-9]{2}-[0-9]{2}(?![0-9A-Za-z-])"#
    private static let datePattern = "大后天|今天|明天|后天|(?:下下|[下本这])?(?:周|星期)[一二三四五六日天]|" + monthDay + "|" + numericDate + "|" + isoDate

    private static let weekdaySuffix = #/^\s*\(\s*(?:本|这)?(?:周|星期)([一二三四五六日天])\s*\)/#

    private static func calendarDate(_ token: String, from today: Date, calendar: Calendar) -> Date? {
        let fields = token.split { $0.isWhitespace || "年月日号.．/-".contains($0) }
        let numbers = fields.compactMap { ClockReading.numberValue(String($0)) }
        guard numbers.count == fields.count, (2...3).contains(numbers.count) else { return nil }
        let month = numbers[numbers.count - 2]
        let day = numbers[numbers.count - 1]
        let base = calendar.dateComponents([.year, .month, .day], from: today)
        guard let y = base.year, let m = base.month, let d = base.day else { return nil }
        let passed = month < m || (month == m && day < d)
        let year = numbers.count == 3 ? numbers[0] : y + (passed ? 1 : 0)
        let parts = DateComponents(year: year, month: month, day: day)
        return parts.isValidDate(in: calendar) ? calendar.date(from: parts) : nil
    }

    // Reassemble a deadline before matching dates. An OCR row can end at
    // "请于2026" or in the middle of a verb. Never join a new sender or list.
    private static func deadlineLines(_ text: String) -> [String] {
        let body = text.replacingOccurrences(of: #"【[^【】]{1,90}公示】"#, with: "", options: .regularExpression)
        var result: [String] = []
        var joining = false
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let boundary = line.isEmpty || line.contains("http") ||
                line.range(of: bullet, options: .regularExpression) != nil ||
                line.range(of: #"^[\p{L}0-9_·-]{1,20}[:：](?!\s*[0-9])"#, options: .regularExpression) != nil
            let starts = line.range(of: #"(?:请(?:大家)?|务必)(?:于|在)\s*(?:[0-9]|今天|明天|后天|明日|今日|周|下周)"#, options: .regularExpression) != nil
            let condition = result.last?.range(of: #"(?:如有异议|若有异议|如有疑问|如需报名)[，,]$"#, options: .regularExpression) != nil
            let newItem = line.range(of: #"^(?:今天|明天|后天|下周|周[一二三四五六日天]|[0-9]{4}年)"#, options: .regularExpression) != nil
            let continues = result.last?.range(of: #"(?:[0-9年月日号时分点:：,，]|之前|前|反馈至|发送至|意见反|反映|提|交材|反馈意|署真实|请|将|填写|提交)$"#, options: .regularExpression) != nil
            if !boundary && ((joining && continues && !starts && !newItem) || (starts && condition)) {
                result[result.count - 1] += line
                joining = true
            } else {
                result.append(line)
                joining = starts
            }
            if boundary || line.range(of: #"[。！？；!?;]$"#, options: .regularExpression) != nil ||
                (result.last?.count ?? 0) > 400 { joining = false }
        }
        return result
    }

    // Formal announcements often wrap mid-sentence, even between a date and its clock.
    // Leave ordinary chat, list items, and new speaker boundaries alone.
    private static func messageLines(_ text: String) -> [String] {
        let joined = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"(?<=小)\h*\n\h*(?=时)|(?<=分)\h*\n\h*(?=钟)"#, with: "", options: .regularExpression)
        let raw = deadlineLines(ScheduleChange.reflow(joined))
        let greeting = #"^(?:各位|全体|亲爱的)(?:同学|老师|家长|师生|同事|员工)们?[:：]\s*"#
        var lines: [String] = []
        var inNotice = false
        for (index, value) in raw.enumerated() {
            var line = value.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { inNotice = false; lines.append(""); continue }
            if line.hasPrefix("【"), let end = line.firstIndex(of: "】"),
               line.contains("定于") || line.contains("将于") {
                line = String(line[line.index(after: end)...])
            }
            if let salutation = line.range(of: greeting, options: .regularExpression) {
                line.removeSubrange(salutation)
                if line.isEmpty { continue }
            }
            // The heading or its date may itself straddle a Vision line break.
            if let last = lines.last, last.hasPrefix("【"), !last.hasSuffix("通知】"), last.count < 80,
               dateToken(normalizeSchedule(last)) == nil,
               normalizeSchedule(last + line).range(of: titledNotice, options: .regularExpression) != nil {
                lines.removeLast()
                line = last + line
            }
            let normalized = normalizeSchedule(line)
            let announcement = line.contains("定于") || line.contains("将于") ||
                normalized.range(of: titledNotice, options: .regularExpression) != nil
            if let last = lines.last, !last.isEmpty,
               last.range(of: #"[。！？；!?;]$"#, options: .regularExpression) == nil,
               normalized.range(of: #"^(?:(?:会议)?时长|预计持续|持续|历时|地点[:在是]|位置[:在是])"#, options: .regularExpression) != nil,
               dateToken(normalized) == nil {
                lines[lines.count - 1] += (last.hasSuffix("，") || last.hasSuffix(",") ? "" : "，") + line
                continue
            }
            let boundary = line.range(of: #"^[\p{L}0-9_·-]{1,20}[:：](?![0-9])"#, options: .regularExpression) != nil ||
                line.range(of: bullet, options: .regularExpression) != nil
            if boundary { inNotice = false }
            let firstClause = line.prefix { !"，。；！？,;!?".contains($0) }
            let weekdayContinuation = normalizeSchedule(line).firstMatch(of: weekdaySuffix) != nil
            if inNotice, line.hasPrefix("欢迎") { inNotice = false }
            if !announcement, let last = lines.last, !last.isEmpty,
               (inNotice || (weekdayContinuation && dateToken(normalizeSchedule(last)) != nil)),
               last.range(of: "[。！？；!?;]$", options: .regularExpression) == nil,
               (weekdayContinuation || dateToken(normalizeSchedule(String(firstClause))) == nil) {
                lines[lines.count - 1] += line
            } else {
                lines.append(line)
            }
            // OCR can wrap in the middle of the venue, presenter and title.
            // Look ahead only for evidence of an activity in this sentence.
            if announcement {
                inNotice = true
            } else if normalizeSchedule(line).range(of: venuePrefix, options: .regularExpression) != nil {
                let nearby = raw[index...].prefix(8).joined().prefix(240).prefix { !"。！；？!?;".contains($0) }
                inNotice = nearby.range(of: hostingVerb, options: .regularExpression) != nil
            }
        }
        return lines
    }

    static func reviewItems(_ text: String, base: Date, capturedAt: Date?) -> [Candidate] {
        var items = parse(text, base: base, capturedAt: capturedAt)
        for index in items.indices where items[index].event || items[index].dated {
            // Registration remains an independent reminder even with a stated deadline.
            if items[index].event || items[index].recruitmentSummary == nil {
                items[index].chooseDelivery(.both)
            }
            if let capturedAt, !items[index].needsDay, !items[index].needsClock,
               items[index].start < capturedAt, items[index].note == nil {
                items[index].note = items[index].deadlineSummary == nil
                    ? "截图时开始时间已过，请核对日期和时间"
                    : "截图时已过截止时间，请核对原通知"
                items[index].uncertain = true
            }
        }
        return items
    }

    static func parse(_ text: String, base: Date, calendar cal: Calendar = .current,
                      capturedAt: Date? = nil) -> [Candidate] {
        if let notice = Recruitment.read(text, base: base, calendar: cal, capturedAt: capturedAt) {
            return notice
        }
        // Read labelled fields before splitting chat into independent requests.
        // A paragraph explaining why an event is held often contains other dates
        // and action words which are not separate commitments.
        var output: [Candidate] = []
        func appendChat(_ part: String) {
            guard !part.isEmpty else { return }
            output += parseChat(part, base: base, calendar: cal, capturedAt: capturedAt)
        }
        if text.contains("时间"), text.contains("地点") {
            let rows = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
            var cursor = 0
            for index in rows.indices where index >= cursor && rows[index].contains("时间") {
                if Task.isCancelled { return [] }
                guard let notice = labelledNotice(rows, at: index, lowerBound: cursor, base: base, calendar: cal) else { continue }
                appendChat(rows[cursor..<notice.range.lowerBound].joined(separator: "\n"))
                if var item = notice.item {
                    item.capturedAt = capturedAt
                    output.append(item)
                }
                cursor = notice.range.upperBound
            }
            appendChat(rows[cursor...].joined(separator: "\n"))
        } else {
            appendChat(text)
        }
        Candidate.refreshDuplicates(&output, calendar: cal)
        return output
    }

    private static func labelledNotice(_ rows: [String], at index: Int, lowerBound: Int,
                                       base: Date, calendar: Calendar) -> (range: Range<Int>, item: Candidate?)? {
        func row(_ i: Int) -> String { rows[i].trimmingCharacters(in: .whitespaces) }
        func preceding(_ i: Int) -> Int? {
            var j = i
            while j > lowerBound {
                j -= 1
                if !row(j).isEmpty { return j }
            }
            return nil
        }
        guard let time = row(index).firstMatch(of: #/^(?:活动|会议|培训|讲座)?时间\s*[:：]\s*(.*)$/#) else { return nil }
        var field = String(time.1)
        var end = index + 1
        // Vision may separate the date, hour and minute across rows.
        while end < rows.count, end <= index + 3 {
            let part = row(end)
            if part.isEmpty { end += 1; continue }
            guard part.range(of: #"^[0-9０-９:：.年月日号周星期一二三四五六七八九十零两今明后天上下午早晚点分半时（）()～~—至到\s-]+$"#,
                             options: .regularExpression) != nil else { break }
            field += " " + part
            end += 1
        }
        guard end < rows.count,
              let place = row(end).firstMatch(of: #/^(?:活动|会议|培训|讲座)?地点\s*[:：]\s*(.+)$/#) else { return nil }
        var location = String(place.1)
        end += 1
        let audience = #"^(?:面向|参加对象|参会对象|面向对象)\s*[:：]"#
        if end + 1 < rows.count, row(end + 1).range(of: audience, options: .regularExpression) != nil,
           row(end).firstMatch(of: #/^[\p{L}0-9-]{1,16}(?:厅|室|楼|馆|场|中心|[0-9])$/#) != nil {
            location += row(end)
            end += 1
        }
        if end < rows.count, row(end).range(of: audience, options: .regularExpression) != nil {
            end += 1
        }
        var length: (String, Int)?
        if end < rows.count {
            let line = normalizeSchedule(row(end))
            if let value = duration(in: line), value.0 == line {
                length = value
                end += 1
            }
        }
        // Only consume a preceding line if it identifies this event. In
        // particular, don't inherit the sender of an independent chat message.
        var start = index
        var title = ""
        var sender: String?
        if let last = preceding(index) {
            var sentence = ""
            for i in stride(from: last, through: max(lowerBound, last - 7), by: -1) {
                var line = row(i)
                if line.isEmpty || (i < last && line.range(of: #"[。！？!?；;]$"#, options: .regularExpression) != nil) { break }
                if let prefix = line.firstMatch(of: #/^([\p{L}][\p{L}0-9_·-]{0,19})[:：]\s*(.+)$/#), isName(String(prefix.1)) {
                    if !title.isEmpty && !prefix.2.hasPrefix("为") { break }
                    sender = String(prefix.1)
                    line = String(prefix.2)
                } else if line.contains("：") || line.contains(":") { break }
                if i == last, let heading = line.firstMatch(of: #/^【([^【】]{2,48})】$/#) {
                    title = String(heading.1)
                    start = i
                    break
                }
                sentence = line + sentence
                if sentence.count > 400 { break }
                if title.isEmpty, let activity = sentence.firstMatch(of: #/(?:开展|举办|召开|举行|组织)\s*([^，,。；;！？!?]{2,48})(?:[，,](?:现已|已)?取消)?[。！!~～]?$/#) {
                    title = String(activity.1)
                    start = i
                }
                if sender != nil || line.hasPrefix("为") {
                    if !title.isEmpty { start = i } else { sender = nil }
                    break
                }
            }
        }
        if ["通知","重要通知","温馨提示"].contains(title) { title = "" }
        if let greeting = preceding(start), row(greeting).range(of: #"^(?:各位|全体|亲爱的).{1,12}(?:好|同学们?)[~～！!:：]*$"#, options: .regularExpression) != nil {
            start = greeting
        }
        if sender == nil, let header = preceding(start), let name = row(header).firstMatch(of: #/^([\p{L}][\p{L}0-9_·-]{0,19})[:：]$/#), isName(String(name.1)) {
            sender = String(name.1)
            start = header
        }
        if end < rows.count, row(end).firstMatch(of: #/^(?:本次)?(?:活动|会议|讲座|培训)(?:已|现已)?取消了?[。！!]?$/#) != nil {
            return (start..<(end + 1), nil)
        }
        let source = rows[start..<end].joined(separator: "\n")
        if source.range(of: #"(?:已|现|活动|培训|会议|讲座)取消|(?:取消|不再?|暂停|暂缓)(?:开展|举办|召开|举行|组织)"#, options: .regularExpression) != nil {
            return (start..<end, nil)
        }
        let clock = normalizeSchedule(field)
            .replacingOccurrences(of: #"\s*:\s*"#, with: ":", options: .regularExpression)
            .replacingOccurrences(of: #"\s*([~至到—–-])\s*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "(?<=" + period + ")\\s+", with: "", options: .regularExpression)
        var item = activityTime(clock, title: title, event: true, base: base, calendar: calendar)
        if let (token, minutes) = length, item.note == nil {
            if (1...1440).contains(minutes), item.minutes == 0 || item.minutes == minutes {
                item.minutes = minutes
                if token.contains("约") || token.contains("预计") { item.estimatedMinutes = minutes }
            } else {
                item.minutes = 0
                item.note = "时长无效或有冲突，请重新选择"
            }
        }
        item.location = location == "待定" ? "" : location
        item.summarized = true
        item.senderName = sender
        item.sourceText = source
        item.uncertain = item.note != nil
        if item.needsClock { item.periodHint = clock.range(of: period, options: .regularExpression).map { String(clock[$0]) } }
        return (start..<end, item)
    }

    private static func parseChat(_ text: String, base: Date, calendar cal: Calendar, capturedAt: Date?) -> [Candidate] {
        var output: [Candidate] = []
        var sender: String?
        var listDay: String?
        var listSender: String?
        let lines = messageLines(text)
        for (position, raw) in lines.enumerated() {
            if Task.isCancelled { return [] }
            var body = raw.trimmingCharacters(in: .whitespaces)
            if body.isEmpty { sender = nil; listDay = nil; continue }
            let numbered = body.range(of: bullet, options: .regularExpression)
            if let numbered {
                body.removeSubrange(numbered)
                if listDay != nil { sender = listSender }
            } else { listDay = nil }
            body = body.replacingOccurrences(of: #"^(?:项目进度同步|工作通知|会议通知|通知|温馨提示|提醒)[:：]\s*"#, with: "", options: .regularExpression)
            // A chat header is metadata. Never use its clock as an appointment.
            let name = #"[\p{L}][\p{L}0-9_.\-·]{0,19}"#
            let time = #"(?:今天\s*)?(?:[01]?[0-9]|2[0-3])[:：][0-5][0-9](?::[0-5][0-9])?"#
            if body.range(of: "^" + time + "$", options: .regularExpression) != nil { continue }
            let explicit = body.hasPrefix("发件人：") || body.hasPrefix("发件人:")
            if explicit { body = String(body.dropFirst(4)).trimmingCharacters(in: .whitespaces) }
            if position + 1 < lines.count,
               let suffix = body.range(of: #"\s+"# + time + "$", options: .regularExpression),
               Self.isName(String(body[..<suffix.lowerBound])) {
                sender = String(body[..<suffix.lowerBound])
                continue
            }
            if let prefix = body.range(of: "^" + name + #"[:：]\s*"#, options: .regularExpression) {
                let token = String(body[prefix].prefix { !":：".contains($0) })
                if Self.isName(token) {
                    sender = token
                    body.removeSubrange(prefix)
                    if body.isEmpty { continue }
                }
            } else if explicit && Self.isName(body) {
                sender = body
                continue
            }
            let header = normalizeSchedule(body)
            if header.range(of: "^(?:" + datePattern + ")(?:的)?(?:日程|安排|计划|待办)(?:如下)?[:：]?$", options: .regularExpression) != nil {
                listDay = dateToken(header)
                listSender = sender
                sender = nil
                continue
            }
            var items = parseBody(body, base: base, calendar: cal, listDay: listDay)
            for index in items.indices {
                items[index].senderName = sender
                items[index].capturedAt = capturedAt
            }
            output.append(contentsOf: items)
            sender = nil
        }
        return output
    }

    private static func isName(_ token: String) -> Bool {
        !token.isEmpty && token.count <= 20 &&
            normalizeSchedule(token).range(of: datePattern + "|原定|微信|聊天记录|群聊|聊天|今天|昨天|刚刚|消息|时间|日程|提醒|会议|开会|安排|通知|提交|报告|确认|联系|完成|备注|标题|上午|下午|晚上|中午|早上|凌晨", options: .regularExpression) == nil
    }

    // Normalize only the parsing copy. Review must still show the verbatim OCR text.
    private static func normalizeSchedule(_ raw: String) -> String {
        var text = raw.folding(options: .widthInsensitive, locale: nil)
        text = text.replacingOccurrences(of: "([今明])([早晚])上?", with: "$1天$2上", options: .regularExpression)
            .replacingOccurrences(of: "([今明后])日(?!期)", with: "$1天", options: .regularExpression)
            .replacingOccurrences(of: "([今明])儿", with: "$1天", options: .regularExpression)
        return text.replacingOccurrences(of: "(今天|明天|后天)一早", with: "$1早上", options: .regularExpression)
    }

    private static func resolveDate(_ dateText: String?, in line: String, today: Date, calendar cal: Calendar)
        -> (day: Date?, weekdayText: String?, conflict: Bool, hint: String?) {
        var weekdayText: String?
        var weekdayMismatch = false
        var day: Date?
        var hint: String?
        if let token = dateText {
            if let offset = ["今天","明天","后天","大后天"].firstIndex(of: token) {
                day = cal.date(byAdding: .day, value: offset, to: today)
            } else if token.contains("月") || token.first?.isNumber == true {
                day = calendarDate(token, from: today, calendar: cal)
                if day == nil { hint = "日期无效，请重新选择" }
            }
            if day != nil || hint != nil {
                // A weekday printed next to the date constrains the year.
                // Never silently roll a Sunday into a Monday next year.
                if let range = line.range(of: token),
                   let suffix = line[range.upperBound...].firstMatch(of: weekdaySuffix),
                   let index = Array("日一二三四五六天").firstIndex(of: Character(String(suffix.1))) {
                    weekdayText = String(suffix.0)
                    let expected = index % 7 + 1
                    if let proposed = day, cal.component(.weekday, from: proposed) != expected {
                        let year = cal.component(.year, from: today)
                        if token.hasSuffix("天") {
                            weekdayMismatch = true
                            hint = "相对日期与星期不一致，请核对日期"
                        } else if cal.component(.year, from: proposed) > year,
                           token.range(of: #"^[0-9]{4}[年./-]"#, options: .regularExpression) == nil,
                           let original = cal.date(byAdding: .year, value: -1, to: proposed),
                           cal.component(.day, from: original) == cal.component(.day, from: proposed),
                           cal.component(.weekday, from: original) == expected {
                            day = original
                        } else {
                            weekdayMismatch = true
                            hint = "日期与星期不一致，请核对年份和日期"
                        }
                    }
                    if let day, day < today, !weekdayMismatch {
                        hint = "按原文星期推算，活动日期已过，请核对年份"
                    }
                }
            } else if let last = token.last, let index = Array("一二三四五六日天").firstIndex(of: last) {
                var delta = min(index, 6) - (cal.component(.weekday, from: today) + 5) % 7
                if token.hasPrefix("下下") { delta += 14 }
                else if token.hasPrefix("下") || (delta < 0 && !token.hasPrefix("本") && !token.hasPrefix("这")) { delta += 7 }
                day = cal.date(byAdding: .day, value: delta, to: today)
            }
        }
        return (day, weekdayText, weekdayMismatch, hint)
    }

    // Parse a labelled time field without asking the free-text intent classifier
    // to interpret the field name. Only the date can be inherited by a second field.
    static func activityTime(_ field: String, title: String, event: Bool, base: Date,
                             calendar cal: Calendar, inherited: Date? = nil) -> Candidate {
        let today = cal.startOfDay(for: base)
        let line = normalizeSchedule(field)
            .replacingOccurrences(of: #"^(\d{1,2}[./]\d{1,2})(?=\(|[上下早晚中]|[0-9]{1,2}:)"#, with:"$1日", options:.regularExpression)
        let token = dateToken(line)
        let resolved = resolveDate(token, in:line, today:today, calendar:cal)
        let day = resolved.day ?? (token == nil ? inherited : nil)
        var clockText = line
        for part in [resolved.weekdayText, token].compactMap({$0}) {
            clockText = clockText.replacingOccurrences(of: part, with:" ")
        }
        let clock = ClockReading.read(clockText, on:day ?? today, calendar:cal)
        var item = Candidate(title:title, event:event, dated:!event, timed:!event && clock?.start != nil,
                             start:clock?.start ?? day ?? today, minutes:event ? clock?.duration ?? 0 : 0, uncertain:true)
        item.needsDay = day == nil || resolved.conflict
        item.needsClock = clock?.start == nil
        item.note = resolved.hint ?? clock?.warning
        return item
    }

    private static func changedItems(_ notice: ScheduleChange.Notice, source: String, today: Date, cal: Calendar) -> [Candidate] {
        let token = dateToken(notice.context)
        let date = resolveDate(token, in: notice.context, today: today, calendar: cal)
        var anchor = date.day ?? today
        var pending: String?
        // A past month/day in an undated notice isn't evidence of next year's schedule.
        if let token, date.weekdayText == nil, cal.component(.year, from: anchor) > cal.component(.year, from: today),
           token.range(of: #"^[0-9]{4}[年./]"#, options: .regularExpression) == nil,
           token.contains("月") || token.first?.isNumber == true {
            pending = token
            if let earlier = cal.date(byAdding: .year, value: -1, to: anchor),
               cal.component(.day, from: earlier) == cal.component(.day, from: anchor) { anchor = earlier }
        }
        func time(_ token: String) -> String {
            guard let value = ClockReading.read(token, on: anchor, calendar: cal)?.start else { return token }
            return String(format: "%02d:%02d", cal.component(.hour, from: value), cal.component(.minute, from: value))
        }
        let updated = notice.changed
        var summary = "\(updated.title)由 \(time(notice.previous)) 调至 \(time(updated.clock))。"
        if let other = notice.other.first(where: { $0.title.hasSuffix(updated.title) && time($0.clock) != time(updated.clock) }) {
            summary += "另列 \(time(other.clock)) \(other.title)，请核对是否为同一场。"
        }
        if notice.cancelled { summary = updated.title + "已取消。" }
        let entries = (notice.cancelled ? [] : [updated]) + notice.other
        var results = notice.preceding.flatMap { parseBody($0, base: today, calendar: cal) }
        results += entries.map { entry -> Candidate in
            let reading = ClockReading.read(entry.clock, on: anchor, calendar: cal)
            var item = Candidate(title: entry.title, event: true, start: reading?.start ?? anchor, uncertain: true)
            item.needsDay = date.day == nil || date.conflict || pending != nil
            item.pendingYear = pending
            item.needsClock = reading?.start == nil
            item.changeSummary = summary
            item.sourceText = source
            item.note = reading?.warning ?? date.hint
            if pending != nil { item.note = "原文未写年份，今年该日期已过，请核对年份。" }
            return item
        }.sorted { $0.start < $1.start }
        for part in notice.remainder {
            results += parseBody(part, base: today, calendar: cal)
        }
        return results
    }

    private static func parseBody(_ text: String, base: Date, calendar cal: Calendar, listDay: String? = nil) -> [Candidate] {
        var result: [Candidate] = []
        let today = cal.startOfDay(for: base)
        if text.contains("原定"), let change = ScheduleChange.read(normalizeSchedule(text)) {
            return changedItems(change, source: text, today: today, cal: cal)
        }
        for clause in clauses(text, listDay: listDay) {
            let raw = clause.source
            if Task.isCancelled { return [] }
            let line = ((clause.inheritedDay ?? "") + normalizeSchedule(raw)).replacingOccurrences(of: "^(?:请)?(?:不要忘记|别忘了|别忘记|不要忘了)", with: "", options: .regularExpression)
                .replacingOccurrences(of: "(?<=[一-龥0-9])\\s+(?=[年月日点分时])", with: "", options: .regularExpression)
                .replacingOccurrences(of: "(?<=上午|下午|中午|早上|晚上|凌晨)\\s+(?=[0-9零一二两三四五六七八九十])", with: "", options: .regularExpression)
                .replacingOccurrences(of: "(?<=[0-9一二三四五六七八九十半分点])\\s*(到|至|[-–—~～])\\s*(?=[0-9一二两三四五六七八九十上下午晚早凌])", with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"(?<=[0-9])\s*:\s*(?=[0-9]{2})"#, with: ":", options: .regularExpression)
            func match(_ pattern: String) -> String? {
                line.range(of: pattern, options: .regularExpression).map { String(line[$0]) }
            }
            guard !line.isEmpty, match("取消|不用|不必|无需|不要|别再|已完成|不再|不去|不开|不交|不发|暂缓|作废") == nil,
                  !line.contains("负责") || line.contains("我负责") else { continue }
            if match("已(?:经)?(?:提交|交了|发给|发送|发到|办完|处理完|结束|完成|取了|开完|确认完)|讨论过了") != nil { continue }
            if match(#"^(?:取件码|提货码|验证码|快递单号|(?:腾讯|飞书|Zoom)?会议(?:号|ID|密码))[:：\s]*[0-9A-Za-z-][0-9A-Za-z\s-]*$|^收到请回复$"#) != nil { continue }
            if match(#"已(?:经)?(?:发布|公布|取件?|签收|领取)(?:了|完毕)?$"#) != nil { continue }
            // Apply intent checks before both the known-activity and generic dated paths.
            if match(#"是否|几点|什么时候|[吗?]$"#) != nil && match("确认|询问|问一下|麻烦|帮我|提醒我|记得") == nil { continue }
            // A negated task is different from a requirement waived after the task.
            if let negation = line.range(of: "不需要|不打算|不想", options: .regularExpression) {
                let preceding = line[..<negation.lowerBound]
                if preceding.range(of: "开会|会议|考试|培训|面试|答辩|上课|参加|提交|交报告|交作业", options: .regularExpression) == nil ||
                    line[negation.upperBound...].hasPrefix("我参加") { continue }
            }
            if match(#"(?:没有|没|不)(?:参加|见面|开会|会议|买|取快递|培训|面试|聚餐|评审|例会)"#) != nil { continue }
            if dateToken(line) == nil, match("^(?:会议号(?:后续|稍后|另行)|.{0,24}可以线上参会|邀请了|现面向.*(?:预约|报名)|如有.*观看|如出现|如需观看|因此请.*按需报名|今后不再)|(?:报名|预约)链接[:：]") != nil { continue }
            let namedEvent = match(#"^.{1,70}?(?:定于|将于).+?(?:举行|举办|召开|开展)[~\s]*$"#) != nil
            let hosted = match("(?:定于|将于).+?(?:举办|举行|召开|开展).+") != nil
            let venueEvent = match(venuePrefix + ".{1,150}?" + hostingVerb + ".+") != nil
            let visit = match(#"(?<![看听遇意不没未再可常预])见\s*(?!面|到|过|闻|解|习)[\p{Han}]{2,5}(?=$|\s|[0-9])"#) != nil
            // Short messages often name an activity without an action verb.
            let activity = "考试|考核|测验|笔试|口试|答辩|上课|补课|讲座|体检|复诊|就诊|比赛|演出|婚礼|聚会|团建|出差|报到|值班|集合"
            if match("(?:没有|没|不|无需|不用|免)(?:去|进行|参加|安排)?(?:" + activity + ")") != nil { continue }
            let appointment = match("(?:" + activity + ")(?!材料|资料|通知|成绩|结果|报告|报名|要求|大纲|安排|复习|费用)") != nil
            // An explicit duration paired with a clock identifies a timed activity
            // even when its name is outside the vocabulary of common events.
            let scheduled = !clause.durations.isEmpty && match(timePrefix) != nil
            let event = scheduled || namedEvent || venueEvent || hosted || appointment || visit || match("开个?会|会议(?!纪要|记录|材料|通知|链接|室)|面试|培训|例会|聚餐|评审|见面|面谈|线上沟通") != nil
            let dateText = match(datePattern)
            let request = dateText != nil && match(#"希望你|麻烦你?|请你|拜托你?|(?:大后天|今天|明天|后天)\s*(?:你)?(?:一定|务必|记着|要(?!下雨|下雪|降温))"#) != nil
            let datedAction = dateText != nil && match("带上|带来|到场|出席|前往|签到|出发|参加|归还|上交|到岗|到公司") != nil
            let deadline = dateText != nil && match(#"^(?:请(?:大家)?|务必)?(?:于|在).{1,48}前.+"#) != nil
            let known = deadline || (dateText != nil && line.contains("报名")) || match("^(?:请|记得)带") != nil || event || request || datedAction || match("发|交|确认|提醒|记得|购买|买|取|联系|回复|报销|完成|整理|准备|预约|办理|缴|检查|跟进|打电话|提交|修改|还款|寄|签|写|做|更新|安排") != nil
            if let segments = ClockReading.splitMeetings(line) {
                let separated = segments[0] + "；" + (dateText ?? "") + segments[1]
                result.append(contentsOf: parseBody(separated, base: base, calendar: cal))
                continue
            }
            let (day, weekdayText, weekdayMismatch, dateHint) = resolveDate(dateText, in: line, today: today, calendar: cal)
            var hint = dateHint
            // Remove the weekday first so “周三十点” cannot become “三十点”.
            let clockText = dateText.map { line.replacingOccurrences(of: $0, with: " ") } ?? line
            let clock = ClockReading.read(clockText, on: day ?? today, calendar: cal)
            // Preserve a dated activity even if its wording is new. A date alone
            // or a casual question is not a task, and uncertain matches need review.
            if !known {
                guard let dayToken = dateText, day != nil,
                      match("天气|下雨|下雪|降温|怎么样|是不是|看见|听见|不见|不考|没考|没有|不参加|[吗呢]$") == nil else { continue }
                var subject = line.replacingOccurrences(of: dayToken, with: "")
                if let token = clock?.token { subject = subject.replacingOccurrences(of: token, with: "") }
                subject = subject.replacingOccurrences(of: "上午|下午|中午|早上|晚上|凌晨", with: "", options: .regularExpression)
                guard subject.filter({ $0.isLetter }).count >= 2 else { continue }
                if hint == nil { hint = "已识别日期，请核对事项内容" }
            }
            let start = clock?.start ?? day ?? today
            let timed = clock?.start != nil
            let approximate = match("有空|最近|下班前|之前|以前|上午|下午|中午|早上|晚上|稍后|月底|周末") != nil && !timed
            let hasDate = day != nil || dateText != nil || clock != nil || approximate
            if hint == nil { hint = clock?.warning }
            if hint == nil && (event || clock != nil) && day == nil { hint = "原文没有明确日期" }
            if hint == nil && event && !timed { hint = "原文没有明确开始时间" }
            if hint == nil && approximate { hint = "请核对截止时间，或关闭截止日期" }
            if match("时区|美国时间|纽约时间|东京时间|UTC|GMT|北京时间|伦敦时间") != nil {
                hint = "请换算为本机时间后核对"
            }
            var duration = clock?.duration ?? 0
            let inline = event ? Self.duration(in: line) : nil
            var lengths = clause.durations
            if let inline { lengths.append(inline) }
            if event, clock?.warning == nil {
                for (_, value) in lengths {
                    guard (1...1440).contains(value), duration == 0 || duration == value else {
                        duration = 0
                        hint = "时长无效或有冲突，请重新选择"
                        break
                    }
                    duration = value
                }
            }
            let correction = match(ScheduleChange.change + "|推迟|延期|延后|改期") != nil
            if correction { hint = "原文有改期，请重新指定日期和时间" }
            var title = line.replacingOccurrences(of: "^(另外|记得|请大家|请|我负责|提醒我)+", with: "", options: .regularExpression)
            for part in [weekdayText, dateText, clock?.token, inline?.0].compactMap({ $0 }) { title = title.replacingOccurrences(of: part, with: "") }
            title = title.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,")))
            if dateText != nil {
                title = title.replacingOccurrences(of: "^(?:在|于)(?=之前|以前|前)|^先(?=交|发|做|去|买)|照常$", with: "", options: .regularExpression)
            }
            title = title.replacingOccurrences(of: "^(之前|以前|前|和|跟|把|提醒我|记得)", with: "", options: .regularExpression)
                .replacingOccurrences(of: "开个会", with: "开会").replacingOccurrences(of: "一下", with: "")
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "，(?:时长|持续)$", with: "", options: .regularExpression)
            if correction, let comma = title.firstIndex(where: { $0 == "," || $0 == "，" }) {
                title = String(title[..<comma])
            }
            if appointment || !known {
                title = title.replacingOccurrences(of: #"^(?:上午|下午|晚上|早上|凌晨|中午)\s*"#, with: "", options: .regularExpression)
            }
            if request {
                title = title.replacingOccurrences(of: #"^(?:希望你|请你|请|麻烦你?|拜托你?|你|记得|记着|一定要?|务必要?|要|[，,\s])+"#, with: "", options: .regularExpression)
                if title.allSatisfy({ "…。.！？!? ".contains($0) }) { title = "" }
            } else if title.isEmpty { title = line }
            // Extract a venue only when the text before the final 见 looks like a place.
            var location = clause.venue
            var guests: String?
            var summarized = false
            if event, line.range(of: titledNotice, options: .regularExpression) != nil,
               let heading = line.firstMatch(of: #/^【([^【】]+)】/#),
               !["通知","重要通知","温馨提示","提醒"].contains(String(heading.1)) {
                title = String(heading.1)
                summarized = true
            } else if namedEvent, let named = title.firstMatch(of: #/^(.+?)(?:定于|将于)\s*(?:早上|上午|中午|下午|晚上|凌晨)?\s*(?:在(.+?))?(?:举行|举办|召开|开展)[~\s]*$/#) {
                title = String(named.1)
                if let place = named.2 { location = String(place) }
                summarized = true
            } else if venueEvent, let parts = title.firstMatch(of: #/^在([^,，]{1,40}?)(?:[,，](.{0,100}?))?(?:举办|举行|召开|开展|组织)\s*(.{1,80})$/#) {
                location = String(parts.1).trimmingCharacters(in: .whitespaces)
                title = String(parts.3)
                summarized = true
                if let organizer = parts.2, let invited = organizer.firstMatch(of: #/(?:邀请)+了?(.+)$/#) {
                    guests = String(invited.1)
                }
            } else if hosted, let activity = title.firstMatch(of: #/^.*?(?:定于|将于)\s*(?:\((?:本|这)?(?:周|星期)[一二三四五六日天]\))?\s*(?:在(.+?))?(?:举办|举行|召开|开展)\s*(.+)$/#) {
                if let place = activity.1 { location = String(place) }
                title = String(activity.2)
                summarized = true
            }
            if location.isEmpty, let place = title.firstMatch(of: #/^在(.{1,24}?)(集合|开会|面试|答辩|上课|考试|体检|复诊|聚餐|见面)$/#) {
                location = String(place.1).trimmingCharacters(in: .whitespaces)
                title = String(place.2)
            }
            if visit, let meeting = title.firstMatch(of: #/^(?:在|去|到|见)?\s*([\p{Han}A-Za-z0-9]{1,16}(?:间|室|厅|馆|楼|店|区|门口|中心|学校|公司))\s*见\s*([\p{Han}]{2,5})$/#) {
                location = String(meeting.1)
                title = "见" + meeting.2
            }
            var deadlineSummary: String?
            if deadline, !correction, let cutoff = line.firstIndex(of: "前") {
                let prefix = clause.condition.isEmpty ? "" : clause.condition + "，"
                var action = String(line[line.index(after: cutoff)...]).trimmingCharacters(in: .whitespaces)
                title = action
                if let verb = action.firstMatch(of: #/^(?:将|把)(.{1,25}?)(反馈|提交|发送|报送|寄送|发)(?:至|到|给|$)/#) {
                    title = String(verb.2) + verb.1
                } else if let target = action.range(of: #"(?:至|到|给)[^ ]+@[^ ]+$"#, options: .regularExpression) {
                    title = String(action[..<target.lowerBound])
                }
                if !clause.requirement.isEmpty { action += "，" + clause.requirement }
                if action == "填写…" {
                    deadlineSummary = "截图末行不完整，请核对并补全填写内容。"
                } else {
                    deadlineSummary = prefix + "请在截止时间前" + action + "。"
                }
                title = prefix + title
            }
            var item = Candidate(title: title, event: event, dated: !event && (hasDate || correction),
                                 timed: !event && clock != nil, start: start, minutes: event ? duration : 0,
                                 uncertain: hint != nil || (!event && hasDate))
            if duration > 0, lengths.contains(where: { $0.0.range(of: "约|预计|左右", options: .regularExpression) != nil }) {
                item.estimatedMinutes = duration
            }
            item.location = location
            item.summarized = summarized
            item.guests = guests
            item.deadlineSummary = deadlineSummary
            item.sourceText = (clause.condition.isEmpty ? "" : clause.condition + "，") + clause.source +
                clause.durations.map { "，" + $0.0 }.joined() + clause.venueSource +
                (clause.requirement.isEmpty ? "" : "，" + clause.requirement)
            item.needsDay = day == nil || correction || weekdayMismatch
            item.needsClock = !timed || correction
            if !timed {
                item.periodHint = match("上午|早上|下午|晚上|中午|凌晨")
                switch item.periodHint {
                case "上午", "早上": item.suggestedHours = [8, 9, 10]
                case "下午": item.suggestedHours = [14, 15, 16]
                case "晚上": item.suggestedHours = [19, 20, 21]
                case "中午": item.suggestedHours = [11, 12, 13]
                case "凌晨": item.suggestedHours = [0, 1, 2]
                default: break
                }
            }
            item.note = hint
            result.append(item)
        }
        return result
    }
}
