import SwiftUI
import Vision
import UniformTypeIdentifiers
import ImageIO

struct LegacyScreenText: Identifiable {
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
               rows[index].range(of: "今天|明天|后天|星期|希望你|请你|麻烦|记得|开会|^各位(?:同学|老师|家长)", options: .regularExpression) != nil {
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

    static func recognize(_ input: Input, capturedAt: Date? = nil) throws -> LegacyScreenText {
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
        return LegacyScreenText(image: image, labels: labels, capturedAt: stamp)
    }
}
