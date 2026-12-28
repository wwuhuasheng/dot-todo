import Foundation
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 28800)!
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 18))!
var items = Candidate.examples(now: now, calendar: calendar)
precondition(items.count == 3 && items.filter(\.included).count == 1)
precondition(calendar.component(.year, from: items[0].start) == 2027)
precondition(calendar.component(.hour, from: items[0].start) == 15)
precondition(calendar.component(.weekday, from: items[1].start) == 6)
items[0].selected = true
precondition(items[0].included)
items[0].minutes = 30
precondition(items[0].included)
items[1].selected = true
precondition(!items[1].included)
items[1].uncertain = false
precondition(items.allSatisfy(\.included))
items[2].title = "   "
precondition(!items[2].included)
print("Candidate checks passed")

precondition(!items[2].selected)
items[2].title = "预算"
precondition(!items[2].included)
items[2].dated = true
precondition(items[2].uncertain && !items[2].timed)
items[2].uncertain = false
items[2].selected = true
items[2].timed = true
precondition(!items[2].selected && items[2].issue == "请确认日期和时间")
items[2].uncertain = false
items[2].selected = true
items[2].start.addTimeInterval(3600)
precondition(items[2].uncertain && !items[2].selected)
items[2].dated = false
precondition(!items[2].timed && items[2].issue == nil)
items[0].event = false
precondition(!items[0].selected && items[0].minutes == 0 && items[0].issue == nil)
items[0].event = true
precondition(items[0].issue == "请确认日期和时间")
items[0].minutes = 45
precondition(items[0].uncertain)
let friday = items[1].start
let next = Candidate.examples(now: friday, calendar: calendar)
precondition(calendar.dateComponents([.day], from: friday, to: next[1].start).day == 7)
print("Review transitions passed")

let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10))!
func parse(_ text: String) -> [Candidate] {
    MessageParser.parse(text, base: monday, calendar: calendar)
}
let sample = parse("小林，明天下午三点和供应商开个会，周五之前把修改后的方案发给我，另外记得跟财务确认一下预算。")
precondition(sample.count == 3 && sample.allSatisfy { !$0.selected })
precondition(sample[0].event && sample[0].minutes == 0 && !sample[0].uncertain)
precondition(calendar.component(.hour, from: sample[0].start) == 15)
precondition(calendar.component(.day, from: sample[0].start) == 22)
precondition(calendar.component(.day, from: sample[1].start) == 25 && sample[1].uncertain)
precondition(!sample[2].dated && sample[2].title.contains("财务"))
precondition(parse("不用交报告了，会议也取消了").isEmpty)
precondition(parse("小李负责报价，我负责发合同").count == 1)
precondition(parse("2月30日提交报告")[0].note != nil)
precondition(parse("明天25:00开会")[0].uncertain)
precondition(parse("明天下午开会，之前发材料").allSatisfy(\.uncertain))
precondition(parse("买牛奶，买牛奶")[1].duplicate)
precondition(parse("下周一09:30开会30分钟")[0].minutes == 30)
let newYear = MessageParser.parse("明天提醒我缴费", base: now, calendar: calendar)[0]
precondition(calendar.component(.year, from: newYear.start) == 2027)
print("Parser checks passed")

let interval = parse("明天下午三点到四点半开会")[0]
precondition(interval.minutes == 90 && interval.title == "开会" && !interval.uncertain)
precondition(parse("明天09:10–09:50面试")[0].minutes == 40)
precondition(parse("周五上午十点一刻到十一点评审")[0].minutes == 45)
precondition(parse("今天下午两点三十分至四点开会")[0].minutes == 90)
precondition(parse("明天15:00-14:30开会")[0].minutes == 0)
precondition(parse("明天15:00-16:00开会30分钟")[0].minutes == 0)
precondition(parse("明天上午十点开会20分钟")[0].minutes == 20)
var incomplete = parse("明天下午开会一小时")[0]
incomplete.selected = true
incomplete.uncertain = false
precondition(incomplete.missingClock && !incomplete.included && !incomplete.missingDay)
incomplete.chooseDay(incomplete.start)
precondition(incomplete.missingClock)
incomplete.chooseClock(interval.start)
precondition(!incomplete.missingClock && incomplete.uncertain && !incomplete.selected)
incomplete.uncertain = false
incomplete.selected = true
precondition(incomplete.included)
var badDay = parse("2月30日15:00发合同")[0]
badDay.uncertain = false
badDay.selected = true
precondition(badDay.missingDay && !badDay.included)
badDay.chooseClock(badDay.start)
precondition(badDay.missingDay)
badDay.dated = false
precondition(badDay.issue == nil && !badDay.timed)
var copy = parse("买牛奶，买牛奶")[1]
precondition(copy.duplicate && !copy.dated && !copy.timed)
copy.selected = true
precondition(!copy.included)
copy.duplicate = false
precondition(copy.included && !copy.dated)
print("Time range and confirmation checks passed")

