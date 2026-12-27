import AudioToolbox
import AVFoundation
import SermonCore

/// Plays the recorded sound on headphones.
public final class HeadphoneMonitor: @unchecked Sendable {
    private static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private let unit: AUAudioUnit
    private let buffer = MonitorBuffer(outputRate: 48_000)
    private let lock = NSLock()
    private var _volume: Float
    private var _lastPlayed = hostSeconds()

    /// From 0 to 1.
    public var volume: Float {
        get { lock.withLock { _volume } }
        set { lock.withLock { _volume = newValue } }
    }

    /// When the headphones last asked for sound. They stop asking when they are unplugged.
    public var lastPlayed: Double { lock.withLock { _lastPlayed } }

    public init(uid: String, volume: Float) throws {
        guard let id = AudioDevice.find(uid) else { throw AudioDeviceError("They aren't connected.") }
        _volume = volume
        // Only plays, so it needs no permission for the microphone. It also converts to what the device uses.
        unit = try AUAudioUnit(componentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        try unit.setDeviceID(id)
        try unit.inputBusses[0].setFormat(Self.format)
        unit.outputProvider = { [weak self] _, _, frames, _, output in
            self?.play(Int(frames), output)
            return noErr
        }
        try unit.allocateRenderResources()
        try unit.startHardware()
    }

    deinit { stop() }

    public func stop() {
        unit.stopHardware()
        unit.deallocateRenderResources()
    }

    func write(_ samples: [Float], sampleRate: Double) { buffer.write(samples, rate: sampleRate) }

    private func play(_ frames: Int, _ output: UnsafeMutablePointer<AudioBufferList>) {
        let volume = lock.withLock { _lastPlayed = hostSeconds(); return _volume }
        let samples = buffer.read(frames)
        // One buffer for the left channel and one for the right.
        for (channel, buffer) in UnsafeMutableAudioBufferListPointer(output).enumerated() {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for frame in 0..<min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) { data[frame] = samples[frame * 2 + min(channel, 1)] * volume }
        }
    }
}
