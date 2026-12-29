import SwiftUI
import Security

enum ModelStore {
    private static let preference = "cloudRecognition.v1"
    static var saved: ModelConfiguration? {
        guard let data = UserDefaults.standard.data(forKey: preference) else { return nil }
        return try? JSONDecoder().decode(ModelConfiguration.self, from:data)
    }

    // Bind the key to the full endpoint. Editing the host must never redirect a saved secret.
    private static func query(_ config: ModelConfiguration) throws -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.dottodo.capture.cloud",
         kSecAttrAccount as String:try config.endpoint().absoluteString]
    }

    static func client(_ config: ModelConfiguration, typed: String = "") throws -> CloudRecognition {
        let key = typed.trimmingCharacters(in:.whitespacesAndNewlines)
        _ = try config.endpoint()
        guard !config.model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw ModelProblem.model }
        if !key.isEmpty {
            guard !key.contains(where: \.isWhitespace) else { throw ModelProblem.missingKey }
            return CloudRecognition(configuration:config, key:key)
        }
        guard let prior = saved, try prior.endpoint() == config.endpoint() else { throw ModelProblem.missingKey }
        var match = try query(config)
        match[kSecReturnData as String] = true
        var output: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &output)
        guard status == errSecSuccess, let data = output as? Data, let stored = String(data:data, encoding:.utf8), !stored.isEmpty else {
            throw status == errSecItemNotFound ? ModelProblem.missingKey : ModelProblem.keychain
        }
        return CloudRecognition(configuration:config, key:stored)
    }

    static func save(_ config: ModelConfiguration, typed: String) throws {
        let next = try client(config, typed:typed)
        let match = try query(config)
        let data = try JSONEncoder().encode(config)
        if !typed.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            let values = [kSecValueData as String: Data(next.key.utf8)]
            var status = SecItemUpdate(match as CFDictionary, values as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(match.merging(values) { _, new in new } as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw ModelProblem.keychain }
        }
        if let previous = saved, try previous.endpoint() != config.endpoint() { try remove(previous) }
        UserDefaults.standard.set(data, forKey:preference)
    }

    private static func remove(_ config: ModelConfiguration) throws {
        let status = SecItemDelete(try query(config) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ModelProblem.keychain }
    }

    static func clear() throws {
        if let config = saved { try remove(config) }
        UserDefaults.standard.removeObject(forKey:preference)
    }
}

struct AISettings: View {
    var pending: Bool
    let done: (Bool) -> Void
    @State private var configuration = ModelStore.saved ?? .deepSeek
    @State private var key = ""
    @FocusState private var enteringKey: Bool
    @State private var status = ""
    @State private var success = false
    @State private var test: Task<Void,Never>?
    @State private var confirmRemoval = false

    private var reuse: Bool {
        guard let prior = ModelStore.saved, let endpoint = try? prior.endpoint() else { return false }
        return (try? configuration.endpoint()) == endpoint
    }

    private var cleaned: ModelConfiguration {
        ModelConfiguration(address:configuration.address.trimmingCharacters(in:.whitespacesAndNewlines),
                           model:configuration.model.trimmingCharacters(in:.whitespacesAndNewlines),
                           jsonMode:configuration.jsonMode)
    }

    private func report(_ error: Error) {
        success = false
        status = (error as? ModelProblem ?? .transport).localizedDescription
    }

