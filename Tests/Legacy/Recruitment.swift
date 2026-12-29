import Foundation

/// Section labels scope the dates and actions. A numbered list of qualifications
/// or project goals describes the team, not the recipient's personal commitments.
enum Recruitment {
    static func read(_ text: String, base: Date, calendar: Calendar, capturedAt: Date?) -> [Candidate]? {
        guard text.contains("【") else { return nil }
        // Keep a later, independent chat message out of the recruiting card.
        let rows = text.components(separatedBy: .newlines)
        let boundary = rows.firstIndex { row in
            row.range(of: #"(?i)(QQ|电话|微信|邮箱)\s*[:：]?\s*[A-Za-z0-9_.@\-]{5,64}"#, options:.regularExpression) != nil
        }
        let fieldBoundary = rows.firstIndex { row in
            row.contains("【活动时间】") || row.contains("【服务时间】")
        }
        let nextMessage = fieldBoundary.flatMap { i in
            rows.indices.dropFirst(i + 1).first { j in
                rows[j].range(of: #"^\s*(?:【(?:招募|志愿者招募|实践队名)】|[\p{L}]{1,10}[:：](?:今天|明天|后天|周|下周))"#, options: .regularExpression) != nil
            }
        }
        let split = nextMessage ?? boundary.flatMap { i in
            rows.indices.dropFirst(i+1).first { j in
                rows[j].range(of: #"^\s*(?:【(?:实践队名|团队名称|队伍名称)】|今天|明天|后天|周[一二三四五六日天]|下周|[\p{L}]{1,8}[:：](?:今天|明天|后天|周|下周))"#, options:.regularExpression) != nil
            }
        } ?? rows.count
        let source = rows.prefix(split).joined(separator: "\n")
        let compact = source.folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: #"[\s\\]+"#, with: "", options: .regularExpression)
        var fields: [String:String] = [:]
        for part in compact.split(separator: "【", omittingEmptySubsequences: false).dropFirst() {
            guard let end = part.firstIndex(of: "】") else { continue }
            let key = String(part[..<end])
            fields[key] = String(part[part.index(after: end)...]).trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        }
        func includingRemaining(_ first: [Candidate]) -> [Candidate] {
            guard split < rows.count else { return first }
            let remaining = rows.dropFirst(split).joined(separator: "\n")
            var all = first + MessageParser.parse(remaining, base:base, calendar:calendar, capturedAt:capturedAt)
            Candidate.refreshDuplicates(&all, calendar:calendar)
            return all
        }
        if let items = activity(fields, source:source, base:base, calendar:calendar, capturedAt:capturedAt) {
            return includingRemaining(items)
        }
        guard let team = fields["实践队名"] ?? fields["队伍名称"] ?? fields["团队名称"], !team.isEmpty,
              let schedule = fields["实践时间"] ?? fields["活动时间"],
              let requirements = fields["招募要求"] ?? fields["招募对象"] ?? fields["招募条件"] else { return nil }

        let title: String
        if let topic = team.firstMatch(of: #/[“「《"]([^”」》"]{2,40})[”」》"]/#) {
            let name = String(topic.1).replacingOccurrences(of: ",", with: "，")
            title = "“" + name + "”" + (team.hasSuffix("实践团") ? "实践团" : "")
        } else {
            title = String(team.prefix(45))
        }
        let area = fields["实践地点"] ?? fields["活动地点"] ?? ""
        let venue = String(area.prefix { !",。;拟".contains($0) })
        let info = fields["实践概述"] ?? fields["项目简介"] ?? ""
        let topics = ["工业视觉缺陷检测","智慧养殖","文化设计","乡村振兴","社区服务","支教","生态保护"].filter(info.contains)
        let focus = topics.isEmpty ? String(info.prefix { !",。;".contains($0) }.prefix(48)) : topics.joined(separator: "、")
        let count = compact.firstMatch(of: #/(?:预计|计划|拟)?招募[0-9一二三四五六七八九十两]+[名人](?:队员)?/#)
        let groups = [
            ("算法", ["计算机视觉","深度学习","Python"]), ("开发", ["Web","小程序","前后端"]),
            ("调研", ["访谈","企业走访"]), ("影像", ["摄影","视频剪辑"]), ("设计", ["UI设计","海报","绘画"]),
            ("写作", ["论文","新闻报道"]), ("答辩", ["答辩","路演"]), ("自媒体", ["自媒体","公众号"])
        ]
        let skills = groups.compactMap { label, words in words.contains(where: requirements.contains) ? label : nil }
        var brief = [count.map { String($0.0) }, focus.isEmpty ? nil : "实践方向包括" + focus].compactMap { $0 }
        if !skills.isEmpty {
            let suffix = requirements.contains("任意") && requirements.contains("优先") ? "任一方向有经验者优先" : "等相关经验"
            brief.append(skills.joined(separator: "、") + "，" + suffix)
        }
        if let places = area.firstMatch(of: #/拟涉及([^,。;]{1,36}?)及周边/#) {
            brief.insert("拟走访" + venue + String(places.1) + "等地", at: 0)
        }
        let offline = (schedule.components(separatedBy: "线下实践:").last ?? schedule)
            .prefix { !"。;,".contains($0) }
        let range = days(String(offline), base: base, calendar: calendar)
        var trip = Candidate(title: title + " · 线下实践", event: true, start: range?.start ?? base, uncertain: true)
        trip.location = venue
        trip.allDay = true
        trip.allDayCount = range?.count ?? 1
        trip.needsClock = true
        trip.needsDay = range == nil
        trip.sourceText = source
        trip.capturedAt = capturedAt
        trip.summarized = true
        trip.recruitmentSummary = brief.isEmpty ? team : brief.joined(separator: "。") + "。"
        if range == nil {
            trip.note = "线下日期不完整或有冲突，请核对起止日期。"
        } else {
            let status = offline.contains("暂定") || offline.contains("拟定") ? "日期暂定，" : ""
            trip.note = status + (range?.inferred == true ? "年份按消息日期推算，请核对。" : "请核对线下实践日期。")
        }

        var items = [trip]
        if !compact.contains("报名已截止") && !compact.contains("招募已结束") &&
            (compact.contains("报名") || compact.contains("请联系") || fields["联系方式"] != nil) {
            var signup = Candidate(title: "咨询报名 · " + title)
            signup.sourceText = source
            signup.capturedAt = capturedAt
            if let contact = compact.firstMatch(of: #/(?i)(?:QQ|微信|电话|邮箱):?[A-Za-z0-9_@.\-]{5,64}/#) {
                signup.reminderNote = String(contact.0).replacingOccurrences(of: ":", with: " ")
            }
            // Only an explicitly labelled registration deadline can date this reminder.
            let deadline = compact.firstMatch(of: #/报名截止(?:时间|日期)?】?:?([^。;,【]{1,28})/#)
            if let deadline {
                let value = String(deadline.1)
                let parsed = MessageParser.parse("请于" + value + "前报名", base:base, calendar:calendar)
                if let limit = parsed.first, parsed.count == 1, !limit.needsDay {
                    signup.dated = true
                    signup.timed = !limit.needsClock
                    signup.start = limit.start
                }
                signup.uncertain = true
                signup.recruitmentSummary = "原文报名截止时间为" + value + "，请核对。"
            } else {
                signup.recruitmentSummary = "有意向再联系团队。未注明报名截止时间。"
            }
            items.append(signup)
        }
        return includingRemaining(items)
    }

    // Unlike a team profile, a volunteer posting often has a short heading,
    // an activity interval and a separate rendezvous. Keep each clock scoped.
    private static func activity(_ fields: [String:String], source: String, base: Date,
                                 calendar cal: Calendar, capturedAt: Date?) -> [Candidate]? {
        guard let schedule = fields["活动时间"] ?? fields["服务时间"],
              fields["实践队名"] == nil, fields["团队名称"] == nil, fields["队伍名称"] == nil,
              fields["集合时间"] != nil || fields["招募"] != nil || fields["活动名称"] != nil ||
              fields["志愿者招募"] != nil else { return nil }
        let heading = fields["活动名称"] ?? fields["招募"] ?? fields["志愿者招募"] ?? ""
        let prefix = heading.firstMatch(of: #/^((?:\d{4}[年.\/])?\d{1,2}[月.\/]\d{1,2}[日号]?)(?:\([本这]?(?:周|星期)[一二三四五六日天]\))?/#)
        let title = String(heading.dropFirst(prefix?.0.count ?? 0)).trimmingCharacters(in: CharacterSet(charactersIn: ":-,·"))
        if schedule.contains("取消") || title.contains("取消") { return [] }
        let fallback = prefix.flatMap { match -> Date? in
            let date = MessageParser.activityTime(String(match.0), title:title, event:true, base:base, calendar:cal)
            return date.needsDay ? nil : date.start
        }
        var activity = MessageParser.activityTime(schedule, title:title, event:true, base:base, calendar:cal, inherited:fallback)
        if let fallback, !activity.needsDay, !cal.isDate(fallback, inSameDayAs: activity.start) {
            activity.needsDay = true
            activity.note = "标题和活动时间中的日期不一致，请核对。"
        }
        activity.location = fields["活动地点"] ?? fields["服务地点"] ?? ""
        var description: [String] = []
        if !activity.location.isEmpty { description.append("活动地点为" + activity.location) }
        if let count = fields["招募人数"] ?? fields["人数"], !count.isEmpty { description.append("招募" + count) }
        let place = fields["集合地点"] ?? ""
        let meetup = fields["集合时间"]
        if meetup == nil && !place.isEmpty { description.append("在" + place + "集合") }
        if activity.minutes > 0 { description.append("时长 \(activity.minutes) 分钟") }
        if description.isEmpty { description.append("请核对活动安排") }
        activity.recruitmentSummary = description.joined(separator:"，") + "。"
        var items = [activity]
        if let meetup, !meetup.isEmpty, !meetup.contains("取消") {
            let day = activity.needsDay ? nil : cal.startOfDay(for:activity.start)
            var reminder = MessageParser.activityTime(meetup, title:title.isEmpty ? "集合" : "集合 · " + title,
                                                      event:false, base:base, calendar:cal, inherited:day)
            reminder.location = place
            if !reminder.needsDay, !activity.needsDay, !reminder.needsClock, !activity.needsClock,
               reminder.start > activity.start, reminder.note == nil {
                reminder.note = "集合时间晚于活动开始时间，请核对。"
            }
            var detail = place.isEmpty ? "请核对集合地点。" : "在" + place + "集合。"
            if let route = fields["路线"] ?? fields["交通路线"], !route.isEmpty {
                if route.range(of: #"(?:下车|步行到达|门口|站|[。！])$"#, options:.regularExpression) != nil {
                    detail += route
                } else {
                    detail += "路线可能不完整，请核对原图。"
                }
            }
            reminder.recruitmentSummary = detail
            items.append(reminder)
        }
        let header = source.prefix { $0 != "【" }
        let sender = header.firstMatch(of: #/(?:管理员|群主)[\t ]+([^\n\t]{1,32})\s*$/#).map { String($0.1) }
        for i in items.indices {
            items[i].sourceText = source
            items[i].senderName = sender
            items[i].capturedAt = capturedAt
            items[i].summarized = true
            if let stamp = capturedAt, !items[i].needsDay, !items[i].needsClock, items[i].note == nil {
                let end = items[i].start.addingTimeInterval(Double(items[i].minutes) * 60)
                if end < stamp {
                    items[i].note = items[i].event ? "截图时活动时间已过，请核对日期。" : "截图时集合时间已过，请核对日期。"
                }
            }
        }
        return items
    }

    private static func days(_ value: String, base: Date, calendar cal: Calendar)
        -> (start: Date, count: Int, inferred: Bool)? {
        let pattern = #/^(?:线下(?:实践|活动)?:?)?(?:暂定|预计|拟定)?(?:为|于|:)?(?:(\d{4})[年.\/])?(\d{1,2})[月.\/](\d{1,2})[日号]?(?:[-—–~至到](?:(\d{4})[年.\/])?(?:(\d{1,2})[月.\/])?(\d{1,2})[日号]?)?$/#
        guard let match = value.wholeMatch(of: pattern), let month = Int(match.2), let day = Int(match.3) else { return nil }
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            let parts = DateComponents(year: y, month: m, day: d)
            return parts.isValidDate(in: cal) ? cal.date(from: parts) : nil
        }
        let endMonth = match.5.flatMap { Int($0) } ?? month
        let endDay = match.6.flatMap { Int($0) } ?? day
        let year = match.1.flatMap { Int($0) } ?? cal.component(.year, from: base)
        let endYear = match.4.flatMap { Int($0) } ?? year + (endMonth < month ? 1 : 0)
        guard var start = date(year, month, day), var end = date(endYear, endMonth, endDay) else { return nil }
        if match.1 == nil, match.4 == nil, end < cal.startOfDay(for: base) {
            guard let nextStart = date(year + 1, month, day),
                  let nextEnd = date(endYear + 1, endMonth, endDay) else { return nil }
            start = nextStart
            end = nextEnd
        }
        guard let offset = cal.dateComponents([.day], from: start, to: end).day, (0...365).contains(offset) else { return nil }
        return (start, offset + 1, match.1 == nil)
    }
}
