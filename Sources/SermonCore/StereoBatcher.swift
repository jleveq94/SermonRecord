/// Takes two channels out of a sound device's many, and joins its small buffers into packets of a useful size.
public struct StereoBatcher {
    public struct Packet: Equatable {
        /// Interleaved left and right.
        public var samples: [Float]
        /// The first frame's number on the device's own counter.
        public var position: Double
    }
    private let minimumFrames: Int
    private var samples: [Float] = []
    private var start = 0.0

    public init(minimumFrames: Int) { self.minimumFrames = max(1, minimumFrames) }

    public mutating func reset() { samples.removeAll(keepingCapacity: true) }

    /// `left` and `right` point at each channel's first sample; the strides are the number of channels interleaved with it.
    public mutating func add(position: Double, frames: Int, left: UnsafePointer<Float>, leftStride: Int,
                             right: UnsafePointer<Float>, rightStride: Int) -> [Packet] {
        var done: [Packet] = []
        // The device skipped ahead, so what was collected must not be joined to what follows.
        if !samples.isEmpty, abs(position - (start + Double(samples.count / 2))) > 0.5 { done.append(flush()) }
        if samples.isEmpty { start = position }
        samples.reserveCapacity(samples.count + frames * 2)
        for i in 0..<frames {
            samples.append(left[i * leftStride])
            samples.append(right[i * rightStride])
        }
        if samples.count / 2 >= minimumFrames { done.append(flush()) }
        return done
    }

    private mutating func flush() -> Packet {
        defer { samples = [] }
        return Packet(samples: samples, position: start)
    }

    /// Finds a channel, numbered from 1, in buffers that hold the given numbers of channels.
    public static func locate(channel: Int, in buffers: [Int]) -> (buffer: Int, offset: Int)? {
        var left = channel - 1
        guard left >= 0 else { return nil }
        for (index, count) in buffers.enumerated() {
            if left < count { return (index, left) }
            left -= count
        }
        return nil
    }
}
