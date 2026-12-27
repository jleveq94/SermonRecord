import Foundation

/// The language spoken with Bitfocus Companion: one JSON object per line over TCP. Described in docs/COMPANION.md.
public enum RemoteCommand: Equatable, Sendable {
    case hello(passcode: String)
    case startRecording
    case stopRecording
    case toggleRecording
    case skipNext
    case restoreNext
    case toggleSkipNext
    /// Only the fields that were sent are changed.
    case setDetails(title: String?, speaker: String?, scripture: String?)
    case setLayout(LayoutMode)
    case swapSources
    /// Sources are numbered from 1, in the order shown in Settings.
    case setMainSource(Int)
    case setInsetSource(Int)
    case setCorner(InsetCorner)
    case setInsetSize(InsetSize)
    /// In decibels.
    case setSoundLevel(Int)
    case changeSoundLevel(Int)
    case mute
    case unmute
    case toggleMute
    case ping

    public struct ParseError: LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    private struct Wire: Decodable {
        var cmd: String
        var passcode, title, speaker, scripture, value: String?
        var source, level: Int?
    }

    public static func parse(_ line: Data) throws -> RemoteCommand {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: line) else {
            throw ParseError(message: "Not a valid command")
        }
        func value<T: RawRepresentable>(_ type: T.Type) throws -> T where T.RawValue == String {
            guard let result = wire.value.flatMap(T.init(rawValue:)) else { throw ParseError(message: "\(wire.cmd) needs a valid value") }
            return result
        }
        func source() throws -> Int {
            guard let number = wire.source else { throw ParseError(message: "\(wire.cmd) needs a source number") }
            return number
        }
        func level() throws -> Int {
            guard let number = wire.level, abs(number) <= 100 else { throw ParseError(message: "\(wire.cmd) needs a level") }
            return number
        }
        switch wire.cmd {
        case "sound_level": return .setSoundLevel(try level())
        case "sound_change": return .changeSoundLevel(try level())
        case "mute": return .mute
        case "unmute": return .unmute
        case "mute_toggle": return .toggleMute
        case "layout": return .setLayout(try value(LayoutMode.self))
        case "swap_sources": return .swapSources
        case "main_source": return .setMainSource(try source())
        case "inset_source": return .setInsetSource(try source())
        case "inset_corner": return .setCorner(try value(InsetCorner.self))
        case "inset_size": return .setInsetSize(try value(InsetSize.self))
        case "hello": return .hello(passcode: wire.passcode ?? "")
        case "record_start": return .startRecording
        case "record_stop": return .stopRecording
        case "record_toggle": return .toggleRecording
        case "skip_next": return .skipNext
        case "restore_next": return .restoreNext
        case "skip_next_toggle": return .toggleSkipNext
        case "set_details": return .setDetails(title: wire.title, speaker: wire.speaker, scripture: wire.scripture)
        case "ping": return .ping
        default: throw ParseError(message: "Unknown command: \(wire.cmd.prefix(40))")
        }
    }
}

public struct RemoteState: Codable, Equatable, Sendable {
    public var type = "state"
    public var recording = false
    /// Recording was requested, but no picture has arrived yet.
    public var waitingForVideo = false
    public var elapsedSeconds = 0
    /// Seconds until the schedule stops this recording; absent for manual recordings.
    public var remainingSeconds: Int?
    public var serviceName = ""
    public var videoOK = false
    public var videoFormat = ""
    /// Peak level in dBFS.
    public var audioLevel = -100
    public var audioOK = false
    /// How much louder or quieter the sound is made, in decibels.
    public var soundLevel = 0
    public var soundMuted = false
    /// "none", "warning" or "critical".
    public var alertLevel = "none"
    public var alertText = ""
    public var nextName = ""
    /// Unix time of the next service, absent if nothing is scheduled.
    public var nextStart: Int?
    public var nextSkipped = false
    public var freeHours: Double?
    public var title = ""
    public var speaker = ""
    public var scripture = ""
    public struct Source: Codable, Equatable, Sendable {
        public var name: String
        public var ok: Bool
        public init(name: String, ok: Bool) { self.name = name; self.ok = ok }
    }
    public var sources: [Source] = []
    public var layout = LayoutMode.single
    /// Numbers from 1, or 0 for none.
    public var mainSource = 0
    public var insetSource = 0
    public var insetCorner = InsetCorner.bottomRight
    public var insetSize = InsetSize.medium
    public init() {}
}

public enum RemoteReply {
    private struct Hello: Encodable { var type = "hello"; var app = "SermonRecord"; var `protocol` = 1 }
    private struct Pong: Encodable { var type = "pong" }
    private struct Failure: Encodable { var type = "error"; var code: String; var message: String }

    public static func line(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return ((try? encoder.encode(value)) ?? Data("{}".utf8)) + Data([0x0A])
    }
    public static var hello: Data { line(Hello()) }
    public static var pong: Data { line(Pong()) }
    public static func error(_ code: String, _ message: String) -> Data { line(Failure(code: code, message: message)) }
}

/// Splits an incoming byte stream into lines.
public struct LineBuffer: Sendable {
    public static let limit = 16_384
    private var data = Data()
    public init() {}
    /// Returns nil if the sender never ends its line, in which case it should be disconnected.
    public mutating func append(_ chunk: Data) -> [Data]? {
        data.append(chunk)
        var lines: [Data] = []
        while let end = data.firstIndex(of: 0x0A) {
            var line = Data(data[data.startIndex..<end])
            if line.last == 0x0D { line.removeLast() }
            if !line.isEmpty { lines.append(line) }
            data = Data(data[data.index(after: end)...])
        }
        return data.count > Self.limit ? nil : lines
    }
}
