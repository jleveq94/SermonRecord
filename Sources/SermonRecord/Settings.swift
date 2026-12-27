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

struct SourceConfig: Codable, Equatable, Identifiable {
    var id = UUID()
    /// What volunteers see, such as "Camera" or "Slides".
    var name = ""
    var choice = SourceChoice.none
    /// 0 is automatic.
    var deckLinkMode: UInt32 = 0
    /// Which channels of the sound in a Blackmagic signal to use, numbered from 1. Without them, 1 and 2.
    var leftChannel: Int?
    var rightChannel: Int?
    func label(_ index: Int) -> String { name.isEmpty ? "Source \(index + 1)" : name }
}

/// Where someone listens to the recorded sound.
struct Headphones: Codable, Equatable {
    var uid: String
    var name: String
}

/// A sound device on this Mac, used instead of the sound that comes with the video.
struct SoundDevice: Codable, Equatable {
    var uid: String
    var name: String
    /// Channels, numbered from 1.
    var left = 1
    var right = 2
    /// Moves the sound later, or earlier if negative, to match the picture.
    var delayMilliseconds = 0
}

struct AppSettings: Codable, Equatable {
    static let maxSources = 4
    var sources = [SourceConfig(name: "Camera")]
    /// The source whose sound is recorded. Changing the picture never changes the sound.
    var audioSource: UUID?
    /// Used instead of `audioSource` when set.
    var soundDevice: SoundDevice?
    /// How much louder or quieter to record, in decibels, for each sound device or source. Those left alone aren't here.
    var soundLevels: [String: Int] = [:]
    var reducesRumble = false
    var headphones: Headphones?
    /// From 0 to 1.
    var headphoneVolume = 0.5
    /// Whether trimmed videos and audio files are brought to the same volume.
    var evensVolume = true
    var scene = SceneLayout()
    var quality = QualityPreset.recommended
    var resolution = ResolutionLimit.source
    var folderPath = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("SermonRecord").path
    var backupPath: String?
    var cleanupWeeks = 12
    var remoteEnabled = false
    var remotePort: UInt16 = 8771
    var remotePasscode = ""
    var planningCenter = PlanningCenterOptions()
    var churchCommunityBuilder = ChurchCommunityBuilderOptions()

    /// The level of the sound in use.
    var soundLevel: Int {
        get { soundLevels[soundKey] ?? 0 }
        set { soundLevels[soundKey] = newValue == 0 ? nil : min(max(newValue, AudioGain.range.lowerBound), AudioGain.range.upperBound) }
    }
    private var soundKey: String { soundDevice?.uid ?? audioSource?.uuidString ?? "" }

    init() { repairScene() }

    private enum OldKeys: String, CodingKey { case source, deckLinkMode }

    /// Makes the layout and sound refer only to sources that exist.
    mutating func repairScene() {
        if sources.isEmpty { sources = [SourceConfig(name: "Camera")] }
        scene.normalize(sources: sources.map(\.id))
        if !sources.contains(where: { $0.id == audioSource }) { audioSource = sources.first?.id }
    }

    func label(_ id: UUID?) -> String {
        sources.firstIndex { $0.id == id }.map { sources[$0].label($0) } ?? "None"
    }

    /// Anything missing, such as a setting added in a later version, keeps its default.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<AppSettings, T>) {
            if let value = try? c.decodeIfPresent(T.self, forKey: key) { self[keyPath: path] = value }
        }
        read(.sources, \.sources); read(.scene, \.scene)
        audioSource = try? c.decodeIfPresent(UUID.self, forKey: .audioSource)
        soundDevice = try? c.decodeIfPresent(SoundDevice.self, forKey: .soundDevice)
        read(.soundLevels, \.soundLevels); read(.reducesRumble, \.reducesRumble)
        headphones = try? c.decodeIfPresent(Headphones.self, forKey: .headphones)
        read(.headphoneVolume, \.headphoneVolume); read(.evensVolume, \.evensVolume)
        // Version 1.1 had a single source.
        if !c.contains(.sources), let old = try? decoder.container(keyedBy: OldKeys.self) {
            sources[0].choice = (try? old.decode(SourceChoice.self, forKey: .source)) ?? .none
            sources[0].deckLinkMode = (try? old.decode(UInt32.self, forKey: .deckLinkMode)) ?? 0
        }
        repairScene()
        read(.quality, \.quality); read(.resolution, \.resolution)
        read(.folderPath, \.folderPath); read(.cleanupWeeks, \.cleanupWeeks)
        backupPath = try? c.decodeIfPresent(String.self, forKey: .backupPath)
        read(.remoteEnabled, \.remoteEnabled); read(.remotePort, \.remotePort); read(.remotePasscode, \.remotePasscode)
        read(.planningCenter, \.planningCenter); read(.churchCommunityBuilder, \.churchCommunityBuilder)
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
