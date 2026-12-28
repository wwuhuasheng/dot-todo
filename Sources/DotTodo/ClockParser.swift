import Foundation

/// Parses a local wall clock or an explicit, same-day interval. Never infers an overnight end.
struct ClockReading {
    var token: String
    var start: Date?
    var duration: Int?
    var warning: String?

    private static let marker = "(?:凌晨|早上|上午|中午|下午|晚上)"
    private static let number = "(?<![0-9])(?:[0-9]{1,2}|[零〇一二两三四五六七八九十]{1,3})"
    static let clock = marker + "?" + number + "(?:点(?:半|一刻|三刻|" + number + "分?(?![钟0-9]))?|[:：][0-9]{1,2}(?![0-9]))"
    private static let separator = "(?:到|至|[-–—~～])"

    // Split only independently titled intervals. A list of alternative times
    // without a separate action must stay together for explicit review.
    static func splitMeetings(_ line: String) -> [String]? {
        let interval = clock + separator + clock
        guard let one = line.range(of: interval, options: .regularExpression),
              let two = line.range(of: interval, options: .regularExpression, range: one.upperBound..<line.endIndex)
        else { return nil }
        let action = "开个?会|会议|面试|培训|例会|评审|见面|面谈"
        let between = String(line[one.upperBound..<two.lowerBound])
        guard between.range(of: action, options: .regularExpression) != nil,
              line[two.upperBound...].range(of: action, options: .regularExpression) != nil,
              between.range(of: "天|周|星期|月|日|号|改|取消|或", options: .regularExpression) == nil,
              line[two.upperBound...].range(of: clock, options: .regularExpression) == nil
        else { return nil }
        let first = String(line[..<two.lowerBound]).replacingOccurrences(of: "(然后|再|并且|和)$", with: "", options: .regularExpression)
        return [first, String(line[two.lowerBound...])]
    }

    static func read(_ line: String, on date: Date, calendar: Calendar) -> ClockReading? {
        guard let range = line.range(of: clock, options: .regularExpression) else { return nil }
        let first = String(line[range])
        let rest = String(line[range.upperBound...])
        let endRange = rest.range(of: "^" + separator + clock, options: .regularExpression)
        let token = first + (endRange.map { String(rest[$0]) } ?? "")
        guard let begin = dateValue(first, on: date, calendar: calendar) else {
            return ClockReading(token: token, warning: "开始时间无效，请设置本地时间")
        }
        var reading = ClockReading(token: token, start: begin)
        if let endRange {
            var second = String(rest[endRange].dropFirst())
            // 下午三点到四点半 inherits the period. A 24-hour clock stays explicit.
            if second.range(of: "^" + marker, options: .regularExpression) == nil,
               let prefix = first.range(of: "^" + marker, options: .regularExpression),
               let hour = numberValue(String(second.prefix { !"点:：".contains($0) })),
               hour < 12 || (hour == 12 && first[prefix] == "晚上") {
                second = String(first[prefix]) + second
            }
            guard let end = dateValue(second, on: date, calendar: calendar), end > begin else {
                reading.warning = "结束时间无效或不晚于开始时间，请重新选择时长"
                return reading
            }
            if String(rest[endRange.upperBound...]).range(of: clock, options: .regularExpression) != nil {
                reading.warning = "识别到多个时间段，请分行录入"
            } else {
                reading.duration = Int(end.timeIntervalSince(begin) / 60)
            }
        } else if rest.range(of: clock, options: .regularExpression) != nil {
            reading.warning = "识别到多个时间，请核对或分行录入"
        }
        return reading
    }

    static func numberValue(_ text: String) -> Int? {
        if let n = Int(text) { return n }
        let digits = ["零":0, "〇":0, "一":1, "二":2, "两":2, "三":3, "四":4,
                      "五":5, "六":6, "七":7, "八":8, "九":9]
        if let n = digits[text] { return n }
        if text.count == 2, text.hasPrefix("零") || text.hasPrefix("〇") {
            return digits[String(text.dropFirst())]
        }
        let parts = text.components(separatedBy: "十")
        guard parts.count == 2, let tens = parts[0].isEmpty ? 1 : digits[parts[0]],
              let ones = parts[1].isEmpty ? 0 : digits[parts[1]] else { return nil }
        return tens * 10 + ones
    }

    private static func dateValue(_ text: String, on day: Date, calendar: Calendar) -> Date? {
        let period = text.range(of: "^" + marker, options: .regularExpression).map { String(text[$0]) } ?? ""
        let pieces = text.dropFirst(period.count).split(omittingEmptySubsequences: false) { "点:：".contains($0) }
        guard pieces.count == 2, var hour = numberValue(String(pieces[0])), hour < 24 else { return nil }
        let suffix = String(pieces[1])
        let fixed = ["":0, "半":30, "一刻":15, "三刻":45]
        if !text.contains("点") && suffix.count != 2 { return nil }
        guard let minute = fixed[suffix] ?? numberValue(String(suffix.prefix { $0 != "分" })), minute < 60 else { return nil }
        if ["凌晨","早上","上午"].contains(period) && hour > 12 { return nil }
        if ["下午","晚上"].contains(period) && (1...11).contains(hour) { hour += 12 }
        if period == "中午" {
            if (1...2).contains(hour) { hour += 12 }
            guard (11...14).contains(hour) else { return nil }
        }
        // 今晚十二点 ends today, while 今天凌晨十二点 starts it.
        var clockDay = day
        if period == "晚上", hour == 12 {
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            clockDay = tomorrow
            hour = 0
        }
        if period == "凌晨" && hour == 12 { hour = 0 }
        guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: clockDay),
              calendar.isDate(date, inSameDayAs: clockDay),
              calendar.component(.hour, from: date) == hour,
              calendar.component(.minute, from: date) == minute else { return nil }
        return date
    }
}
