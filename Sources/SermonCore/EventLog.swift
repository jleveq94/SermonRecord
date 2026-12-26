import Foundation

/// A plain-text troubleshooting log. When the file is full, it becomes "log-previous.txt" and a new one starts.
public final class EventLog: @unchecked Sendable {
    public let file: URL
    public let previous: URL
    private let limit: Int
    private let queue = DispatchQueue(label: "SermonRecord.log", qos: .utility)
    private var handle: FileHandle?
    private var size = 0
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS ZZZZZ"
        return f
    }()

    public init(folder: URL, limit: Int = 4_000_000) {
        file = folder.appendingPathComponent("log.txt")
        previous = folder.appendingPathComponent("log-previous.txt")
        self.limit = limit
    }

    public func write(_ category: String, _ text: String) {
        let date = Date()
        queue.async { [self] in
            if handle == nil { open() }
            if size > limit {
                try? handle?.close()
                try? FileManager.default.removeItem(at: previous)
                try? FileManager.default.moveItem(at: file, to: previous)
                open()
            }
            let line = Data("\(formatter.string(from: date)) [\(category)] \(Self.redact(text).replacingOccurrences(of: "\n", with: " | "))\n".utf8)
            try? handle?.write(contentsOf: line)
            size += line.count
        }
    }

    /// Everything logged so far, oldest first.
    public func contents() -> String {
        queue.sync {
            [previous, file].compactMap { try? Data(contentsOf: $0) }.map { String(decoding: $0, as: UTF8.self) }.joined()
        }
    }

    private func open() {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: file)
        size = Int((try? handle?.seekToEnd()) ?? 0)
    }

    /// Hides the account name that appears in file paths.
    public static func redact(_ text: String, home: String = NSHomeDirectory()) -> String {
        home.count > 1 ? text.replacingOccurrences(of: home, with: "~") : text
    }
}