    @MainActor private func sample(_ image: Bool) throws -> ModelInput {
        let phrase = "明天上午九点开会。"
        if !image { return .text(phrase) }
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:640, pixelsHigh:180,
            bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
            colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0),
            let context = NSGraphicsContext(bitmapImageRep:bitmap) else { throw ModelProblem.invalid }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(x:0,y:0,width:640,height:180).fill()
        (phrase as NSString).draw(at:NSPoint(x:40,y:60),withAttributes:[
            .font:NSFont.systemFont(ofSize:46), .foregroundColor:NSColor.black])
        guard let jpeg = bitmap.representation(using:.jpeg,properties:[:]) else { throw ModelProblem.invalid }
        return .image(jpeg)
    }

    private func check(image: Bool) {
        status = ""
        success = false
        test = Task { @MainActor in
            defer { test = nil }
            do {
                let client = try ModelStore.client(cleaned, typed:key)
                let date = Date()
                let rows = try await client.recognize(sample(image), base:date)
                try Task.checkCancellation()
                guard rows.count == 1, !rows[0].needsClock, !rows[0].needsDay,
                      let tomorrow = Calendar.current.date(byAdding:.day,value:1,to:date),
                      Calendar.current.isDate(rows[0].start, inSameDayAs:tomorrow),
                      Calendar.current.component(.hour,from:rows[0].start) == 9,
                      Calendar.current.component(.minute,from:rows[0].start) == 0 else { throw ModelProblem.invalid }
                success = true
                status = image ? "图片测试通过，已识别明天 09:00 的会议。" : "文字测试通过。使用截图前可再测试图片。"
            } catch { if !Task.isCancelled { report(error) } }
        }
    }

    var body: some View {
        VStack(alignment:.leading, spacing:16) {
            HStack {
                Label("AI 识别设置", systemImage:"sparkles").font(.title2.bold())
                Spacer()
                if cleaned == .deepSeek {
                    Link("获取 DeepSeek API Key ↗", destination:URL(string:"https://platform.deepseek.com/api_keys")!)
                } else {
                    Button("使用 DeepSeek") {
                        key = ""
                        configuration = .deepSeek
                        enteringKey = true
                    }.disabled(test != nil)
                }
            }
            Text(cleaned == .deepSeek ? "DeepSeek Flash 支持文字和截图。填入密钥后，点击「测试图片」。" : "使用兼容 OpenAI Chat Completions 的服务。截图请选支持图片输入的模型。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Grid(alignment:.leading,horizontalSpacing:14,verticalSpacing:12) {
                GridRow {
                    Text("接口地址")
                    TextField("https://…/v1", text:$configuration.address)
                }
                GridRow {
                    Text("模型 ID")
                    TextField("服务商提供的模型名", text:$configuration.model)
                }
                GridRow {
                    Text("API Key")
                    SecureField(reuse ? "已保存到钥匙串，留空沿用" : "密钥仅保存在这台 Mac 的钥匙串", text:$key)
                        .focused($enteringKey)
                }
                GridRow {
                    Color.clear.frame(width:1,height:1)
                    Toggle("请求 JSON 模式（接口不支持时关闭）", isOn:$configuration.jsonMode)
                }
            }.textFieldStyle(.roundedBorder).disabled(test != nil)
            Text("启用后，框选区域、导入的图片或提交的文字会发送到上述服务，并附带日期和时区。请确认服务可信，调用可能产生费用。手动填写不会上传。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("测试连接") { check(image:false) }.disabled(test != nil)
                Button("测试图片") { check(image:true) }.disabled(test != nil)
                if test != nil { ProgressView().controlSize(.small) }
                Text(status.isEmpty ? "测试只发送一条模拟开会消息。" : status)
                    .font(.callout).foregroundStyle(status.isEmpty ? Color.secondary : success ? Color.green : Theme.warning)
                    .fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack {
                if ModelStore.saved != nil {
                    Button("移除配置",role:.destructive) { confirmRemoval = true }.disabled(test != nil)
                }
                Spacer()
                Button("取消") { done(false) }.keyboardShortcut(.cancelAction)
                Button(pending ? "保存并识别" : "保存并启用") {
                    do { try ModelStore.save(cleaned,typed:key); done(true) }
                    catch { report(error) }
                }.keyboardShortcut(.defaultAction).disabled(test != nil)
            }
        }
        .padding(24).frame(width:520)
        .onAppear { enteringKey = !reuse }
        .onChange(of:configuration) { _,_ in status = "" }
        .onChange(of:key) { _,_ in status = "" }
        .onDisappear { test?.cancel() }
        .alert("移除 AI 配置和对应密钥？",isPresented:$confirmRemoval) {
            Button("取消",role:.cancel) {}
            Button("移除",role:.destructive) {
                do { try ModelStore.clear(); done(false) } catch { report(error) }
            }
        }
    }
}
