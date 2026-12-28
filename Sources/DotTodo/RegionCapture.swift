import AppKit

/// The system picker owns the crosshair. Only the user-selected rectangle is read.
@MainActor
final class RegionCapture {
    private let process = Process()
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("DotTodo-Region-" + UUID().uuidString, isDirectory: true)

    func start(completion: @escaping @MainActor (Result<Data?, Error>) -> Void) throws {
        let folder = directory
        let file = folder.appendingPathComponent("region.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-s", "-x", "-t", "png", file.path]
        process.terminationHandler = { _ in
            let result = Result { try RegionCapture.readSelection(file) }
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
    nonisolated static func readSelection(_ file: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try ScreenText.Input.read(file)
    }

    func cancel() {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: directory)
    }
}
