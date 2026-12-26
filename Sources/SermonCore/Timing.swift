import Foundation

/// Maps a device's own timestamps onto this Mac's clock with one shared offset, so sound and picture stay
/// together even if the device restarts and its timestamps jump.
public struct SourceClock: Sendable {
    private var offset: Double?
    public var tolerance: Double
    /// How far this source's times have slowly fallen behind this Mac's clock (or ahead, if negative). No two
    /// devices run at exactly the same speed, so this grows over a long service.
    public private(set) var lag = 0.0
    private var lastNow = 0.0
    public init(tolerance: Double = 1.0) { self.tolerance = tolerance }
    public mutating func reset() { offset = nil; lag = 0 }
    public mutating func hostTime(source: Double, now: Double) -> Double {
        if let offset, abs(source + offset - now) <= tolerance {
            // Averaged over about 20 seconds, because single frames arrive a little early or late.
            lag += (now - source - offset - lag) * min(max(now - lastNow, 0) / 20, 1)
            lastNow = now
            return source + offset
        }
        offset = now - source
        lag = 0
        lastNow = now
        return now
    }

    /// Moves a time from one source onto the timeline of another. Sound is never adjusted, as that could be heard,
    /// so pictures from other sources follow the sound.
    public static func align(_ time: Double, lag: Double, to masterLag: Double) -> Double { time + lag - masterLag }
}

/// Keeps the audio track continuous. Gaps become silence and overlaps are cut, so sound never drifts from picture.
public struct AudioTimeline: Sendable {
    public struct Plan: Equatable, Sendable {
        public var silence: Int
        public var skip: Int
    }
    public let sampleRate: Double
    /// Differences smaller than this are ordinary timing jitter.
    public let tolerance: Int
    public private(set) var written = 0
    public init(sampleRate: Double = 48_000, toleranceSeconds: Double = 0.06) {
        self.sampleRate = sampleRate
        tolerance = Int(toleranceSeconds * sampleRate)
    }
    /// `time` is in seconds from the start of the recording.
    public func plan(time: Double, frames: Int) -> Plan {
        let position = Int((time * sampleRate).rounded())
        // The first packet has no neighbour to be smooth with, so place it exactly.
        let slack = written == 0 ? 0 : tolerance
        let difference = position - written
        if difference > slack { return Plan(silence: difference, skip: 0) }
        if difference < -slack { return Plan(silence: 0, skip: min(frames, -difference)) }
        return Plan(silence: 0, skip: 0)
    }
    public mutating func advance(_ frames: Int) { written += frames }
}

public enum QualityPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case maximum, recommended, smaller
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .maximum: return "Maximum quality"
        case .recommended: return "Recommended"
        case .smaller: return "Smaller files"
        }
    }

    /// HEVC bit rate. Larger pictures need fewer bits per pixel, hence the exponent.
    public func videoBitRate(width: Int, height: Int, fps: Double) -> Int {
        let base: Double
        switch self {
        case .maximum: base = 8_000_000
        case .recommended: base = 5_300_000
        case .smaller: base = 3_200_000
        }
        let ratio = Double(width * height) * max(fps, 1) / (1920 * 1080 * 30)
        return Int(max(base * pow(ratio, 0.8), 1_000_000))
    }

    public static let audioBitRate = 192_000

    public func bytesPerHour(width: Int, height: Int, fps: Double) -> Int64 {
        Int64(videoBitRate(width: width, height: height, fps: fps) + Self.audioBitRate) * 3600 / 8
    }
}

public enum ResolutionLimit: String, Codable, CaseIterable, Identifiable, Sendable {
    case source, hd1080
    public var id: String { rawValue }
    public var label: String { self == .source ? "Same as the camera (up to 4K)" : "Full HD (1080p)" }
    /// Output size for a source, never enlarging and always even, as the encoder requires.
    public func outputSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let maxHeight = self == .source ? 2160 : 1080
        let scale = min(1, Double(maxHeight) / Double(height))
        func even(_ v: Int) -> Int { max(2, Int((Double(v) * scale / 2).rounded()) * 2) }
        return (even(width), even(height))
    }
}
