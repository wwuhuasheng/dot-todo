import SwiftUI
import Security
import LocalAuthentication

@MainActor enum ModelStore {
    private static var session: CloudRecognition?
    static var temporary: Bool { session != nil }
    static func useOnce(_ config: ModelConfiguration, typed: String) throws {
        guard !typed.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || temporary else {
            throw ModelProblem.missingKey
        }
        session = try client(config, typed:typed)
    }
    static func endSession() { session = nil }
    static var saved: ModelConfiguration? { session?.configuration ?? persisted }

    private static let optIn = "cloudRecognition.keychainBuild"
    // Ad-hoc signatures change on rebuild. Never touch a prior binary's ACL.
    private static let currentBuild: String? = {
        var code: SecCode?
        var binary: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &binary) == errSecSuccess, let binary,
              SecCodeCopySigningInformation(binary, SecCSFlags(rawValue:kSecCSSigningInformation), &info) == errSecSuccess,
              let hash = (info as? [String:Any])?[kSecCodeInfoUnique as String] as? Data,
              !hash.isEmpty else { return nil }
        return hash.map { String(format:"%02x", $0) }.joined()
    }()
    static var remembered: Bool {
        guard let currentBuild else { return false }
        return UserDefaults.standard.string(forKey:optIn) == currentBuild
    }
    static func automaticClient(_ config: ModelConfiguration) throws -> CloudRecognition {
        guard temporary || remembered else {
            throw ModelProblem.missingKey
        }
        return try client(config)
    }

    private static let preference = "cloudRecognition.v1"
    private static var persisted: ModelConfiguration? {
        guard let data = UserDefaults.standard.data(forKey: preference) else { return nil }
        return try? JSONDecoder().decode(ModelConfiguration.self, from:data)
    }

    // Bind the key to the full endpoint. Editing the host must never redirect a saved secret.
    private static func query(_ config: ModelConfiguration) throws -> [String:Any] {
        guard let currentBuild else { throw ModelProblem.keychain }
        let context = LAContext()
        context.interactionNotAllowed = true
        return [kSecClass as String:kSecClassGenericPassword,
         kSecUseAuthenticationContext as String:context,
         kSecAttrService as String:"local.dottodo.capture.cloud." + currentBuild,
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
        if let session {
            guard try session.configuration.endpoint() == config.endpoint() else { throw ModelProblem.missingKey }
            return CloudRecognition(configuration:config, key:session.key)
        }
        guard remembered, let prior = persisted, try prior.endpoint() == config.endpoint() else { throw ModelProblem.missingKey }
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
        if temporary || !typed.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            let values = [kSecValueData as String: Data(next.key.utf8)]
            var status = SecItemUpdate(match as CFDictionary, values as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(match.merging(values) { _, new in new } as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw ModelProblem.keychain }
        }
        if remembered, let previous = persisted, try previous.endpoint() != config.endpoint() { try remove(previous) }
        UserDefaults.standard.set(data, forKey:preference)
        UserDefaults.standard.set(currentBuild, forKey:optIn)
        endSession()
    }

    private static func remove(_ config: ModelConfiguration) throws {
        let status = SecItemDelete(try query(config) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ModelProblem.keychain }
    }

    static func clear() throws {
        if temporary { endSession(); return }
        if remembered, let config = persisted { try remove(config) }
        UserDefaults.standard.removeObject(forKey:preference)
        UserDefaults.standard.removeObject(forKey:optIn)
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
    @State private var remember = true
    @State private var confirmRemoval = false

    private var reuse: Bool {
        guard let prior = ModelStore.saved, let endpoint = try? prior.endpoint() else { return false }
        return (ModelStore.temporary || (remember && ModelStore.remembered)) && (try? configuration.endpoint()) == endpoint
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
                if !remember && !ModelStore.temporary && key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    throw ModelProblem.missingKey
                }
                let client = try ModelStore.client(cleaned, typed:key)
                let date = Date()
                let response = try await client.recognize(sample(image), base:date)
                let rows = response.rows
                try Task.checkCancellation()
                guard response.skipped.isEmpty, rows.count == 1, !rows[0].needsClock, !rows[0].needsDay,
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
                    SecureField(reuse ? "留空沿用现有密钥" : "请输入服务商 API Key", text:$key)
                        .focused($enteringKey)
                }
                GridRow {
                    Color.clear.frame(width:1,height:1)
                    Toggle("在这台 Mac 上记住 API Key（登录钥匙串）", isOn:$remember)
                }
                GridRow {
                    Color.clear.frame(width:1,height:1)
                    Toggle("请求 JSON 模式（接口不支持时关闭）", isOn:$configuration.jsonMode)
                }
            }.textFieldStyle(.roundedBorder).disabled(test != nil)
            if !remember {
                Text("本次使用 · 密钥仅保留到退出应用，原钥匙串记录不变。")
                    .font(.callout).foregroundStyle(.secondary)
            }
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
                    Button(ModelStore.temporary ? "结束本次使用" : "移除配置",role:.destructive) { if ModelStore.temporary { ModelStore.endSession(); done(false) } else { confirmRemoval = true } }.disabled(test != nil)
                }
                Spacer()
                Button("取消") { done(false) }.keyboardShortcut(.cancelAction)
                Button(remember ? (pending ? "保存并识别" : "保存并启用") : (pending ? "本次使用并识别" : "本次使用")) {
                    do {
                        if remember { try ModelStore.save(cleaned,typed:key) }
                        else { try ModelStore.useOnce(cleaned,typed:key) }
                        done(true)
                    }
                    catch { report(error) }
                }.keyboardShortcut(.defaultAction).disabled(test != nil)
            }
        }
        .padding(24).frame(width:520)
        .onAppear { enteringKey = !reuse }
        .onChange(of:configuration) { _,_ in status = "" }
        .onChange(of:key) { _,_ in status = "" }
        .onDisappear { test?.cancel() }
        .alert("移除配置及当前版本保存的密钥？",isPresented:$confirmRemoval) {
            Button("取消",role:.cancel) {}
            Button("移除",role:.destructive) {
                do { try ModelStore.clear(); done(false) } catch { report(error) }
            }
        }
    }
}
