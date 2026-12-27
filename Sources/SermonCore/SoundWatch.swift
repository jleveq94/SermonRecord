import Foundation

/// How the sound should be changed on its way to the recording.
public struct SoundAdjustment: Equatable, Sendable {
    /// Later, or earlier if negative, in seconds.
    public var delay = 0.0
    /// In decibels.
    public var gain = 0.0
    public var isMuted = false
    public var reducesRumble = false
    public init(delay: Double = 0, gain: Double = 0, isMuted: Bool = false, reducesRumble: Bool = false) {
        self.delay = delay; self.gain = gain; self.isMuted = isMuted; self.reducesRumble = reducesRumble
    }
}

/// Notices sound that is too loud or too quiet for a while, rather than for a moment.
public struct SoundWatch: Sendable {
    public enum Verdict: Sendable {
        case good
        /// Cut off before it reached this Mac, which can't be repaired here.
        case distorted
        case tooLoud
        case tooQuiet
    }
    private struct Second { var number: Int; var loudest: Float; var isCut: Bool; var isHeldBack: Bool }
    private var seconds: [Second] = []

    static let quietLevel: Float = -30
    static let quietSeconds = 180

    public init() {}
    public mutating func reset() { seconds = [] }

    /// - Parameters:
    ///   - loudest: the loudest moment since the last call, as recorded, in dBFS.
    ///   - heldBack: by how many decibels loud moments were held back.
    public mutating func add(now: Double, loudest: Float, isCut: Bool, heldBack: Float) {
        let number = Int(now)
        if seconds.last?.number != number { seconds.append(Second(number: number, loudest: -100, isCut: false, isHeldBack: false)) }
        let i = seconds.count - 1
        seconds[i].loudest = max(seconds[i].loudest, loudest)
        seconds[i].isCut = seconds[i].isCut || isCut
        seconds[i].isHeldBack = seconds[i].isHeldBack || heldBack >= 6
        seconds.removeAll { $0.number <= number - Self.quietSeconds }
    }

    public var verdict: Verdict {
        guard let last = seconds.last?.number else { return .good }
        let recent = seconds.filter { $0.number > last - 30 }
        if recent.filter(\.isCut).count >= 5 { return .distorted }
        if recent.filter(\.isHeldBack).count >= 5 { return .tooLoud }
        if seconds.count >= Self.quietSeconds, let loudest = seconds.map(\.loudest).max(), loudest < Self.quietLevel, loudest > Health.silenceLevel { return .tooQuiet }
        return .good
    }

    /// Whether the tops of the sound waves are missing: several samples in a row at the very limit.
    /// `samples` holds left and right in turn.
    public static func isCut(_ samples: [Float]) -> Bool {
        var runs = (0, 0)
        for i in stride(from: 0, to: samples.count - 1, by: 2) {
            runs.0 = abs(samples[i]) >= 0.999 ? runs.0 + 1 : 0
            runs.1 = abs(samples[i + 1]) >= 0.999 ? runs.1 + 1 : 0
            if max(runs.0, runs.1) >= 4 { return true }
        }
        return false
    }
}
