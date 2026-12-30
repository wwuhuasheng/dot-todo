import AppKit
import UniformTypeIdentifiers

@main struct ImageChecks {
    @MainActor static func fixture(blank: Bool = false, chat: Bool = false, exam: Bool = false, january: Bool = false, phrase: String? = nil) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1160, pixelsHigh: 540, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1160, height: 540).fill()
        if !blank {
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black]
            if let phrase {
                NSColor.black.setFill()
                NSRect(x: 0, y: 0, width: 1160, height: 540).fill()
                (phrase as NSString).draw(at: CGPoint(x: 24, y: 320), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.white])
            } else if january {
                ("1月三号拯救世界" as NSString).draw(at: CGPoint(x: 60, y: 324), withAttributes: style)
            } else if exam {
                ("后天考试" as NSString).draw(at: CGPoint(x: 60, y: 324), withAttributes: style)
            } else if chat {
                ("小林  13:05" as NSString).draw(at: CGPoint(x: 60, y: 420), withAttributes: style)
                ("希望你明天要带上门禁卡" as NSString).draw(at: CGPoint(x: 60, y: 324), withAttributes: style)
            } else {
                ("明天下午三点开会" as NSString).draw(at: CGPoint(x: 60, y: 440), withAttributes: style)
                for (index, amount) in [120,350,200].enumerated() {
                    let x = 90 + index * 345
                    NSColor.systemIndigo.setFill()
                    NSRect(x: x, y: 100, width: 180, height: amount / 2).fill()
                    ("\(amount)" as NSString).draw(at: CGPoint(x:x+40,y:105+amount/2), withAttributes:style)
                    ("Q\(index+1)" as NSString).draw(at: CGPoint(x:x+50,y:30), withAttributes:style)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])!
    }

    @MainActor static func main() async throws {
        let capturedAt = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 13, minute: 9, second: 56))!
        let chat = try LegacyScreenText.recognize(.data(fixture(chat: true)), capturedAt: capturedAt)
        let message = LegacyScreenText.rows(chat.labels)
        print("Synthetic message", message)
        let nextDay = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26))!
        let tasks = MessageParser.parse(message, base: chat.capturedAt!, capturedAt: chat.capturedAt)
        precondition(tasks.count == 1 && tasks[0].senderName == "小林" && tasks[0].capturedAt == capturedAt)
        precondition(tasks[0].start == nextDay && !tasks[0].timed && !tasks[0].missingDay)
        precondition(tasks[0].cleanTitle == "带上门禁卡")
        let wrapped = LegacyScreenText(image: chat.image, labels: [
            .init(text: "小林", rect: CGRect(x:0.12,y:0.81,width:0.08,height:0.05)),
            .init(text: "希望你明天要", rect: CGRect(x:0.14,y:0.67,width:0.42,height:0.08)),
            .init(text: "带上门禁卡", rect: CGRect(x:0.14,y:0.56,width:0.38,height:0.08))
        ], capturedAt: capturedAt)
        let decoded = MessageParser.parse(wrapped.messageText, base: capturedAt, capturedAt: capturedAt)
        precondition(decoded.count == 1 && decoded[0].senderName == "小林" && decoded[0].cleanTitle == "带上门禁卡")
        precondition(decoded[0].start == nextDay && decoded[0].missingDay == false)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let localImage = folder.appendingPathComponent("截屏2026-12-25 13.09.56.png")
        try fixture(chat: true).write(to: localImage)
        let fromFile = try LegacyScreenText.recognize(.file(localImage))
        let prepared = try ScreenText.prepare(.file(localImage))
        guard prepared.capturedAt == capturedAt, fromFile.capturedAt == capturedAt,
              prepared.jpeg.starts(with:[0xff, 0xd8]) else {
            print("Screenshot capture time lost after import"); exit(1)
        }
        let examTime = Calendar.current.date(from: DateComponents(year:2026,month:12,day:26,hour:0,minute:1))!
        let shot = try LegacyScreenText.recognize(.data(fixture(exam:true)), capturedAt:examTime)
        let exams = MessageParser.parse(shot.messageText, base:examTime,capturedAt:shot.capturedAt)
        precondition(exams.count == 1 && exams[0].cleanTitle == "考试" && exams[0].missingClock)
        precondition(exams[0].start == Calendar.current.date(from:DateComponents(year:2026,month:12,day:28)))
        print("OCR 后天考试 → 2026-12-28 passed")
        let janShot = try LegacyScreenText.recognize(.data(fixture(january:true)), capturedAt:examTime)
        let january = MessageParser.parse(janShot.messageText, base:examTime,capturedAt:janShot.capturedAt)
        print("January OCR", janShot.messageText, january.map(\.detail))
        guard january.count == 1, january[0].cleanTitle == "拯救世界",
              january[0].start == Calendar.current.date(from:DateComponents(year:2027,month:1,day:3)) else {exit(1)}
        let stamp = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15, minute: 54))!
        for (phrase, title, day, hour, minute) in [("明早9:05考试","考试",27,9,5),
            ("今晚8:37取快递","取快递",26,20,37), ("明天不参加培训","",0,0,0)] {
            let image = try LegacyScreenText.recognize(.data(fixture(phrase: phrase)), capturedAt: stamp)
            let rows = MessageParser.reviewItems(image.messageText, base: Calendar.current.startOfDay(for: stamp), capturedAt: image.capturedAt)
            print("OCR review", phrase, image.messageText, rows.map { ($0.cleanTitle, $0.detail, $0.senderName) })
            guard !image.messageText.isEmpty else { exit(1) }
            if title.isEmpty {
                guard rows.isEmpty else { exit(1) }
                continue
            }
            let expected = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))
            guard rows.count == 1, let item = rows.first, item.cleanTitle == title, item.start == expected,
                  item.senderName == nil, !item.missingClock, !item.missingDay, item.delivery == .both,
                  item.capturedAt == stamp else { exit(1) }
        }
        let paragraph = LegacyScreenText(image: chat.image, labels: [
            .init(text: "小林：明天上午九点开会，", rect: CGRect(x:0.1,y:0.7,width:0.6,height:0.08)),
            .init(text: "地点在研修间，", rect: CGRect(x:0.1,y:0.6,width:0.4,height:0.08)),
            .init(text: "下午两点交报告。", rect: CGRect(x:0.1,y:0.5,width:0.45,height:0.08)),
            .init(text: "小王：后天考试。", rect: CGRect(x:0.1,y:0.4,width:0.45,height:0.08))
        ], capturedAt: stamp)
        let review = MessageParser.reviewItems(paragraph.messageText, base: stamp, capturedAt: stamp)
        precondition(review.map(\.cleanTitle) == ["开会","交报告","考试"])
        precondition(review.map(\.senderName) == ["小林","小林","小王"])
        precondition(review[0].location == "研修间" && review.allSatisfy { $0.delivery == .both && !$0.included })
        precondition(review[1].start == Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 14)))
        precondition(review[2].missingClock)
        print("Wrapped paragraph review passed")
        let notice = LegacyScreenText(image: chat.image, labels: [
            .init(text:"小林", rect:CGRect(x:0.08,y:0.90,width:0.1,height:0.05)),
            .init(text:"各位同学大家下午好", rect:CGRect(x:0.1,y:0.78,width:0.4,height:0.08)),
            .init(text:"为介绍准备物资、行程安排，我们在明天中", rect:CGRect(x:0.1,y:0.65,width:0.8,height:0.08)),
            .init(text:"午特此开展行前培训。", rect:CGRect(x:0.1,y:0.55,width:0.4,height:0.08)),
            .init(text:"时间：明天下午13： 00", rect:CGRect(x:0.1,y:0.38,width:0.5,height:0.08)),
            .init(text:"地点：教学楼报告厅", rect:CGRect(x:0.1,y:0.28,width:0.4,height:0.08)),
            .init(text:"面向：全体学生", rect:CGRect(x:0.1,y:0.18,width:0.4,height:0.08))
        ], capturedAt:stamp)
        let training = MessageParser.reviewItems(notice.messageText, base:stamp, capturedAt:notice.capturedAt)
        precondition(training.count == 1 && training[0].cleanTitle == "行前培训" && training[0].senderName == "小林")
        precondition(training[0].start == Calendar.current.date(from: DateComponents(year:2026, month:12, day:27, hour:13)))
        precondition(training[0].location == "教学楼报告厅" && training[0].capturedAt == stamp)
        precondition(training[0].delivery == .both && !training[0].included && training[0].issue == nil)
        precondition(training[0].noticeSummary == "在教学楼报告厅举行行前培训。")
        print("Labelled notice review passed")
        let wrappedNotice = LegacyScreenText(image: chat.image, labels: [
            .init(text: "各位同学：", rect: CGRect(x:0.1,y:0.7,width:0.25,height:0.08)),
            .init(text: "学校定于12月26号（本周六）", rect: CGRect(x:0.1,y:0.6,width:0.7,height:0.08)),
            .init(text: "下午14点举办新年音乐会，邀请了", rect: CGRect(x:0.1,y:0.5,width:0.75,height:0.08)),
            .init(text: "交响乐团。", rect: CGRect(x:0.1,y:0.4,width:0.3,height:0.08))
        ], capturedAt: stamp)
        let concert = MessageParser.reviewItems(wrappedNotice.messageText, base: stamp, capturedAt: stamp)
        precondition(concert.count == 1 && concert[0].cleanTitle == "新年音乐会" && concert[0].senderName == nil)
        precondition(concert[0].start == Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14)))
        precondition(concert[0].note?.contains("已过") == true && !concert[0].included)
        let clippedForm = LegacyScreenText(image: chat.image, labels: [
            .init(text: "请大家于明日（周六）12:00前填写", rect: CGRect(x:0.1,y:0.075,width:0.7,height:0.07)),
            .init(text: "残缺文字", rect: CGRect(x:0.1,y:0.001,width:0.3,height:0.04))
        ], capturedAt: stamp)
        let forms = MessageParser.reviewItems(clippedForm.messageText, base: stamp, capturedAt: stamp)
        precondition(forms.count == 1 && forms[0].issue == "请补全标题" && forms[0].missingDay)
        precondition(forms[0].noticeSummary?.contains("末行不完整") == true)
        let sample = fixture()
        let empty = fixture(blank: true)
        let result = try await Task.detached { try LegacyScreenText.recognize(.data(sample)) }.value
        let value = LegacyScreenText.rows(result.labels)
        print("Synthetic chart OCR:",value)
        precondition(value.contains("开会") && value.contains("350") && value.contains("120"))
        let groups = LegacyScreenText.columns(result.labels)
        print("Chart columns:", groups)
        precondition(groups.contains("Q1\t120") && groups.contains("Q2\t350") && groups.contains("Q3\t200"))
        let blank = try LegacyScreenText.recognize(.data(empty))
        precondition(blank.labels.isEmpty)
        precondition((try? LegacyScreenText.recognize(.data(Data([0,1])))) == nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try sample.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let draft = Draft()
        let cancelled = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let absent = try RegionCapture.readSelection(cancelled)
        let captured = try RegionCapture.readSelection(file)
        precondition(absent == nil && captured == sample)
        let shortcutBytes = try RegionCapture.readSelection(file, shortcutStatus: 0)
        let escaped = try RegionCapture.readSelection(cancelled, shortcutStatus: 0)
        precondition(shortcutBytes == sample && escaped == nil)
        do {
            _ = try RegionCapture.readSelection(file, shortcutStatus: 1)
            preconditionFailure("Failed shortcut must never forward partial output")
        } catch RegionCapture.Failure.shortcutFailed {}
        let id = UUID()
        let line = "Dot todo 框选 (\(id.uuidString))"
        let found = try CaptureShortcutSetup.identifier(in:"其他 (\(UUID()))\n" + line + "\n")
        precondition(found == id)
        for invalid in [line + "\n" + line, "旧" + line, "Dot todo 框选 (not-uuid)"] {
            precondition((try? CaptureShortcutSetup.identifier(in:invalid)) == nil)
        }
        try CaptureShortcutSetup.validate(sample)
        for invalid in [nil, Data(), Data([1,2,3])] as [Data?] {
            do { try CaptureShortcutSetup.validate(invalid); fatalError("Invalid screenshot bound") }
            catch {}
        }
        print("Shortcut discovery, ambiguity and local validation passed")
        print("Shortcut capture output, cancel and failed output checks passed")
        draft.scan(.data(sample), parseSelection: true)
        for _ in 0..<300 where draft.scanning { try await Task.sleep(for: .milliseconds(50)) }
        precondition(draft.selection?.capturedAt != nil)
        draft.selection = nil
        draft.scan(.data(empty), parseSelection: true)
        for _ in 0..<300 where draft.scanning { try await Task.sleep(for: .milliseconds(50)) }
        precondition(draft.selection?.jpeg.isEmpty == false)
        draft.selection = nil
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        draft.text = "保留草稿"
        board.setData(sample, forType: .png)
        board.setString("截图.png", forType: .string)
        precondition(PanelDrop.accept(board, model: draft))
        precondition(draft.scanning && draft.droppedText == nil)
        draft.cancelScan()
        precondition(draft.selection == nil && draft.text == "保留草稿")
        board.clearContents()
        board.writeObjects([file as NSURL])
        precondition(PanelDrop.accept(board, model: draft))
        for _ in 0..<300 where draft.scanning { try await Task.sleep(for: .milliseconds(50)) }
        precondition(draft.selection != nil && draft.text == "保留草稿")
        draft.selection = nil
        draft.text = "替换文字"
        precondition(draft.text == "替换文字")
        board.clearContents()
        board.setString("  明天开会\n", forType: .string)
        board.setString("<p>网页格式</p>", forType: .html)
        precondition(PanelDrop.accept(board, model: draft))
        precondition(draft.text == "替换文字" && draft.droppedText == "明天开会")
        draft.droppedText = nil
        board.clearContents()
        board.setString(" \n ", forType: .string)
        precondition(!PanelDrop.accept(board, model: draft) && draft.droppedText == nil)
        board.clearContents()
        let rich = NSAttributedString(string: "记得买牛奶")
        board.setData(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]), forType: .rtf)
        draft.saving = true
        precondition(!PanelDrop.accept(board, model: draft))
        draft.saving = false
        precondition(PanelDrop.accept(board, model: draft) && draft.droppedText == rich.string)
        board.clearContents()
        board.setString("file:///tmp/example.txt", forType: .fileURL)
        board.setString("example.txt", forType: .string)
        precondition(!PanelDrop.accept(board, model: draft))
        precondition(draft.droppedText == rich.string && !draft.imageError.isEmpty)
        let boxes = [
            LegacyScreenText.LabelBox(text: "2",rect:CGRect(x:0.6,y:0.52,width:0.2,height:0.1)),
            LegacyScreenText.LabelBox(text: "标题",rect:CGRect(x:0.2,y:0.9,width:0.2,height:0.1)),
            LegacyScreenText.LabelBox(text: "1",rect:CGRect(x:0.1,y:0.5,width:0.2,height:0.1))
        ]
        precondition(LegacyScreenText.rows(boxes) == "标题\n1\t2")
        print("Image, pasteboard and draft checks passed")
    }
}
