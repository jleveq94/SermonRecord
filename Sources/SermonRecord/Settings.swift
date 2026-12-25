import Foundation
import SermonCore

enum SourceChoice: Codable, Hashable {
    case none
    case deckLink(name: String)
    case ndi(name: String)
    case testPattern

    var label: String {
        switch self {
        case .none: return "None"
        case .deckLink(let name), .ndi(let name): return name
        case .testPattern: return "Test pattern (no camera)"
        }
    }
}

struct AppSettings: Codable, Equatable {
    var source = SourceChoice.none
    /// 0 is automatic.
    var deckLinkMode: UInt32 = 0
    var quality = QualityPreset.recommended
    var resolution = ResolutionLimit.source
    var folderPath = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("SermonRecord").path
    var backupPath: String?
    var cleanupWeeks = 12
    var remoteEnabled = false
    var remotePort: UInt16 = 8771
    var remotePasscode = ""

    init() {}

    /// Anything missing, such as a setting added in a later version, keeps its default.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<AppSettings, T>) {
            if let value = try? c.decodeIfPresent(T.self, forKey: key) { self[keyPath: path] = value }
        }
        read(.source, \.source); read(.deckLinkMode, \.deckLinkMode); read(.quality, \.quality); read(.resolution, \.resolution)
        read(.folderPath, \.folderPath); read(.cleanupWeeks, \.cleanupWeeks)
        backupPath = try? c.decodeIfPresent(String.self, forKey: .backupPath)
        read(.remoteEnabled, \.remoteEnabled); read(.remotePort, \.remotePort); read(.remotePasscode, \.remotePasscode)
    }
}

/// Small JSON files in Application Support.
struct Storage {
    let folder: URL

    init() {
        if let custom = ProcessInfo.processInfo.environment["SERMONRECORD_DATA"] {
            folder = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SermonRecord")
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".json") }

    func load<T: Decodable>(_ name: String, default fallback: T) -> T {
        guard let data = try? Data(contentsOf: url(name)) else { return fallback }
        if let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        // Keep an unreadable file for inspection instead of overwriting it.
        let kept = url(name + "-unreadable-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url(name), to: kept)
        return fallback
    }

    func save(_ value: some Encodable, as name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try encoder.encode(value).write(to: url(name), options: .atomic) } catch { NSLog("SermonRecord: couldn't save \(name): \(error)") }
    }
}
