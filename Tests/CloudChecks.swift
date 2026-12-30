import Foundation

// Exercise the URLSession path without sending screenshots or credentials off the Mac.
private final class MockService: URLProtocol {
    static let event = #"{"title":"行前培训","kind":"both","date":"2026-12-30","time":"13:00","location":"图书馆报告厅","sender":"小林","summary":"参加行前培训。","evidence":"时间：明天下午13:00","minutes":null}"#
    static func response(_ content: String, finish: String = "stop") -> Data {
        try! JSONSerialization.data(withJSONObject:["choices":[["finish_reason":finish,"message":["content":content]]]])
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let first = url.pathComponents[1]
        if first == "cancel" { return }
        if first == "timeout" { client?.urlProtocol(self, didFailWithError:URLError(.timedOut)); return }
        let status = Int(first) ?? 200
        let response = HTTPURLResponse(url:url, statusCode:status, httpVersion:nil, headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Self.response("{\"items\":[\(Self.event)]}"))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct CloudChecks {
    static func main() async throws {
        let zone = TimeZone(identifier:"Asia/Shanghai")!
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = zone
        let stamp = calendar.date(from:DateComponents(year:2026,month:12,day:29,hour:14,minute:44))!
        func client(_ path: String) -> CloudRecognition {
            CloudRecognition(configuration:.init(address:"https://example.invalid/" + path,model:"my-model",jsonMode:false),key:"FAKE_TEST_KEY")
        }
        let mock = URLSessionConfiguration.ephemeral
        mock.protocolClasses = [MockService.self]
        let session = URLSession(configuration:mock)
        defer { session.invalidateAndCancel() }
        for path in ["v1","v1/","v1/chat/completions","v1/chat/completions/",""] {
            let url = try client(path).configuration.endpoint()
            precondition(url.absoluteString == "https://example.invalid/v1/chat/completions")
        }
        for address in ["http://example.invalid","file:///tmp/example","https://user:key@example.invalid","https://example.invalid/?token=test","#bad"] {
            let settings = ModelConfiguration(address:address,model:"a",jsonMode:false)
            precondition((try? settings.endpoint()) == nil)
        }
        let ai = client("v1")
        let req = try ai.request(.text("明天下午行前培训"),base:stamp,capturedAt:stamp,zone:zone)
        let body = try JSONSerialization.jsonObject(with:req.httpBody!) as! [String:Any]
        let messages = body["messages"] as! [[String:Any]]
        precondition(body["model"] as? String == "my-model" && body["response_format"] == nil && messages.count == 2)
        precondition((messages[0]["content"] as! String).contains("2026-12-29 14:44:00"))
        precondition(messages[1]["content"] as! String == "明天下午行前培训")
        precondition(req.value(forHTTPHeaderField:"Authorization") == "Bearer FAKE_TEST_KEY")
        precondition(!String(decoding:req.httpBody!,as:UTF8.self).contains("FAKE_TEST_KEY"))
        let picture = Data([255,216,9,255,217])
        let request = try ai.request(.image(picture),base:stamp,capturedAt:nil,zone:zone)
        let json = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
        let parts = (json["messages"] as! [[String:Any]])[1]["content"] as! [[String:Any]]
        precondition((parts[1]["image_url"] as! [String:String])["url"] == "data:image/jpeg;base64," + picture.base64EncodedString())
        let deepSeek = CloudRecognition(configuration:.deepSeek,key:"FAKE")
        for input in [ModelInput.text("测试"), .image(picture)] {
            let request = try deepSeek.request(input,base:stamp,capturedAt:stamp,zone:zone)
            precondition(request.url?.absoluteString == "https://api.deepseek.com/chat/completions")
            let payload = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            precondition(payload["model"] as? String == "deepseek-flash")
            precondition((payload["response_format"] as? [String:String])?["type"] == "json_object")
            precondition((payload["thinking"] as? [String:String])?["type"] == "disabled")
            precondition(payload["enable_thinking"] == nil && payload["max_tokens"] as? Int == 8192)
            let parsed = try await deepSeek.recognize(input,base:stamp,zone:zone,session:session).rows
            precondition(parsed.count == 1 && parsed[0].title == "行前培训")
        }
        var root = ModelConfiguration.deepSeek
        root.address = "https://api.deepseek.com/"
        let fullURL = try root.endpoint()
        precondition(fullURL.absoluteString == ModelConfiguration.deepSeek.address)
        precondition(body["thinking"] == nil && body["max_tokens"] == nil)
        let custom = ModelConfiguration(address:"https://dashscope.aliyuncs.com/compatible-mode/v1",model:"qwen3-vl-plus",jsonMode:true)
        let qwen = try CloudRecognition(configuration:custom,key:"FAKE").request(.text("测试"),base:stamp,capturedAt:nil,zone:zone)
        let q = try JSONSerialization.jsonObject(with:qwen.httpBody!) as! [String:Any]
        precondition(q["response_format"] != nil && q["enable_thinking"] as? Bool == false)
        let rows = try await ai.recognize(.image(picture),base:stamp,capturedAt:stamp,zone:zone,session:session).rows
        precondition(rows.count == 1 && rows[0].cleanTitle == "行前培训" && rows[0].delivery == .both)
        precondition(rows[0].start == calendar.date(from:DateComponents(year:2026,month:12,day:30,hour:13)))
        precondition(rows[0].capturedAt == stamp && rows[0].senderName == "小林" && rows[0].location == "图书馆报告厅")
        precondition(rows[0].noticeSummary == "参加行前培训。" && !rows[0].included && rows[0].issue == nil)
        func decode(_ text: String) throws -> [Candidate] {
            try CloudRecognition.review(MockService.response(text),base:stamp,capturedAt:stamp,zone:zone).rows
        }
        let multiple = try decode(#"{"items":[{"title":"考试","date":"2026-12-31"},{"title":"交作业","kind":"reminder"},{"title":"实践","allDay":true,"date":"2027-01-10","lastDate":"2027-01-13"},{"title":"分享会","date":"2026-12-31","time":"09:05","minutes":75},{"title":"旧会议","date":"2026-12-20","time":"09:05"}]}"#)
        precondition(multiple[0].missingClock && multiple[0].issue != nil)
        precondition(!multiple[1].event && !multiple[1].dated && multiple[1].issue == nil)
        precondition(multiple[2].allDay && multiple[2].allDayCount == 4)
        precondition(multiple[3].minutes == 75 && calendar.component(.minute,from:multiple[3].start) == 5)
        precondition(multiple[4].issue != nil && multiple.allSatisfy { !$0.included })
        let fence = String(repeating:"\u{60}",count:3)
        let empty = try decode(fence + "json\n{\"items\":[]}\n" + fence)
        precondition(empty.isEmpty)
        for raw in ["oops", #"{"items":[{"title":" "}]}"#, #"{"items":[{"title":"考试","date":"2026-02-29"}]}"#,
                    #"{"items":[{"title":"会议","time":"25:00"}]}"#, #"{"items":[{"title":"会议","minutes":-1}]}"#,
                    #"{"items":[{"title":"会议","allDay":true,"time":"09:00"}]}"#] {
            precondition((try? decode(raw)) == nil)
        }
        let mixedJSON = #"{"items":[{"title":"会议","date":"2027-01-05","time":"09:05"},{"title":"日期无效","date":"2027-02-29"},{"title":"字段类型错误","minutes":"约一小时"},null,{"title":"交作业","kind":"reminder"},{"title":"会议","date":"2027-01-05","time":"09:05"}]}"#
        let report = try CloudRecognition.review(MockService.response(mixedJSON),base:stamp,capturedAt:stamp,zone:zone)
        precondition(report.skipped == [2,3,4])
        let mixed = report.rows
        precondition(mixed.map(\.title) == ["会议","交作业","会议"])
        precondition(mixed[2].duplicate && mixed.allSatisfy { !$0.included })
        let excessive = Array(repeating:MockService.event,count:41).joined(separator:",")
        precondition((try? decode("{\"items\":[\(excessive)]}")) == nil)
        let repeated = try decode("{\"items\":[\(MockService.event),\(MockService.event)]}")
        precondition(repeated[1].duplicate)
        for (path,error) in [("401",ModelProblem.http(401)),("402",.http(402)),("429",.http(429)),("400",.unsupported),("500",.http(500)),("timeout",.transport)] {
            do {
                _ = try await client(path).recognize(.text("test"),base:stamp,session:session)
                fatalError("Unexpected success")
            } catch let failure as ModelProblem { precondition(failure == error) }
        }
        let delayed = client("cancel")
        let job = Task { try await delayed.recognize(.text("test"),base:stamp,session:session) }
        try await Task.sleep(for:.milliseconds(60))
        job.cancel()
        do { _ = try await job.value; fatalError("Uncancelled") } catch is CancellationError {}
        print("Cloud request, mock transport, structured review, invalid data, errors and cancellation passed")
    }
}