let wed = parse("周三十点到十一点半开会")[0]
precondition(wed.minutes == 90 && calendar.component(.hour, from: wed.start) == 10)
precondition(calendar.component(.weekday, from: wed.start) == 4)
precondition(parse("明天下午开会")[0].suggestedHours == [14, 15, 16])
precondition(parse("明天上午开会")[0].missingClock)
precondition(parse("明天上午九点半开会一小时")[0].suggestedHours.isEmpty)
print("Weekday and suggested time checks passed")

var regressions = [String]()
func check(_ input: String, _ test: ([Candidate]) -> Bool) {
    if !test(parse(input)) { regressions.append(input) }
}
check("明天九点到十点开会，取消了") { $0.isEmpty }
check("明天下午三点开会一小时，算了不开了") { $0.isEmpty }
check("明天下午三点开会一小时，改到五点") { $0.count == 1 && $0[0].missingClock && $0[0].issue != nil }
check("买牛奶，会议取消了") { $0.count == 1 && $0[0].title == "买牛奶" }
check("明天中午十一点半开会一小时") { $0.count == 1 && calendar.component(.hour, from: $0[0].start) == 11 }
check("明天下午3点开会一个半小时") { $0.count == 1 && $0[0].minutes == 90 && $0[0].title == "开会" }
check("明天9点开会1小时30分钟") { $0.count == 1 && $0[0].minutes == 90 && $0[0].title == "开会" }
check("明天下午三点半开会一个小时") { $0.first?.minutes == 60 }
check("明天上午9点到10点开会下午3点到4点评审") {
    $0.count == 2 && $0.map(\.title) == ["开会","评审"] && $0.map(\.minutes) == [60,60]
        && calendar.component(.hour, from: $0[1].start) == 15 && calendar.isDate($0[0].start, inSameDayAs: $0[1].start)
}
check("明天 下午 3 点 - 4 点 开会") { $0.count == 1 && $0[0].minutes == 60 && calendar.component(.hour, from: $0[0].start) == 15 }
check("明天9点到10点或15点到16点开会") { $0.count == 1 && $0[0].issue != nil }
check("发送 Planning 文档\n买牛奶") { $0.map(\.title) == ["发送 Planning 文档","买牛奶"] }
check("下下周一上午九点开会一小时") { $0.count == 1 && calendar.dateComponents([.day], from: calendar.startOfDay(for:monday), to:$0[0].start).day == 14 }
check("把会议纪要发给我") { $0.count == 1 && !$0[0].event }
check("请不要忘记交报告") { $0.first?.title == "交报告" }
check("明天发送 Project A 文档") { $0.first?.title.contains("Project A") == true }
check("明天9点到10点开会，后天9点到10点开会") { $0.count == 2 && !$0[1].duplicate }
for phrase in ["12.25号12点开会", "12.25 12:00开会", "12．25日12点开会", "12/25 12点开会",
               "2026.12.25号12点开会", "12月25号12点开会", "12.25号，12点开会"] {
    check(phrase) { rows in
        guard let meeting = rows.first else { return false }
        return rows.count == 1 && meeting.cleanTitle == "开会" && !meeting.missingDay && !meeting.missingClock
            && meeting.note == nil && meeting.issue == nil && meeting.minutes == 0
            && meeting.start == calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))
    }
}
check("2.30号下午3点开会") { $0.first?.missingDay == true && $0.first?.note?.contains("日期无效") == true }
check("确认预算12.25元") { $0.first?.dated == false }
check("更新v1.2版本") { $0.first?.dated == false }
check("明天，下午三点开会") { $0.first?.cleanTitle == "开会" && $0.first?.missingDay == false && calendar.component(.day, from:$0[0].start) == 22 }
check("后天12点开会") { !$0[0].missingDay && calendar.component(.day, from:$0[0].start) == 23 }
check("明天开会") { !$0[0].missingDay && $0[0].missingClock }
let afterNewYear = MessageParser.parse("后天12点开会", base: now, calendar: calendar)[0]
precondition(!afterNewYear.missingDay && afterNewYear.start == calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 12)))
let christmas = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 13, minute: 9, second: 56))!
let nextMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26))!
for phrase in ["希望你明天要带上门禁卡", "希望你明天要…"] {
    let rows = MessageParser.parse(phrase, base: christmas, calendar: calendar)
    if rows.count != 1 || rows[0].missingDay || rows[0].start != nextMorning || !rows[0].dated ||
        rows[0].timed || rows[0].included || rows[0].cleanTitle != (phrase.hasSuffix("…") ? "" : "带上门禁卡") {
        regressions.append(phrase)
    }
}
check("希望你明天不要迟到") { $0.isEmpty }
check("明天天气很好") { $0.isEmpty }
check("提交报告 13:05") { $0.count == 1 && $0[0].senderName == nil && $0[0].timed }
check("小林：希望你明天要带上门禁卡\n小周：后天上午十点开会") {
    $0.map(\.senderName) == ["小林", "小周"] && $0.map(\.cleanTitle) == ["带上门禁卡", "开会"]
}
check("希望你明天要带上门禁卡") { $0.first?.senderName == nil }
check("发件人：小林 13:05\n明天带上门禁卡") { $0.count == 1 && $0[0].senderName == "小林" && !$0[0].timed }
let visitText = "明天下午两点见研修间见林小川"
for text in [visitText, "明天下午两点在研修间见林小川", "明天下午两点见林小川"] {
    let rows = MessageParser.parse(text, base: christmas, calendar: calendar)
    if rows.count != 1 || !rows[0].event || rows[0].cleanTitle != "见林小川" || rows[0].location != (text.contains("研修间") ? "研修间" : "") ||
        rows[0].start != calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14)) {
        regressions.append(text)
    }
}
check("明天看见林小川") { $0.isEmpty }
check("明天不见林小川") { $0.isEmpty }
let examBase = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 0, minute: 1))!
let examDate = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28))!
for text in ["后天考试", "后天 期末考试", "后天答辩", "后天体检"] {
    let rows = MessageParser.parse(text, base: examBase, calendar: calendar)
    if rows.count != 1 || !rows[0].event || rows[0].start != examDate || !rows[0].missingClock ||
        rows[0].missingDay || rows[0].cleanTitle != String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces) {
        regressions.append(text)
    }
}
check("后天14:37考试") { $0.count == 1 && $0[0].cleanTitle == "考试" && calendar.component(.minute, from: $0[0].start) == 37 }
check("后天下午两点二十五分考试") { $0.count == 1 && calendar.component(.hour, from: $0[0].start) == 14 && calendar.component(.minute, from: $0[0].start) == 25 }
check("后天没有考试") { $0.isEmpty }
check("后天考试取消了") { $0.isEmpty }
check("明天提交考试材料") { $0.count == 1 && !$0[0].event }
var cases = 0
func verifyMessage(_ text: String, _ valid: Bool) {
    cases += 1
    if !valid { regressions.append(text) }
}
for name in ["看牙","打羽毛球","练琴","搬家","理发","拍毕业照","羽毛球训练","陶艺课","接机","排练","去图书馆","去游泳","取快递","体检","考试","期中考试","复诊","答辩","篮球赛","讲座"] {
    for (day, expected) in [("今天",26),("明天",27),("后天",28),("大后天",29)] {
        let text = day + "14:37" + name
        let rows = MessageParser.parse(text, base: examBase, calendar: calendar)
        verifyMessage(text, rows.count == 1 && rows[0].cleanTitle == name && !rows[0].included && !rows[0].missingDay &&
            rows[0].start == calendar.date(from:DateComponents(year:2026,month:12,day:expected,hour:14,minute:37)))
    }
}
for phrase in ["后天", "后天下雨", "明天不考试", "后天考试取消了", "后天没有考试", "明天天气怎么样", "后天不去游泳", "明天不见林小川", "明天看见林小川", "明天不用交报告"] {
    verifyMessage(phrase, parse(phrase).isEmpty)
}
for (y,m,d,y2,m2,d2) in [(2026,12,30,2027,1,1),(2028,2,27,2028,2,29),(2027,2,27,2027,3,1)] {
    let date = calendar.date(from:DateComponents(year:y,month:m,day:d,hour:23,minute:59))!
    let rows = MessageParser.parse("后天考试",base:date,calendar:calendar)
    verifyMessage("跨日 \(date)", rows.first?.start == calendar.date(from:DateComponents(year:y2,month:m2,day:d2)))
}
for minute in 0..<60 {
    let text = String(format:"后天14:%02d考试",minute)
    let rows = parse(text)
    verifyMessage(text, rows.count == 1 && calendar.component(.minute,from:rows[0].start) == minute && !rows[0].missingClock)
}
let multi = parse("明天08:05考试，后天14:37答辩")
verifyMessage("两条安排", multi.map(\.cleanTitle) == ["考试","答辩"] && multi.map {calendar.component(.minute,from:$0.start)} == [5,37])
for noun in ["看牙","打羽毛球","拍毕业照","瑜伽课","滑雪","送机","练琴","研讨会","搬家","排练"] {
    let text = "后天" + noun
    let rows = MessageParser.parse(text, base: examBase, calendar: calendar)
    verifyMessage(text, rows.count == 1 && rows[0].start == examDate && rows[0].cleanTitle == noun && !rows[0].included)
}
let monthWords = ["一","二","三","四","五","六","七","八","九","十","十一","十二"]
for (index, word) in monthWords.enumerated() {
    let month = index + 1
    for (day, dayWord) in [(3,"三"),(10,"十"),(11,"十一"),(20,"二十"),(26,"二十六")] {
        let expected = calendar.date(from:DateComponents(year: month == 12 && day == 26 ? 2026 : 2027, month:month, day:day))
        for m in [String(month), word] {
            for d in [String(day),dayWord] {
                let text = "\(m)月\(d)号拯救世界"
                let rows = MessageParser.parse(text, base:examBase, calendar:calendar)
                verifyMessage(text, rows.count == 1 && rows[0].cleanTitle == "拯救世界" && rows[0].start == expected &&
                    rows[0].sourceText == text && !rows[0].missingDay && rows[0].needsClock && !rows[0].included)
            }
        }
    }
}
for text in ["1 月 三 号 14:37 拯救世界","一月3日14:37拯救世界","2027年1月三号下午两点三十七分拯救世界","1/3 14:37拯救世界"] {
    let rows = MessageParser.parse(text, base:examBase, calendar:calendar)
    verifyMessage(text, rows.count == 1 && rows[0].cleanTitle == "拯救世界" &&
        rows[0].start == calendar.date(from: DateComponents(year:2027,month:1,day:3,hour:14,minute:37)))
}
check("2026年一月三日考试") { $0.first?.start == calendar.date(from: DateComponents(year:2026,month:1,day:3)) }
check("二月三十号考试") { $0.first?.missingDay == true }
check("一月三号取消考试") { $0.isEmpty }
// Exercise shorthand across midnight and New Year in a fixed local timezone.
var local = Calendar(identifier: .gregorian)
local.timeZone = TimeZone(identifier: "Asia/Shanghai")!
let newYearEve = local.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59))!
let periods = [("今早",0,0), ("今晚",0,12), ("明早",1,0), ("明晚",1,12),
               ("明天一早",1,0), ("明儿晚上",1,12), ("后天一早",2,0), ("后天晚上",2,12),
               ("大后天早上",3,0), ("大后天晚上",3,12)]
