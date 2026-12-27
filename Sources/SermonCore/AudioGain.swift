import Foundation

/// Makes the recorded sound louder or quieter. Changes are smooth, so that they can be made during a recording.
///
/// Louder sound that would go over the top is held just below it instead, because sound that is cut off there is
/// distorted for good.
public struct AudioGain: Sendable {
    /// In decibels.
    public static let range = -24...24
    static let ceiling: Float = 0.89 // -1 dBFS

    public var decibels = 0.0 { didSet { setTarget() } }
    public var isMuted = false { didSet { setTarget() } }
    private var target: Float = 1
    private var current: Float?
    private var reduction: Float = 1

    public init() {}

    private mutating func setTarget() {
        target = isMuted ? 0 : Float(pow(10, min(max(decibels, Double(Self.range.lowerBound)), Double(Self.range.upperBound)) / 20))
    }

    /// Whether the sound passes through exactly as it came in.
    public var isUnchanged: Bool { target == 1 && (current ?? 1) == 1 && reduction == 1 }

    /// `samples` holds left and right in turn. Both always change together, so that the sound doesn't move to one side.
    /// Returns by how many decibels the loudest moment was held back.
    @discardableResult
    public mutating func process(_ samples: inout [Float], sampleRate: Double) -> Float {
        guard !isUnchanged, sampleRate > 0 else {
            if !samples.isEmpty { current = 1 } // later changes start from here
            return 0
        }
        var lowest: Float = 1
        var gain = current ?? target // the first sound starts at the right level
        let smoothing = Float(1 - exp(-1 / (0.01 * sampleRate))), release = Float(1 - exp(-1 / (0.2 * sampleRate)))
        for i in stride(from: 0, to: samples.count - 1, by: 2) {
            gain = abs(target - gain) < 0.0001 ? target : gain + (target - gain) * smoothing
            reduction = reduction > 0.9999 ? 1 : reduction + (1 - reduction) * release
            let peak = max(abs(samples[i]), abs(samples[i + 1])) * gain
            if gain > 1, peak * reduction > Self.ceiling { reduction = Self.ceiling / peak }
            lowest = min(lowest, reduction)
            samples[i] *= gain * reduction
            samples[i + 1] *= gain * reduction
        }
        current = gain
        return lowest < 1 ? -20 * log10(lowest) : 0
    }
}
