import AppKit

/// The system picker owns the crosshair. Only the user-selected rectangle is read.
@MainActor
final class RegionCapture {
    enum Failure: Error { case shortcutFailed }
    nonisolated static let preference = "regionShortcutID"
    nonisolated static var shortcutID: UUID? {
        UserDefaults.standard.string(forKey: preference).flatMap(UUID.init(uuidString:))
    }
    private let shortcutID: UUID?
    init(shortcutID: UUID? = RegionCapture.shortcutID) {
        self.shortcutID = shortcutID
    }

    private let process = Process()
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("DotTodo-Region-" + UUID().uuidString, isDirectory: true)

    func start(completion: @escaping @MainActor (Result<Data?, Error>) -> Void) throws {
        let folder = directory
        let file = folder.appendingPathComponent("region.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let useShortcut = shortcutID != nil
        if let shortcutID {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", shortcutID.uuidString, "--output-path", file.path,
                                 "--output-type", "public.png"]
            process.standardInput = FileHandle.nullDevice
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-s", "-x", "-t", "png", file.path]
        }
        process.terminationHandler = { task in
            let result = Result {
                try RegionCapture.readSelection(file, shortcutStatus: useShortcut ? task.terminationStatus : nil)
            }
            try? FileManager.default.removeItem(at: folder)
            Task { @MainActor in completion(result) }
        }
        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    // Escape closes the system picker without producing an image.
    nonisolated static func readSelection(_ file: URL, shortcutStatus: Int32? = nil) throws -> Data? {
        if let shortcutStatus, shortcutStatus != 0 { throw Failure.shortcutFailed }
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try ScreenText.Input.read(file)
    }

    func cancel() {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: directory)
    }
}

enum CaptureShortcutSetup {
    enum Problem: LocalizedError {
        case unavailable, missing, ambiguous, empty
        var errorDescription: String? {
            switch self {
            case .unavailable: return "无法列出快捷指令。请先打开系统「快捷指令」再试。"
            case .missing: return "未找到「Dot todo 框选」。请新建同名指令，添加「截屏」，选择「交互」并展开设置，选择「自定义」。"
            case .ambiguous: return "发现多个「Dot todo 框选」。请给其他同名指令改名后再试。"
            case .empty: return "未收到图片。如果没有按 Esc，请检查截屏操作是否为最后一步，选区是否为「自定义」。"
            }
        }
    }

    static func identifier(in listing: String) throws -> UUID {
        let ids = listing.split(whereSeparator: \.isNewline).compactMap { line -> UUID? in
            let prefix = "Dot todo 框选 ("
            guard line.hasPrefix(prefix), line.hasSuffix(")") else { return nil }
            return UUID(uuidString:String(line.dropFirst(prefix.count).dropLast()))
        }
        guard let id = ids.first else { throw Problem.missing }
        guard ids.count == 1 else { throw Problem.ambiguous }
        return id
    }

    static func discover() throws -> UUID {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/shortcuts")
        process.arguments = ["list","--show-identifiers"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Problem.unavailable }
        return try identifier(in:String(decoding:data,as:UTF8.self))
    }

    static func validate(_ bytes: Data?) throws {
        guard let bytes else { throw Problem.empty }
        _ = try ScreenText.prepare(.data(bytes))
    }
}
