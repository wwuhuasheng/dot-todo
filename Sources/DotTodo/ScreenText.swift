import SwiftUI
import UniformTypeIdentifiers
import ImageIO

struct ScreenText: Identifiable {
    let id = UUID()
    let jpeg: Data
    var capturedAt: Date?

    enum Failure: LocalizedError {
        case invalid, tooLarge
        var errorDescription: String? {
            switch self {
            case .invalid: return "无法读取图片，请拖入一张截图或选择图片文件。"
            case .tooLarge: return "图片过大，请缩小截图范围或选择 64 MB 以内的图片。"
            }
        }
    }

    enum Input: Sendable {
        case data(Data)
        case file(URL)

        static func read(_ url: URL) throws -> Data {
            guard url.isFileURL else { throw Failure.invalid }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { throw Failure.invalid }
            guard let size = values.fileSize, size <= 64 * 1024 * 1024 else { throw Failure.tooLarge }
            return try Data(contentsOf: url)
        }
    }

    // Use a timestamp encoded in a macOS screenshot filename. A copy's creation
    // date can be later than the capture and would shift relative dates.
    static func screenshotDate(_ url: URL) -> Date? {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let match = stem.firstMatch(of: #/^(?:截屏|屏幕快照|Screenshot)\s*(\d{4}-\d{2}-\d{2})\s+(?:at\s+)?(\d{1,2}\.\d{2}\.\d{2})(?:\s*([AP]M))?$/#) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .current
        format.dateFormat = match.3 == nil ? "yyyy-MM-dd H.mm.ss" : "yyyy-MM-dd h.mm.ss a"
        return format.date(from: "\(match.1) \(match.2)" + (match.3.map { " " + $0 } ?? ""))
    }

    static func prepare(_ input: Input, capturedAt: Date? = nil) throws -> ScreenText {
        var stamp = capturedAt
        let data: Data
        switch input {
        case .file(let url):
            stamp = stamp ?? screenshotDate(url)
            data = try Input.read(url)
        case .data(let bytes): data = bytes
        }
        try Task.checkCancellation()
        guard data.count <= 64 * 1024 * 1024 else { throw Failure.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560
              ] as CFDictionary) else { throw Failure.invalid }
        try Task.checkCancellation()
        // Re-encode only the visible pixels. Never forward the original file or its metadata.
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.invalid }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.invalid }
        return ScreenText(jpeg: bytes as Data, capturedAt: stamp)
    }
}

@MainActor
final class Draft: ObservableObject {
    @Published var shortcutLabel = "⌥D"
    @Published var text = "" {
        didSet { if text != oldValue { textCapturedAt = nil } }
    }
    var textCapturedAt: Date?
    var resize: ((CGFloat) -> Void)?
    @Published var saving = false
    @Published var droppedText: String?
    @Published var selection: ScreenText?
    @Published var aiSettings = false
    @Published var requesting = false
    @Published var imageError = ""
    @Published private(set) var scanning = false
    @Published var hovering = false
    @Published var revealInput = UUID()
    var canImport: Bool { !saving && !scanning && !requesting && !aiSettings && imageError.isEmpty }
    private var job: Task<Void, Never>?
    private var ticket = UUID()

    func cancelScan() {
        ticket = UUID()
        job?.cancel()
        job = nil
        scanning = false
    }

    func scan(_ input: ScreenText.Input, parseSelection: Bool = false) {
        guard canImport else { return }
        let capturedAt = parseSelection ? Date() : nil
        let id = begin()
        prepare(input, id: id, capturedAt: capturedAt)
    }

    private func begin() -> UUID {
        scanning = true
        ticket = UUID()
        return ticket
    }

    private func prepare(_ input: ScreenText.Input, id: UUID, capturedAt: Date? = nil) {
        let worker = Task.detached(priority: .userInitiated) { try ScreenText.prepare(input, capturedAt: capturedAt) }
        job = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            guard let self, self.ticket == id, !Task.isCancelled else { return }
            self.scanning = false
            self.job = nil
            switch result {
            case .success(let value):
                self.selection = value
            case .failure(let error):
                self.imageError = (error as? ScreenText.Failure ?? .invalid).localizedDescription
            }
        }
    }

    // A thumbnail can arrive before macOS has created its file. The receiver
    // must finish reading the promised file while the coordinated read is open.
    func receive(_ promise: NSFilePromiseReceiver) {
        guard canImport else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DotTodo-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { imageError = "无法接收截图，请改用剪贴板导入。"; return }
        let id = begin()
        promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: OperationQueue()) { [weak self] url, error in
            defer { try? FileManager.default.removeItem(at: folder) }
            let valid = error == nil && url.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path ==
                folder.resolvingSymlinksInPath().standardizedFileURL.path
            let data = valid ? try? ScreenText.Input.read(url) : nil
            Task { @MainActor [weak self] in
                guard let self, self.ticket == id, self.scanning else { return }
                guard let data else {
                    self.scanning = false
                    self.imageError = "截图传输失败，请将已保存的图片拖入浮窗。"
                    return
                }
                self.prepare(.data(data), id: id, capturedAt: ScreenText.screenshotDate(url))
            }
        }
    }

}

@MainActor enum PanelDrop {
    static let textTypes: [NSPasteboard.PasteboardType] = [.string, .rtf]
    static let formats: [NSPasteboard.PasteboardType] = [.png, .tiff, .init("public.jpeg"), .init("public.heic"), .init("public.heif"), .init("org.webmproject.webp")]
    private static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    static let types = textTypes + formats + [.fileURL] + promiseTypes

    static func imageInput(_ board: NSPasteboard) -> ScreenText.Input? {
        if let format = board.availableType(from: formats), let data = board.data(forType: format) {
            return .data(data)
        }
        if let raw = board.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL,
           UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
            return .file(url)
        }
        return nil
    }

    static func accept(_ board: NSPasteboard, model: Draft) -> Bool {
        guard model.canImport else { return false }
        if let type = board.availableType(from: formats), let bytes = board.data(forType: type) {
            model.scan(.data(bytes))
            return true
        }
        if board.availableType(from: promiseTypes) != nil,
           let promise = board.readObjects(forClasses: [NSFilePromiseReceiver.self])?.first as? NSFilePromiseReceiver,
           promise.fileTypes.contains(where: { UTType($0)?.conforms(to: .image) == true }) {
            model.receive(promise)
            return true
        }
        // A file drag can also advertise the filename as plain text.
        if board.availableType(from: [.fileURL]) == nil,
           board.availableType(from: textTypes) != nil {
            let plain = board.string(forType: .string) ?? board.data(forType: .rtf).flatMap {
                NSAttributedString(rtf: $0, documentAttributes: nil)?.string
            }
            guard let text = plain?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return false }
            model.droppedText = text
            return true
        }
        if let input = imageInput(board) { model.scan(input); return true }
        if board.availableType(from: types) != nil {
            model.imageError = ScreenText.Failure.invalid.localizedDescription
        }
        return false
    }
}
