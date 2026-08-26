import Foundation
import Observation

@MainActor
@Observable
final class DebugLogger {
    static let shared = DebugLogger()

    private(set) var lines: [String] = []

    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    var logURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Abfahrt-Debug.log")
    }

    func load() {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return }
        lines = text.split(separator: "\n").suffix(1_000).map(String.init)
    }

    func log(_ message: String) {
        let line = "[\(formatter.string(from: .now))] \(message)"
        lines.append(line)
        if lines.count > 1_000 { lines.removeFirst(lines.count - 1_000) }
        print("[Abfahrt] \(message)")
        append(line + "\n")
    }

    func clear() {
        lines.removeAll()
        try? FileManager.default.removeItem(at: logURL)
    }

    private func append(_ text: String) {
        let data = Data(text.utf8)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: data)
            return
        }
        do {
            let handle = try FileHandle(forWritingTo: logURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            print("[Abfahrt] Debug log write failed: \(error)")
        }
    }
}

