import Foundation

/// Carries sound from the source to the headphones, whose clocks never run at quite the same speed.
///
/// It plays very slightly faster or slower to keep a tenth of a second in hand, so there are no clicks or growing delays.
public final class MonitorBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let outputRate: Double
    private var samples: [Float] = []
    private var rate = 0.0
    private var position = 0.0 // of the next frame to play, in `samples`
    private var isPlaying = false

    public init(outputRate: Double) { self.outputRate = outputRate }

    /// `new` holds left and right in turn.
    public func write(_ new: [Float], rate: Double) {
        lock.withLock {
            if rate != self.rate { samples = []; position = 0; isPlaying = false; self.rate = rate }
            // Drop what was played.
            let done = min(Int(position), samples.count / 2)
            if done > 0 { samples.removeFirst(done * 2); position -= Double(done) }
            samples += new
            // Far behind, such as after the Mac was busy: skip ahead.
            let waiting = Double(samples.count / 2) - position
            if waiting > rate * 0.5 { position += waiting - rate * 0.1 }
        }
    }

    /// Gives the next `frames` frames, or silence if there is nothing to play.
    public func read(_ frames: Int) -> [Float] {
        lock.withLock {
            var output = [Float](repeating: 0, count: frames * 2)
            guard rate > 0, outputRate > 0 else { return output }
            let target = rate * 0.1, available = samples.count / 2
            let waiting = Double(available) - position
            if !isPlaying {
                guard waiting >= target else { return output }
                isPlaying = true
            }
            let step = rate / outputRate * (1 + min(max((waiting - target) / target, -1), 1) * 0.005)
            for i in 0..<frames {
                let first = Int(position)
                guard first + 1 < available else { isPlaying = false; break }
                let part = Float(position - Double(first))
                for channel in 0..<2 {
                    let a = samples[first * 2 + channel], b = samples[first * 2 + 2 + channel]
                    output[i * 2 + channel] = a + (b - a) * part
                }
                position += step
            }
            return output
        }
    }
}
