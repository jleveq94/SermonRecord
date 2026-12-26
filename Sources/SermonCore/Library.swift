import Foundation

public struct SermonDetails: Codable, Hashable, Sendable {
    public var title, speaker, scripture: String
    public init(title: String = "", speaker: String = "", scripture: String = "") {
        self.title = title; self.speaker = speaker; self.scripture = scripture
    }

    /// Fills in the fields that nobody typed in. `filled` is what this filled in before.
    public mutating func fill(from new: SermonDetails, filled: inout SermonDetails) {
        for field in [\SermonDetails.title, \.speaker, \.scripture] where self[keyPath: field] == filled[keyPath: field] {
            self[keyPath: field] = new[keyPath: field]
            filled[keyPath: field] = new[keyPath: field]
        }
    }

    /// These details, with empty fields filled in from others.
    public func completed(from other: SermonDetails) -> SermonDetails {
        SermonDetails(title: title.isEmpty ? other.title : title, speaker: speaker.isEmpty ? other.speaker : speaker,
                      scripture: scripture.isEmpty ? other.scripture : scripture)
    }
}

public enum FileNaming {
    /// Makes text safe for macOS, Windows shares and cloud folders.
    public static func clean(_ text: String, limit: Int = 80) -> String {
        let replaced = text.replacingOccurrences(of: ":", with: ".")
        let bad = CharacterSet(charactersIn: "/\\*?\"<>|").union(.controlCharacters).union(.newlines)
        let joined = replaced.components(separatedBy: bad).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
        return String(joined.prefix(limit)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    /// "2026-12-27 - Title - Speaker", or the service name when there is no title yet.
    public static func baseName(date: Date, serviceName: String, details: SermonDetails, calendar: Calendar) -> String {
        var parts = [Day(date, calendar: calendar).text]
        let title = clean(details.title)
        if title.isEmpty {
            let c = calendar.dateComponents([.hour, .minute], from: date)
            let service = clean(serviceName)
            parts.append((service.isEmpty ? "Recording" : service) + String(format: " %02d.%02d", c.hour!, c.minute!))
        } else {
            parts.append(title)
        }
        for extra in [clean(details.speaker), clean(details.scripture)] where !extra.isEmpty { parts.append(extra) }
        // File systems allow 255 bytes; leave room for suffixes.
        var name = parts.joined(separator: " - ")
        while name.utf8.count > 200 { name.removeLast() }
        return name
    }

    /// Adds " (2)", " (3)"… until no file for this recording would collide.
    public static func unique(_ base: String, isTaken: (String) -> Bool) -> String {
        if !isTaken(base) { return base }
        var n = 2
        while isTaken("\(base) (\(n))") { n += 1 }
        return "\(base) (\(n))"
    }
}

public enum MediaKind: String, Codable, CaseIterable, Sendable {
    case full, trimmed, audio
    public func fileName(base: String) -> String {
        switch self {
        case .full: return base + " (full recording).mov"
        case .trimmed: return base + ".mp4"
        case .audio: return base + ".m4a"
        }
    }
}

public struct Recording: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var startedAt: Date
    public var duration: Double
    public var serviceName: String
    public var details: SermonDetails
    public var folderPath: String
    public var baseName: String
    public var files: Set<MediaKind>
    public var backedUp: Set<MediaKind>
    /// Set while recording; still set at launch if the Mac lost power.
    public var isUnfinished: Bool
    public var trimStart: Double?
    public var trimEnd: Double?
    /// The plan in Planning Center, if there was one.
    public var plan: PlanLink?

    public init(id: UUID = UUID(), startedAt: Date, serviceName: String, details: SermonDetails, folderPath: String, baseName: String) {
        self.id = id; self.startedAt = startedAt; duration = 0; self.serviceName = serviceName; self.details = details
        self.folderPath = folderPath; self.baseName = baseName; files = [.full]; backedUp = []; isUnfinished = true
    }
    public func url(_ kind: MediaKind) -> URL {
        URL(fileURLWithPath: folderPath, isDirectory: true).appendingPathComponent(kind.fileName(base: baseName))
    }
    public var pendingBackup: [MediaKind] {
        isUnfinished ? [] : MediaKind.allCases.filter { files.contains($0) && !backedUp.contains($0) }
    }
}

public enum Cleanup {
    /// Recordings old enough to offer for the Trash. With backup on, only those safely copied.
    public static func candidates(_ recordings: [Recording], now: Date, weeks: Int, backupEnabled: Bool) -> [Recording] {
        guard weeks > 0 else { return [] }
        let limit = now.addingTimeInterval(-Double(weeks) * 7 * 86_400)
        return recordings.filter { !$0.isUnfinished && $0.startedAt < limit && (!backupEnabled || $0.pendingBackup.isEmpty) }
    }
}

public enum BackupError: LocalizedError, Equatable {
    case folderMissing, notEnoughSpace, incompleteCopy
    public var errorDescription: String? {
        switch self {
        case .folderMissing: return "The backup folder isn't available. Check that the drive is plugged in."
        case .notEnoughSpace: return "The backup drive is full."
        case .incompleteCopy: return "The backup copy was incomplete and will be tried again."
        }
    }
}

public enum Backup {
    private static func size(_ url: URL) throws -> Int64 {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? -1
    }

    /// Copies under a temporary name and renames only once complete, so a half-copied file never looks finished.
    public static func copy(_ source: URL, to folder: URL) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        // Never create this folder: with the drive unplugged that would write to the Mac's own disk.
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw BackupError.folderMissing }
        let expected = try size(source)
        if let free = (try? fm.attributesOfFileSystem(forPath: folder.path)[.systemFreeSize] as? NSNumber)?.int64Value,
           free > 0, free < expected { throw BackupError.notEnoughSpace }
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        let partial = folder.appendingPathComponent("." + source.lastPathComponent + ".partial")
        try? fm.removeItem(at: partial)
        do {
            try fm.copyItem(at: source, to: partial)
            guard try size(partial) == expected else { throw BackupError.incompleteCopy }
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: partial, to: destination)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
    }
}
