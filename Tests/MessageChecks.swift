import Foundation

@main
struct MessageChecks {
    static func main() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15))!
        var failures = 0
        var count = 0
        func check(_ text: String, _ expected: [String], sender: String? = nil, venue: String = "", checkSender: Bool = true) {
            count += 1
            let rows = MessageParser.parse(text, base: base, calendar: cal, capturedAt: base)
            let actual = rows.map { item -> String in
                let parts = cal.dateComponents([.day,.hour,.minute], from: item.start)
                let date = item.needsDay ? "-" : String(parts.day!)
                let time = item.needsClock ? "" : String(format: " %02d:%02d", parts.hour!, parts.minute!)
                return date + time + " " + item.cleanTitle
            }
            if actual != expected || rows.contains(where: { (checkSender && $0.senderName != sender) || $0.included || $0.capturedAt != base })
                || (rows.first?.location ?? "") != venue {
                failures += 1
                print("FAIL", text, "expected", expected, "got", actual, rows.map { ($0.senderName, $0.location) })
            }
        }
        check("小林：大家辛苦了！昨天的会议已经结束。明天上午九点半开会，地点在研修间，下午两点交报告，晚上8:37取快递。后天考试，记得带上准考证。谢谢大家！",
              ["27 09:30 开会","27 14:00 交报告","27 20:37 取快递","28 考试","- 带上准考证"], sender: "小林", venue: "研修间")
        check("明天的安排如下：\n1. 上午九点上课\n2、下午三点半答辩\n• 晚上七点买牛奶\n\n记得报销", ["27 09:00 上课","27 15:30 答辩","27 19:00 买牛奶","- 报销"])
        check("各位同学，明天上午九点，开会，地点：图书馆二楼。请提前十分钟到场。", ["27 09:00 开会"], venue: "图书馆二楼")
        check("明早九点交作业然后下午三点去图书馆，后天上午十点体检。", ["27 09:00 交作业","27 15:00 去图书馆","28 10:00 体检"])
        check("项目进度同步：报告已经提交了，合同已发给客户，明天不参加培训。请明天下午四点前提交预算。", ["27 16:00 提交预算"])
        check("明天上午九点开会，取消了。明晚八点复诊。后天还开会吗？", ["27 20:00 复诊"])
        check("通知：明晚八点开会，后天中午十二点交表。", ["27 20:00 开会","28 12:00 交表"])
        check("明天开会。下午三点面试", ["27 开会","- 15:00 面试"])
        check("明天下午三点开会，另外记得跟财务确认预算", ["27 15:00 开会","- 财务确认预算"])
        check("明天不参加培训，后天下午四点交报告", ["28 16:00 交报告"])
        check("明天开会，地点待定。后天见面。", ["27 开会","28 见面"])
        check("明天上午九点开会，下午两点面试，晚上七点聚餐", ["27 09:00 开会","27 14:00 面试","27 19:00 聚餐"])
        check("明早9:05考试，今晚8:37取快递。明天不参加培训。", ["27 09:05 考试","26 20:37 取快递"])
        let briefing = """
        各位同学大家下午好~

        为向大家说明出行前的注意事项、准备物资、行程安排等相关信息，我们在明天中
        午特此开展行前培训。

        时间：明天下午13： 00
        地点：图书馆报告厅
        面向：各学院学生

        请大家务必准时参会！特殊情况私聊报备。
        """
        check(briefing, ["27 13:00 行前培训"], venue:"图书馆报告厅")
        check("为强调安全事项，并说明注意事项、准备\n午特此开展行前培训。\n时间：明天下午13:00\n地点：图书馆报告厅",
              ["27 13:00 行前培训"], venue:"图书馆报告厅")
        check("小林：\n" + briefing + "\n小周：后天上午九点交报告",
              ["27 13:00 行前培训","28 09:00 交报告"], venue:"图书馆报告厅", checkSender:false)
        check("明晚8点取快递\n" + briefing, ["27 20:00 取快递","27 13:00 行前培训"])
        check("现举办校园安全讲座。\n时间: 后天上午9:05-10:20\n地点: 科技楼201\n请于明晚8点前提交报名表",
              ["28 09:05 校园安全讲座","27 20:00 提交报名表"], venue:"科技楼201")
        check("【项目启动会】\n会议时间：明天 14:30\n会议地点：三楼会议室\n面向：项目开发组",
              ["27 14:30 项目启动会"], venue:"三楼会议室")
        check("现开展行前培训。\n时间：明天下午\n地点：教学楼", ["27 行前培训"], venue:"教学楼")
        check("小林：现开展行前培训。\n时间：2026-12-27 13:00\n地点：教学楼",
              ["27 13:00 行前培训"], sender:"小林", venue:"教学楼")
        check("现开展行前培训。\n时间：明天下午13：\n00\n地点：教学楼报\n告厅\n面向：全体学生",
              ["27 13:00 行前培训"], venue:"教学楼报告厅")
        check("时间：明天13:00\n地点：西楼", ["27 13:00 "], venue:"西楼")
        check("明天不开展行前培训。\n时间：明天13:00\n地点：西楼", [])
        check("原定开展行前培训，现已取消。\n时间：明天13:00\n地点：西楼\n后天9点开会", ["28 09:00 开会"])
        check("现开展行前培训。\n时间：明天13:00\n地点：西楼\n活动取消了。", [])
        let paired = MessageParser.parse("小林：\n" + briefing + "\n小周：现举办公益讲座。\n时间：后天9:05\n地点：东楼\n时长：45分钟", base:base, calendar:cal, capturedAt:base)
        precondition(paired.map(\.senderName) == ["小林", "小周"] && paired.map(\.minutes) == [0,45])
        precondition(paired[0].sourceText?.contains("准备物资") == true && paired[0].sourceText?.contains("小周") == false)
        check("明早九点零五分考试，下午两点〇七分开会", ["27 09:05 考试","27 14:07 开会"])
        check("今晚12点开会。明晚十二点半交报告。明天凌晨十二点考试", ["27 00:00 开会","28 00:30 交报告","27 00:00 考试"])
        check("明天上午13:20考试", ["27 考试"])
        check("明天上午9点开会，腾讯会议号：123 456 789，密码：1234", ["27 09:00 开会"])
        check("明天9点开会，会议号123456789。后天交报告", ["27 09:00 开会","28 交报告"])
        check("明天不需要开会。后天不想参加培训。明天不打算去面试", [])
        check("明天9点开会不需要带电脑。后天10点交报告不需要打印", ["27 09:00 开会不需要带电脑","28 10:00 交报告不需要打印"])
        check("明天开会不需要我参加", [])
        check("明天上午9点开会？后天下午三点面试。", ["28 15:00 面试"])
        check("明天上午9点开会，改到后天上午10点", ["- 开会"])
        check("明天9点开会，提前到场", ["27 09:00 开会"])
        check("明天9点开会请提前到达", ["27 09:00 开会请提前到达"])
        check("明天下午3点开会不需要提前到", ["27 15:00 开会不需要提前到"])
        check("明天9点开会，提前到8点", ["- 开会"])
        check("明天几点开会？后天什么时候考试？今天考试成绩已发布。今天快递已取", [])
        check("明天9点提醒我确认几点开会", ["27 09:00 确认几点开会"])
        check("明天不用开会，下午两点面试。后天九点发布成绩", ["27 14:00 面试","28 09:00 发布成绩"])
        check("2027-01-03 09:05考试", ["3 09:05 考试"])
        check("2026-12-31 23:59跨年", ["31 23:59 跨年"])
        check("2027-02-29 10:00开会", ["- 10:00 开会"])
        check("2027-12-20（周日）14:00开会", ["- 14:00 开会"])
        // A UTC timestamp must not silently become a local wall clock.
        let utc = MessageParser.parse("2026-12-31T23:00:00Z开会", base: base, calendar: cal)
        precondition(utc.first?.issue != nil)
        check("2026-2027学年评优。订单号12345-01-03", [])
        check("大家好，昨天开会讨论过了。报告已经交了，明天的考试取消了，谢谢大家。", [])
        check("小周：明天安排如下：\n1、上午十点面试\n2、下午两点开会\n3、后天取快递", ["27 10:00 面试","27 14:00 开会","28 取快递"], sender: "小周")
        check("【快递通知】您的包裹已到驿站，请于明天18:30前取快递，取件码1234。", ["27 18:30 取快递"])
        check("温馨提示：您的账单已出，请在12月28日17:00前缴纳电费。感谢配合！", ["28 17:00 缴纳电费"])
        check("各位家长好，明天上午八点半在学校门口集合，请带好水杯和雨伞。", ["27 08:30 集合","- 带好水杯和雨伞"], venue: "学校门口")
        check("请大家明天下午三点在会议室开会，记得带上电脑。", ["27 15:00 开会","- 带上电脑"], venue: "会议室")
        check("明天先交报告，然后后天下午两点复诊", ["27 交报告","28 14:00 复诊"])
        check("工作通知：小李负责报价，我负责整理资料，麻烦你明天十点联系客户。", ["- 整理资料","27 10:00 联系客户"])
        check("明天的会议取消了，下午三点面试照常。", ["27 15:00 面试"])
        check("报告已提交。明天会下雨，出门记得带伞。", ["- 出门记得带伞"])
        check("明天上午九点交材料，下午两点提交报告，周一下午五点前发给财务", ["27 09:00 交材料","27 14:00 提交报告","28 17:00 发给财务"])
        check("大家辛苦了！文件已经发到群里，收到请回复，谢谢！", [])
        check("明天安排如下：\r\n1. 上午十点体检\r\n2. 15:30复诊", ["27 10:00 体检","27 15:30 复诊"])
        let notice = """
        【校园新年音乐会票务预
        约】
        各位同学：
        学校宣传部定于12月26号（本周六）
        下午14点举办新年音乐会，邀请了
        交响乐团。
        现面向全体学生统一进行票务
        预约，如有想去观看演出的同学请填
        写文末链接报名。门票资源宝贵，座
        位将与个人信息匹配，因此请务必按
        需报名，如出现预约票务但不去观演
        的情况将进入黑名单，今后
        不再具有预约资格。
        票务报名链接：https://example.org/
        """
        check(notice, ["26 14:00 新年音乐会"])
        check(notice.replacingOccurrences(of: "\n", with: ""), ["26 14:00 新年音乐会"])
        check("各位老师：学院将于12月28日（周一）\n上午九点在报告厅举办学术讲座。请于12月27日18:00前报名。",
            ["28 09:00 学术讲座","27 18:00 报名"], venue: "报告厅")
        check("各位同学：\n学校定于12月27日\n下午三点举行毕业典礼。\n小王：明天交报告", ["27 15:00 毕业典礼","27 交报告"], checkSender: false)
        check("学校定于12月28日上午九点举办运动会，取消了。", [])
        check("各位同学：\n明天九点开会", ["27 09:00 开会"])
        let seminar = """
        @全体成员
        【关于攀登杯的通知】
        明天下午14:00在开发区校区图书馆
        报告厅，软件学院联
        合邀请邀请校团委老师与软件学院挑
        战杯特等奖团队开展攀登杯专题分享
        会，请有意愿参加攀登杯竞赛的同学
        积极参与！
        """
        check(seminar, ["27 14:00 攀登杯专题分享会"], venue: "开发区校区图书馆报告厅")
        check("明天上午九点在主楼报告厅，学院邀请张老师举办就业讲座。后天交材料。",
              ["27 09:00 就业讲座","28 交材料"], venue: "主楼报告厅")
        check("后天15:30在A座301室举行项目评审会", ["28 15:30 项目评审会"], venue: "A座301室")
        check("明天14:00在图书馆报告厅，学生会开展经验分享会，取消了。", [])
        check("明天14:00在图书馆开会，后天上午九点在教室举行班会", ["27 14:00 开会","28 09:00 班会"], venue: "图书馆")
        let summary = MessageParser.parse(seminar, base: base, calendar: cal).first!
        precondition(summary.noticeSummary == "在开发区校区图书馆报告厅举行攀登杯专题分享会，受邀嘉宾为校团委老师与软件学院挑战杯特等奖团队。")
        precondition(summary.sourceText?.contains("邀请邀请") == true && summary.event)
        precondition(MessageParser.parse("明天交报告", base: base, calendar: cal).first?.noticeSummary == nil)
        let lab = "第六次日本体验LAB将于12月20日\n（周日）下午举行～\n欢迎感兴趣的同学扫码加群参加！"
        check(lab, ["20 第六次日本体验LAB"])
        check("毕业典礼将于12月20日（星期日）下午三点在报告厅举行。", ["20 15:00 毕业典礼"], venue: "报告厅")
        check("12月20日（周三）开会", ["- 开会"])
        check("2026年12月20日（周一）考试", ["- 考试"])
        check("12月20日（周一）考试", ["20 考试"])
        let labItems = MessageParser.parse(lab, base: base, calendar: cal, capturedAt: base)
        guard labItems.count == 1, let event = labItems.first, event.event, event.needsClock,
              event.suggestedHours == [14,15,16], event.note?.contains("已过") == true,
              event.start == cal.date(from: DateComponents(year:2026,month:12,day:20)),
              event.noticeSummary?.contains("下午") == true else { print("Wrong event year or period"); exit(1) }
        for phrase in ["12月20日（周一）考试", "12月20日考试"] {
            let upcoming = MessageParser.parse(phrase, base: base, calendar: cal)
            precondition(upcoming.first?.start == cal.date(from: DateComponents(year:2027,month:12,day:20)))
        }
        let publicNotice = """
        【综合奖励办法学院评审细则、认定
        清单的公示】
        各位同学：
        结合《2026年学生综合奖励相关制
        度修订》，现将学院细则、清单等材
        料公示如下，制度修订后用于2024
        级及以后学生、2026-2027及以后学
        年奖励评选，如有异议，请于2026
        年11月29日中午11： 00之前将意见反
        馈至review@example.org，要求反映
        情况属实并署真实姓名。
        软件详见https://example.org/info/
        1471/36062.htm
        """
        check(publicNotice, ["29 11:00 如有异议，反馈意见"])
        check("如有异议，\n请于2026年11月29日11:00前反馈意见。明天交报告", ["29 11:00 如有异议，反馈意见","27 交报告"])
        check("请于2027\n年1月3日17:30前提交材\n料。", ["3 17:30 提交材料"])
        check("请于2026年12月28日18:00前将申请表发送至review@example.org。", ["28 18:00 发送申请表"])
        check("【评审结果公示】\n各位同学：\n如无异议，无需回复。", [])
        check("请于明天18:00前交报告\n买牛奶", ["27 18:00 交报告","- 买牛奶"])
        let feedback = MessageParser.parse(publicNotice, base: base, calendar: cal, capturedAt: base)
        precondition(feedback.count == 1 && !feedback[0].event && feedback[0].dated && feedback[0].timed)
        precondition(feedback[0].start == cal.date(from: DateComponents(year:2026,month:11,day:29,hour:11)))
        precondition(feedback[0].noticeSummary?.contains("review@example.org") == true)
        precondition(feedback[0].noticeSummary?.contains("署真实姓名") == true)
        // Rescheduling notices must survive arbitrary Vision line wraps and full-width clocks.
        let noticeText = "@全体成员 【重要通知】【学员培训时间调整】因10月24日上午，学校有重要会议冲突。原定8：50开始的党课，调至17：00进行。上午9：20进行开班仪式，请各位同学按时到场，10点10分开始第一节党课，具体安排如下。请各位书记通知到参训学员。@所有人"
        let expectedAgenda = ["- 09:20 开班仪式","- 10:10 第一节党课","- 17:00 党课"]
        check(noticeText, expectedAgenda)
        check("明天原定上午8:50开始的培训，调至下午五点进行。上午9:20进行签到，10点10分开始专题讲座。", ["27 09:20 签到","27 10:10 专题讲座","27 17:00 培训"])
        check("2026年10月24日原定08:50开始的课程，改至17:00进行。", ["24 17:00 课程"])
        check("12月28日，原定9:00的答辩，调整为15:40。", ["28 15:40 答辩"])
        check("原定9:15的例会，改为14:30。", ["- 14:30 例会"])
        check("小林：明天原定9:00的班会，改到15:30。\n小王：后天交报告", ["27 15:30 班会","28 交报告"], checkSender:false)
        check("明天原定09:00的培训，取消了。", [])
        let compactNotice = noticeText.replacingOccurrences(of: " ", with: "")
        var badBreaks: [Int] = []
        for i in 0..<compactNotice.count {
            let cut = compactNotice.index(compactNotice.startIndex, offsetBy: i)
            let sample = compactNotice[..<cut] + "\n" + compactNotice[cut...]
            let rows = MessageParser.parse(String(sample), base: base, calendar: cal)
            if rows.map(\.cleanTitle) != ["开班仪式","第一节党课","党课"] ||
                rows.map({ cal.component(.hour, from:$0.start)*60 + cal.component(.minute, from:$0.start) }) != [560,610,1020] ||
                rows.contains(where: { $0.pendingYear != "10月24日" || !$0.missingDay || $0.included || $0.senderName != nil }) {
                badBreaks.append(i)
            }
        }
        for width in 6...30 {
            let letters = Array(compactNotice)
            let wrapped = stride(from: 0, to: letters.count, by: width).map {
                String(letters[$0..<min($0+width, letters.count)])
            }.joined(separator: "\n")
            check(wrapped, expectedAgenda)
        }
        print("Line wrap checks:",compactNotice.count,"failures:",badBreaks)
        if !badBreaks.isEmpty { failures += 1 }
        check("小林：明天原定9:00的班会，改到15:30。\n小王：后天10:30面试", ["27 15:30 班会","28 10:30 面试"], checkSender:false)
        check("明天交报告\n后天原定9:00的班会，调至15:30。", ["27 交报告","28 15:30 班会"])
        check("明天原定10:00的例会，调至11:00。\n后天原定9:00的班会，调至15:30。", ["27 11:00 例会","28 15:30 班会"])
        check("明天原定9:00的班会，调至15:30，取消了。", [])
        check("明天交材料。后天原定9:00的班会，调至15:30。", ["27 交材料","28 15:30 班会"])
        check("明天原定9:00的班会，调至15:30。\n记得买菜", ["27 15:30 班会","- 买菜"])
        let uncertain = MessageParser.parse("明天原定9点的例会，调至后天上午十点", base: base, calendar: cal)
        precondition(uncertain.count == 1 && uncertain[0].missingDay && uncertain[0].missingClock)
        let originalRows = MessageParser.parse(noticeText, base: base, calendar: cal)
        precondition(originalRows.allSatisfy { $0.changeSummary?.contains("08:50 调至 17:00") == true &&
            $0.changeSummary?.contains("同一场") == true && $0.needsDay && !$0.included })
        let lecture = """
        @全体成员
        【挑战杯备赛辅导讲座】12月28日
        12:00，校团委邀请到权威专家线下
        开展挑战杯竞赛讲座，时长约1小
        时，地点在学生文化中心312。请有
        意向参赛的指导教师、具备竞争力的
        团队和论文专利丰富的学生参会。开
        发区的同学可以线上参会，会议号后
        续在群里发布。
        请大家于明日（周六）12:00前填写
        参会统计表
        """
        check(lecture, ["28 12:00 挑战杯备赛辅导讲座", "- 12:00 填写参会统计表"], venue:"学生文化中心312")
        for (word, minutes) in [("时长约1小时",60),("时长约 1 小时",60),("预计持续一个半小时",90),
            ("会议时长1小时20分钟",80), ("会议时长：45分钟",45),
            ("时长：1.5小时",90), ("持续半个小时",30), ("时长约45分钟左右",45),
            ("约一个小时",60), ("时长1小时20分钟",80), ("预计90分钟",90), ("时长约1小\n时",60)] {
            let text = "明天14:30开会，" + word
            let rows = MessageParser.parse(text, base:base, calendar:cal)
            count += 1
            if rows.count != 1 || rows.first?.cleanTitle != "开会" || rows.first?.minutes != minutes {
                failures += 1
                print("Duration failure", text, rows.map { ($0.cleanTitle, $0.minutes) })
            }
        }
        let stamp = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 9, minute: 40))!
        let items = MessageParser.parse(lecture, base: stamp, calendar: cal, capturedAt: stamp)
        precondition(items.count == 2 && items[0].minutes == 60 && items[0].detail.contains("约 60 分钟"))
        precondition(items[0].start == cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12)))
        precondition(items[1].minutes == 0 && items[1].needsDay && items[1].note?.contains("不一致") == true)
        check("请大家于明日（周日）12:00前填写参会统计表", ["27 12:00 填写参会统计表"])
        check("明天9点开会，时长45分钟，下午两点复诊", ["27 09:00 开会","27 14:00 复诊"])
        let split = MessageParser.parse("明天上午九点开会\n时长：45分钟\n地点在研修间\n后天14:20面试，预计持续一个半小时", base: base, calendar: cal)
        precondition(split.map(\.minutes) == [45,90] && split[0].location == "研修间")
        let labelled = MessageParser.parse("明天上午九点开会\n会议时长：45分钟\n地点在研修间", base: base, calendar: cal)
        precondition(labelled.map(\.minutes) == [45] && labelled[0].location == "研修间")
        let midnight = MessageParser.parse("今晚11:30-12:00开会", base: base, calendar: cal)
        precondition(midnight.map(\.minutes) == [30])
        for text in ["明天9点开会，提前10分钟到场", "明天9点开会请提前30分钟签到", "明天1小时后开会", "明天1小时30分钟后开会",
                     "明天9点开会，时长30分钟，预计持续2小时",
                     "明天9点开会，时长25小时", "明天15:00-16:00开会，时长约90分钟"] {
            let rows = MessageParser.parse(text, base: base, calendar: cal)
            precondition(rows.first?.needsDuration == true, text)
        }
        let other = MessageParser.reviewItems("明天14:00项目复盘，时长约1.5 小时。后天9点读书会，持续40分钟", base: stamp, capturedAt: nil)
        precondition(other.map(\.minutes) == [90,40] && other.map(\.cleanTitle) == ["项目复盘","读书会"])
        let announcement = "【职业规划讲座】12月28日12:00，学院邀请校友开展专题讲座，时长约1小时，地点在学生中心312。"
        var missed: [Int] = []
        for i in 1..<announcement.count {
            let wrapped = announcement.prefix(i) + "\n" + announcement.dropFirst(i)
            let rows = MessageParser.parse(String(wrapped), base: stamp, calendar: cal)
            if rows.count != 1 || rows[0].cleanTitle != "职业规划讲座" || rows[0].start != items[0].start ||
               rows[0].minutes != 60 || rows[0].location != "学生中心312" { missed.append(i) }
        }
        print("Lecture wrap checks:", announcement.count - 1, "failures:", missed)
        failures += missed.count
        let volunteer = """
        07:41
        管理员\t小林
        【招募】：12.27金源北里社区课后辅
        导
        【活动时间】：12月27日（周日）
        9： 00-11： 00
        【集合时间】：12月27日（周日）
        8： 40
        【集合地点】：大学生超市门口
        【招募人数】：4人
        【路线】：乘坐五路公交车到金北花
        园站下车
        """
        let night = Calendar.current.date(from:DateComponents(year:2026,month:12,day:27,hour:23,minute:23))!
        let agenda = MessageParser.reviewItems(volunteer,base:night,capturedAt:night)
        precondition(agenda.count == 2, "Expected one activity and one meeting reminder, got \(agenda.map(\.cleanTitle))")
        precondition(agenda[0].cleanTitle == "金源北里社区课后辅导" && agenda[0].delivery == .both && agenda[0].minutes == 120)
        precondition(agenda[0].location.isEmpty && agenda[0].noticeSummary?.contains("4人") == true)
        precondition(agenda[0].start == Calendar.current.date(from:DateComponents(year:2026,month:12,day:27,hour:9)))
        precondition(agenda[1].delivery == .reminder && agenda[1].dated && agenda[1].timed && agenda[1].minutes == 0)
        precondition(agenda[1].location == "大学生超市门口" && agenda[1].noticeSummary?.contains("金北花园站下车") == true)
        precondition(agenda[1].start == Calendar.current.date(from:DateComponents(year:2026,month:12,day:27,hour:8,minute:40)))
        precondition(agenda.allSatisfy { !$0.included && !$0.needsDay && !$0.needsClock && $0.note?.contains("已过") == true && $0.senderName == "小林" })
        let short = "【活动名称】社区义诊【活动时间】明天上午9点到11点【活动地点】社区中心【集合时间】8:35【集合地点】东门"
        let clinic = MessageParser.parse(short,base:base,calendar:cal)
        precondition(clinic.count == 2 && clinic[0].minutes == 120 && clinic[0].location == "社区中心")
        precondition(clinic[1].location == "东门" && !clinic[1].needsDay && cal.component(.day,from:clinic[1].start) == 27)
        let partial = MessageParser.reviewItems("【活动时间】12月27日\n09:00—11:00\n【集合时间】8:40\n【集合地点】东门",base:night,capturedAt:night)
        precondition(partial.count == 2 && partial[0].minutes == 120 && partial[0].issue == "请填写标题")
        let separate = MessageParser.parse(short + "\n小王：后天14点交材料",base:base,calendar:cal)
        precondition(separate.count == 3 && separate[1].location == "东门" && separate[2].cleanTitle == "交材料")
        let conflict = MessageParser.parse("【招募】12.28社区服务【活动时间】12月27日9:00-11:00【集合时间】8:40",base:base,calendar:cal)
        precondition(conflict.count == 2 && conflict.allSatisfy(\.needsDay))
        let late = MessageParser.parse(short.replacingOccurrences(of:"8:35",with:"10:30"),base:base,calendar:cal)
        precondition(late[1].note?.contains("晚于") == true)
        for separator in ["-", "—", "～", "至", "到"] {
            let sample = "【招募】12.27社区服务【活动时间】12月27日（周日）9： 05" + separator + "11: 20【集合时间】8:40【集合地点】东门"
            for offset in 1..<sample.count {
                let wrapped = sample.prefix(offset) + "\n" + sample.dropFirst(offset)
                let rows = MessageParser.parse(String(wrapped), base:base, calendar:cal)
                precondition(rows.count == 2 && rows[0].minutes == 135 && rows[0].cleanTitle == "社区服务" &&
                             rows[1].location == "东门" && !rows[1].needsDay, "\(separator) wrap \(offset)")
                count += 1
            }
        }
        print("Volunteer notice date, duration, assembly and cropped title passed")
        let recruitment = #"""
        @全体成员 实践团招募啦！\
        【实践队名】学院星火赴山东省“智造调研”实践团
        【实践概述】围绕工业视觉缺陷检测开展调研，同时了解智慧养殖与文化设计。
        【实践时间】线下实践：暂定1.10-1.13。
        线上实践：行前准备、资料搜集、报告撰写和成果整理。
        【实践地点】山东省济宁市，拟涉及高新区、邹城市、曲阜市及周边企业
        【预期目标】1.完成报告。2.整理文档。3.参加比赛。
        【招募要求】预计招募5名队员，具备以下任意能力者优先：
        1.有 Python、计算机视觉经验。2.有 Web 开发经验。3.有答辩、路演经验。
        有意向报名的同学请联系：QQ：123456789
        """#
        for (range, days) in [("1.10-1.13",4),("1月10日—1月13日",4),("1月10日至13日",4),
                              ("1/10 ～ 1/13",4),("1.1\n0-1.1\n3",4),("12.31-1.2",3),("2027年1月10日",1)] {
            let notice = recruitment.replacingOccurrences(of:"1.10-1.13", with:range)
            let rows = MessageParser.reviewItems(notice, base:stamp, capturedAt:stamp)
            precondition(rows.count == 2, "招募信息拆分错误 " + range)
            let trip = rows[0], signup = rows[1]
            precondition(trip.event && trip.allDay && trip.allDayCount == days && trip.uncertain && !trip.included)
            precondition(trip.location == "山东省济宁市" && trip.cleanTitle.contains("智造调研"))
            precondition(trip.noticeSummary?.contains("5名") == true && trip.noticeSummary?.contains("智慧养殖") == true)
            precondition(trip.note?.contains("暂定") == true && !trip.needsDuration && trip.senderName == nil)
            let start = Calendar.current.dateComponents([.year,.month,.day], from:trip.start)
            precondition(start.year == (days == 3 ? 2026 : 2027) && start.day == (days == 3 ? 31 : 10))
            precondition(!signup.event && !signup.dated && !signup.included && signup.reminderNote?.contains("123456789") == true)
            precondition(signup.cleanTitle.contains("报名") && signup.capturedAt == stamp)
        }
        for invalid in ["1.13-1.10", "2.30-3.1", "时间待定", "1.10-1."] {
            let rows = MessageParser.reviewItems(recruitment.replacingOccurrences(of:"1.10-1.13", with:invalid), base:stamp, capturedAt:nil)
            precondition(rows.count == 2 && rows[0].missingDay && !rows[1].dated, invalid)
        }
        let withCutoff = MessageParser.reviewItems(recruitment + "\n【报名截止】1月5日18:30\n小林：明天9点开会", base:stamp, capturedAt:nil)
        precondition(withCutoff.count == 3 && withCutoff[2].cleanTitle == "开会")
        precondition(withCutoff[1].delivery == .reminder && withCutoff[1].timed)
        precondition(withCutoff[1].start == Calendar.current.date(from:DateComponents(year:2027,month:1,day:5,hour:18,minute:30)))
        print("Recruitment review, multi-day ranges and invalid dates passed")
        let chat = MessageParser.parse("小林 13:05\n明早九点开会，下午两点复诊。\n小王：下午三点面试", base: base, calendar: cal)
        precondition(chat.map(\.senderName) == ["小林","小林","小王"] && chat.last?.needsDay == true)
        let changed = MessageParser.parse("明天九点面试，改到后天下午三点。周一交报告", base: base, calendar: cal)
        precondition(changed.count == 2 && changed[0].needsDay && changed[0].needsClock && !changed[1].needsDay)
        print("Message checks:", count, "failures:", failures)
        if failures > 0 { exit(1) }
    }
}
