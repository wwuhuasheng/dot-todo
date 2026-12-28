import SwiftUI
import Vision
import UniformTypeIdentifiers
import ImageIO

struct ScreenText: Identifiable {
    let id = UUID()
    let image: CGImage
    let labels: [LabelBox]
    var capturedAt: Date?
    struct LabelBox {
        let text: String
        let rect: CGRect
    }

    // Vision uses a lower-left origin. Rebuild rows before sorting the labels
    // within each row, keeping chart and table columns visually separated.
    private static func lineGroups(_ labels: [LabelBox]) -> [[LabelBox]] {
        var lines: [[LabelBox]] = []
        for label in labels.sorted(by: { $0.rect.midY > $1.rect.midY }) {
            if let first = lines.last?.first,
               abs(first.rect.midY - label.rect.midY) < min(first.rect.height, label.rect.height) * 0.55 {
                lines[lines.count - 1].append(label)
            } else {
                lines.append([label])
            }
        }
        return lines.map { $0.sorted { $0.rect.minX < $1.rect.minX } }
    }

    static func rows(_ labels: [LabelBox]) -> String {
        lineGroups(labels).map { $0.map(\.text).joined(separator: "\t") }.joined(separator: "\n")
    }

    // Chat captions are smaller than the bubble below them. Avoid attributing
    // arbitrary headings, clocks or neighbouring columns to the sender.
    var messageText: String {
        let groups = Self.lineGroups(labels)
        var rows = groups.map { $0.map(\.text).joined(separator: "\t") }
        for index in groups.indices.dropFirst().reversed() {
            let prev = groups[index - 1]
            guard prev.count == 1, let above = prev.first, let below = groups[index].first else { continue }
            let gap = above.rect.minY - below.rect.maxY
            guard gap >= -below.rect.height * 0.2, gap < below.rect.height * 1.6,
                  abs(above.rect.minX - below.rect.minX) < 0.065 else { continue }
            // A clipped form name can produce plausible-looking garbage. Retain
            // raw labels for OCR inspection but don't use a half-row as the title.
            if index == groups.count - 1, groups[index].count == 1,
               below.rect.minY * CGFloat(image.height) <= 3,
               below.rect.height < above.rect.height * 0.75,
               above.text.hasSuffix("前填写") {
                rows[index - 1] += "…"
                rows[index] = ""
                continue
            }
            // Preserve the sentence when a chat bubble wraps right after a comma.
            // Only join aligned lines with a similar font and a clear time continuation.
            if above.text.range(of: "[，,]$", options: .regularExpression) != nil,
               (0.9...1.1).contains(above.rect.height / below.rect.height),
               rows[index].range(of: #"^(?:早上|上午|下午|中午|晚上|凌晨|[0-9]{1,2}[:：][0-9]{2}|地点[:：在])"#, options: .regularExpression) != nil {
                rows[index - 1] += rows[index]
                rows[index] = ""
            } else if above.rect.height < below.rect.height * 0.9,
               above.text.range(of: #"^[\p{L}][\p{L}0-9_·-]{1,11}$"#, options: .regularExpression) != nil,
               rows[index].range(of: "今天|明天|后天|星期|希望你|请你|麻烦|记得|开会", options: .regularExpression) != nil {
                rows[index - 1] += "："
            } else if above.text.range(of: #"(?:希望你|请你|麻烦你|明天|后天|务必|记得|要)$"#, options: .regularExpression) != nil,
                      rows[index].range(of: #"^(?:今天|明天|后天|\d{1,2}[:：]|[^：:]{1,12}[：:])"#, options: .regularExpression) == nil {
                rows[index - 1] += rows[index]
                rows[index] = ""
            }
        }
        return rows.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // Group only by horizontal alignment. Geometry alone cannot establish
    // what a chart series means, so this is an optional, editable view.
    static func columns(_ labels: [LabelBox]) -> String {
        var groups: [[LabelBox]] = []
        for box in labels.sorted(by: { $0.rect.midX < $1.rect.midX }) {
            if let anchor = groups.last?.first,
               abs(anchor.rect.midX - box.rect.midX) < min(0.05, max(0.018, anchor.rect.width * 0.55)) {
                groups[groups.count - 1].append(box)
            } else {
                groups.append([box])
            }
        }
        let singles = groups.filter { $0.count == 1 }.flatMap { $0 }
        var lines = [rows(singles)]
        for group in groups where group.count > 1 {
            let ordered = group.sorted { $0.rect.midY < $1.rect.midY }
            lines.append(ordered.map(\.text).joined(separator: "\t"))
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    enum Failure: LocalizedError {
        case invalid, tooLarge, recognition
        var errorDescription: String? {
            switch self {
            case .invalid: return "无法读取图片，请拖入一张截图或选择图片文件。"
            case .tooLarge: return "图片过大，请缩小截图范围或选择 64 MB 以内的图片。"
            case .recognition: return "本机识别失败，请尝试更清晰的截图。"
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

    static func recognize(_ input: Input, capturedAt: Date? = nil) throws -> ScreenText {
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
                kCGImageSourceThumbnailMaxPixelSize: 4096
              ] as CFDictionary) else { throw Failure.invalid }
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch { throw Failure.recognition }
        try Task.checkCancellation()
        let labels = (request.results ?? []).compactMap { result -> LabelBox? in
            guard let text = result.topCandidates(1).first?.string, !text.isEmpty else { return nil }
            return LabelBox(text: text, rect: result.boundingBox)
        }
        return ScreenText(image: image, labels: labels, capturedAt: stamp)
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
    @Published var preview: ScreenText?
    @Published var imageError = ""
    @Published private(set) var scanning = false
    @Published var hovering = false
    @Published var revealInput = UUID()
    var canImport: Bool { !saving && !scanning && preview == nil && imageError.isEmpty }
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
        recognize(input, id: id, parseSelection: parseSelection, capturedAt: capturedAt)
    }

    private func begin() -> UUID {
        scanning = true
        ticket = UUID()
        return ticket
    }

    private func recognize(_ input: ScreenText.Input, id: UUID, parseSelection: Bool = false, capturedAt: Date? = nil) {
        let worker = Task.detached(priority: .userInitiated) { try ScreenText.recognize(input, capturedAt: capturedAt) }
        job = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            guard let self, self.ticket == id, !Task.isCancelled else { return }
            self.scanning = false
            self.job = nil
            switch result {
            case .success(let value):
                if parseSelection && !value.labels.isEmpty { self.selection = value }
                else { self.preview = value }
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
                self.recognize(.data(data), id: id, capturedAt: ScreenText.screenshotDate(url))
            }
        }
    }

    func insert(_ value: String, append: Bool) {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let stamp = append && !text.isEmpty ? nil : preview?.capturedAt
        text = append && !text.isEmpty ? text + (text.hasSuffix("\n") ? "" : "\n") + value : value
        textCapturedAt = stamp
        preview = nil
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

struct ScanReview: View {
    @ObservedObject var draft: Draft
    let result: ScreenText
    @State private var rowText: String
    @State private var columnText: String
    @State private var byColumn = false
    private var value: String { byColumn ? columnText : rowText }
    @State private var copied: String?
    @State private var zoom = false
    @State private var outline = false

    init(draft: Draft, result: ScreenText) {
        self.draft = draft
        self.result = result
        _rowText = State(initialValue: ScreenText.rows(result.labels))
        _columnText = State(initialValue: ScreenText.columns(result.labels))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "text.viewfinder").font(.title2.weight(.semibold)).foregroundStyle(Theme.accent)
                Text("截图识别").font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                if !result.labels.isEmpty {
                    Toggle("标出文字", isOn: $outline).toggleStyle(.checkbox)
                }
                Button { zoom.toggle() } label: {
                    Label(zoom ? "适应窗口" : "放大原图", systemImage: zoom ? "minus.magnifyingglass" : "plus.magnifyingglass")
                }.buttonStyle(.plain).foregroundStyle(Theme.accent).padding(.leading, 10)
                    .padding(.trailing, PanelCloseButton.reservedWidth)
            }
            GeometryReader { frame in
                let ratio = CGFloat(result.image.width) / CGFloat(result.image.height)
                let width = min(frame.size.width, frame.size.height * ratio) * (zoom ? 2.5 : 1)
                ScrollView([.vertical, .horizontal]) {
                    Image(decorative: result.image, scale: 1)
                        .resizable()
                        .frame(width: width, height: width / ratio)
                        .overlay {
                            if outline {
                                Canvas { context, size in
                                    for label in result.labels {
                                        let box = label.rect
                                        let rect = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                                                          width: box.width * size.width, height: box.height * size.height)
                                        context.stroke(Path(rect.insetBy(dx: -1, dy: -1)), with: .color(Theme.accent), lineWidth: 1.5)
                                    }
                                }.allowsHitTesting(false)
                            }
                        }
                        .frame(minWidth: frame.size.width, minHeight: frame.size.height)
                }
            }
            .frame(height: 176)
            .background(Theme.line.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                Text("识别文字").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                Button {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(value, forType: .string) ? value : nil
                } label: {
                    Label(copied == value ? "已复制" : "复制", systemImage: copied == value ? "checkmark" : "doc.on.doc")
                        .font(.callout)
                }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("将当前排版的文字复制到系统剪贴板")
                Spacer()
                if result.labels.count > 1 {
                    Picker("排列方式", selection: $byColumn) {
                        Text("按行").tag(false)
                        Text("按列").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 142)
                }
            }
            TextEditor(text: byColumn ? $columnText : $rowText)
                .font(.system(size: 14, design: byColumn ? .monospaced : .default)).lineSpacing(4)
                .scrollContentBackground(.hidden)
                .padding(10).background(Theme.paper, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                .accessibilityLabel("识别文字")
            Text(result.labels.isEmpty ? "没有识别到文字。可对照原图手动填写，或重新框选。" :
                 byColumn ? "按横向位置分组，从下往上排列。请核对标签与数值的对应关系。" :
                 "可直接修改文字。图表可切换到按列查看，图形含义需自行核对。")
                .font(.callout).foregroundStyle(Theme.muted)
            HStack {
                Button("取消") { draft.preview = nil }.keyboardShortcut(.cancelAction).buttonStyle(.plain).foregroundStyle(Theme.muted)
                Spacer()
                if !draft.text.isEmpty {
                    Button("替换草稿", role: .destructive) { draft.insert(value, append: false) }.buttonStyle(ActionStyle())
                        .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Button(draft.text.isEmpty ? "填入草稿" : "追加到草稿") { draft.insert(value, append: true) }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(ActionStyle(primary: true))
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 620, height: 510)
            .tint(Theme.accent)
    }
}
