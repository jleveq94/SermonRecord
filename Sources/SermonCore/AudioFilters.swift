import Foundation

/// A small filter for one channel.
struct Biquad: Sendable {
    var b0, b1, b2, a1, a2: Double
    private var z1 = 0.0, z2 = 0.0

    init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    /// Lets through what is above `frequency`.
    static func highPass(_ frequency: Double, sampleRate: Double) -> Biquad {
        let k = tan(.pi * frequency / sampleRate), scale = 1 / (1 + k * 2.0.squareRoot() + k * k)
        return Biquad(b0: scale, b1: -2 * scale, b2: scale, a1: 2 * (k * k - 1) * scale, a2: (1 - k * 2.0.squareRoot() + k * k) * scale)
    }

    @inline(__always) mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// Takes out rumble below speech and most music: handling noise, traffic and air conditioning.
public struct RumbleFilter: Sendable {
    static let frequency = 80.0
    public var isOn = false { didSet { if isOn != oldValue { rate = 0 } } }
    private var rate = 0.0
    private var left = Biquad.highPass(frequency, sampleRate: 48_000)
    private var right = Biquad.highPass(frequency, sampleRate: 48_000)

    public init() {}

    /// `samples` holds left and right in turn.
    public mutating func process(_ samples: inout [Float], sampleRate: Double) {
        guard isOn, sampleRate > 0 else { return }
        if sampleRate != rate {
            left = .highPass(Self.frequency, sampleRate: sampleRate)
            right = left
            rate = sampleRate
        }
        for i in stride(from: 0, to: samples.count - 1, by: 2) {
            samples[i] = Float(left.process(Double(samples[i])))
            samples[i + 1] = Float(right.process(Double(samples[i + 1])))
        }
    }
}

/// Measures how loud a whole recording sounds, as broadcasters and podcast services do (ITU-R BS.1770, in LUFS).
/// Pauses and quiet moments don't count.
public struct LoudnessMeter: Sendable {
    /// What podcast services ask for.
    public static let target = -16.0
    private var filters: [(Biquad, Biquad)]
    private let step: Int
    private var energy = 0.0
    private var count = 0
    /// Energy of each tenth of a second.
    private var steps: [Double] = []

    public init(sampleRate: Double) {
        step = max(1, Int(sampleRate / 10))
        var k = tan(.pi * 1681.974450955533 / sampleRate)
        let q = 0.7071752369554196, high = pow(10, 3.999843853973347 / 20), band = pow(high, 0.4996667741545416)
        var scale = 1 / (1 + k / q + k * k)
        let shelf = Biquad(b0: (high + band * k / q + k * k) * scale, b1: 2 * (k * k - high) * scale, b2: (high - band * k / q + k * k) * scale,
                           a1: 2 * (k * k - 1) * scale, a2: (1 - k / q + k * k) * scale)
        k = tan(.pi * 38.13547087602444 / sampleRate)
        let q2 = 0.5003270373238773
        scale = 1 / (1 + k / q2 + k * k)
        let low = Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) * scale, a2: (1 - k / q2 + k * k) * scale)
        filters = [(shelf, low), (shelf, low)]
    }

    /// `samples` holds left and right in turn.
    public mutating func add(_ samples: [Float]) {
        for i in stride(from: 0, to: samples.count - 1, by: 2) {
            for channel in 0..<2 {
                let value = filters[channel].1.process(filters[channel].0.process(Double(samples[i + channel])))
                energy += value * value
            }
            count += 1
            if count == step { steps.append(energy / Double(step)); (energy, count) = (0, 0) }
        }
    }

    /// Empty if there was no sound to speak of.
    public var loudness: Double? {
        guard steps.count >= 4 else { return nil }
        func level(_ energy: Double) -> Double { energy > 0 ? -0.691 + 10 * log10(energy) : -.infinity }
        func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(max(values.count, 1)) }
        let blocks = (0...(steps.count - 4)).map { mean(Array(steps[$0..<$0 + 4])) }.filter { level($0) > -70 }
        guard !blocks.isEmpty else { return nil }
        let limit = level(mean(blocks)) - 10
        return level(mean(blocks.filter { level($0) > limit }))
    }
}