let times = [("七点",7,0), ("八点半",8,30), ("9:05",9,5), ("六点一刻",6,15),
             ("十点三刻",10,45), ("８：３７",8,37)]
let activities = ["考试","语言测验","面试","答辩","上课","讲座","参加培训","开会",
                  "体检","复诊","交报告","取快递"]
for (period, offset, shift) in periods {
    for (time, hour, minute) in times {
        let expected = local.date(from: DateComponents(year: offset == 0 ? 2026 : 2027,
            month: offset == 0 ? 12 : 1, day: offset == 0 ? 31 : offset, hour: hour + shift, minute: minute))
        for activity in activities {
            let text = period + time + activity
            let rows = MessageParser.parse(text, base: newYearEve, calendar: local)
            verifyMessage(text, rows.count == 1 && rows[0].start == expected && rows[0].cleanTitle == activity &&
                !rows[0].needsDay && !rows[0].needsClock && rows[0].sourceText == text &&
                rows[0].event == !["交报告","取快递"].contains(activity))
        }
    }
}
for phrase in ["明天开会吗？","后天还有考试吗","明天是否开会","明天不参加培训","明天没有会议","明天没安排考试",
               "明天不买菜","明早不取快递","今晚不见面","今晚不去开会","明早天气怎么样","今晚下雨"] {
    verifyMessage(phrase, parse(phrase).isEmpty)
}
for phrase in ["明天别忘了交报告","明晚记得买菜","明早考试","今晚开会"] {
    let rows = parse(phrase)
    verifyMessage(phrase, rows.count == 1 && !rows[0].needsDay && rows[0].needsClock)
}
for phrase in ["明早9:05考试", "明早上９：０５考试", "明儿一早九点五分考试"] {
    let message = "小林 23:59\n" + phrase
    let rows = MessageParser.parse(message, base: newYearEve, calendar: local, capturedAt: newYearEve)
    verifyMessage(phrase, rows.count == 1 && rows[0].senderName == "小林" && rows[0].capturedAt == newYearEve &&
        rows[0].start == local.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9, minute: 5)))
}
check("明天确认是否开会") { $0.count == 1 }
print("Date, activity and minute cases:", cases)
print("Review failures:", regressions)
let benchmark = Date()
_ = parse("开会" + String(repeating:"1",count:7998))
let seconds = Date().timeIntervalSince(benchmark)
print("8000 character check:", seconds)
if !regressions.isEmpty || seconds > 3 { exit(1) }
