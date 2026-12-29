import Foundation

/// Reassemble one rescheduling notice, without joining separate speakers or paragraphs.
enum ScheduleChange {
    // 提前到场 and 提前到达 are arrival instructions, not a replacement time.
    static let change = #"(?:调整至|调整为|调至|调到|改至|改到|改为|推迟至|提前至|推迟到|提前到(?!场|达|岗|校|店|会|\s*$))"#
    static func reflow(_ text: String) -> String {
        guard text.contains("原") else { return text }
        var output: [String] = []
        var block: [String] = []
        func flush() {
            let joined = block.joined()
            if joined.contains("原定"), joined.range(of: change, options: .regularExpression) != nil {
                output.append(joined)
            } else {
                output.append(contentsOf: block)
            }
            block.removeAll(keepingCapacity: true)
        }
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
                output.append("")
                continue
            }
            // A completed notice must not consume an unrelated task on the next line.
            if let last = block.last, last.range(of: "[。！？!?]$", options: .regularExpression) != nil,
               last.range(of: "冲突|原因|调整|如下", options: .regularExpression) == nil,
               line.range(of: #"^(?:上午|下午|中午|晚上|早上|[0-9一二两三四五六七八九十]|原定)"#, options: .regularExpression) == nil {
                flush()
            }
            let speaker = line.range(of: #"^[\p{L}_·-][\p{L}0-9_·-]{0,19}(?<![0-9])[:：]"#, options: .regularExpression) != nil
            let separateDay = line.range(of: #"^(?:今天|明天|后天|下周|下星期|[0-9]{4}年|[0-9]{1,2}月)"#, options: .regularExpression) != nil
            let continuation = block.last?.range(of: #"(?:因|于|】|[0-9])\s*$"#, options: .regularExpression) != nil
            if speaker || (separateDay && !continuation) || (line.contains("原定") && block.contains(where: { $0.contains("原定") })) {
                flush()
            }
            if line.range(of: #"^[\p{L}0-9_·-]{1,20}\s+\d{1,2}[:：]\d{2}$"#, options: .regularExpression) != nil {
                flush()
                output.append(line)
                continue
            }
            block.append(line)
        }
        flush()
        return output.joined(separator: "\n")
    }

    struct Entry {
        let title: String
        let clock: String
    }
    struct Notice {
        let context: String
        let preceding: [String]
        let previous: String
        let changed: Entry
        var cancelled = false
        var other: [Entry]
        var remainder: [String]
    }

    // Match the relation before splitting a notice into independent actions.
    // Only the replacement time is eligible for a candidate.
    static func read(_ text: String) -> Notice? {
        guard text.contains("原定") else { return nil }
        let line = text.replacingOccurrences(of: #"(?<=[0-9])\s*:\s*(?=[0-9])"#, with: ":", options: .regularExpression)
        guard let marker = line.range(of: "原定"),
              let transition = line.range(of: change, options: .regularExpression, range: marker.upperBound..<line.endIndex)
        else { return nil }
        let original = String(line[marker.upperBound..<transition.lowerBound])
        guard original.count <= 90, !original.contains("。"),
              let oldTime = original.range(of: ClockReading.clock, options: .regularExpression) else { return nil }
        let title = original[oldTime.upperBound...]
            .replacingOccurrences(of: #"^\s*(?:开始|进行|举行|举办|召开)?的?\s*|[，,、\s]+(?:现|现已|已)?$"#, with: "", options: .regularExpression)
        let rest = String(line[transition.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, title.count <= 36, !title.contains("取消"),
              let replacement = rest.range(of: "^" + ClockReading.clock, options: .regularExpression)
        else { return nil }
        let after = rest[replacement.upperBound...].components(separatedBy: CharacterSet(charactersIn: "。；;！!，,"))
        guard let suffix = after.first, suffix.range(of: #"^\s*(?:进行|举行|开始|上课|召开)?\s*$"#, options: .regularExpression) != nil else { return nil }
        let prefix = line[..<marker.lowerBound].components(separatedBy: CharacterSet(charactersIn: "。；;！!"))
        var preceding: [String] = []
        var context = prefix.last ?? ""
        for sentence in prefix.dropLast() where !sentence.isEmpty {
            if sentence.range(of: "冲突|时间调整|因故|另有安排", options: .regularExpression) != nil {
                context = sentence + context
            } else if !sentence.hasPrefix("【") && !sentence.hasPrefix("@") {
                preceding.append(sentence)
            }
        }
        var notice = Notice(context: context + original[..<oldTime.lowerBound], preceding: preceding,
                            previous: String(original[oldTime]),
                            changed: Entry(title: title, clock: String(rest[replacement])), other: [], remainder: [])
        for raw in after.dropFirst() {
            let part = raw.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { continue }
            if part.range(of: #"^(?:临时|又)?(?:取消|作废|不办)了?$"#, options: .regularExpression) != nil {
                if notice.other.isEmpty { notice.cancelled = true } else { notice.other.removeLast() }
                continue
            }
            if let time = part.range(of: "^" + ClockReading.clock, options: .regularExpression) {
                let name = part[time.upperBound...].replacingOccurrences(of: #"^\s*(?:开始|进行|举行|召开|举办|安排)\s*"#, with: "", options: .regularExpression)
                if !name.isEmpty, name.count <= 40, name.range(of: ClockReading.clock, options: .regularExpression) == nil,
                   name.range(of: "取消|不再|不参加|改期|延期|是否|[吗?？]", options: .regularExpression) == nil {
                    notice.other.append(Entry(title: name, clock: String(part[time])))
                }
            } else if part.range(of: #"^(?:@|具体安排|安排如下|请各位|请大家按时|请准时)"#, options: .regularExpression) == nil {
                notice.remainder.append(part)
            }
        }
        return notice
    }
}
