import AVFoundation
import SermonCore

/// Combines the sources into the one picture and sound that are shown and recorded.
///
/// The main source sets the pace: each of its frames makes one output frame, with the newest frame of the second
/// source added if the layout shows it.
public final class CapturePipeline: @unchecked Sendable {
    public let preview = PreviewRenderer()
    private let queue = DispatchQueue(label: "SermonRecord.program", qos: .userInteractive)
    private let lock = NSLock()
    private var layout = SceneLayout()
    private var audioSource: UUID?
    private var audioDelay = 0.0
    private var inputs: [UUID: SourceInput] = [:]
    private var recorder: Recorder?
    private var headphones: HeadphoneMonitor?
    private var waiting = 0
    private var _skippedFrames = 0
    private var _showsSourcePreviews = false
    private let compositor = Compositor() // used only on `queue`

    public init() {}

    /// Frames left out because combining the pictures took too long.
    public var skippedFrames: Int { lock.withLock { _skippedFrames } }

    public var showsSourcePreviews: Bool {
        get { lock.withLock { _showsSourcePreviews } }
        set { lock.withLock { _showsSourcePreviews = newValue } }
    }

    public func addInput(id: UUID) -> SourceInput {
        let input = SourceInput(id: id, pipeline: self)
        lock.withLock { inputs[id] = input }
        return input
    }

    public func removeInput(_ id: UUID) {
        let (input, isMain) = lock.withLock { (inputs.removeValue(forKey: id), layout.main == id) }
        input?.disconnect()
        if isMain { queue.async { self.preview.clear() } }
    }

    /// `sound` changes only the source whose sound is recorded.
    public func setScene(_ layout: SceneLayout, audioSource: UUID?, sound: SoundAdjustment = SoundAdjustment()) {
        let inputs = lock.withLock { self.layout = layout; self.audioSource = audioSource; audioDelay = sound.delay; return self.inputs }
        for (id, input) in inputs { input.adjust(id == audioSource ? sound : SoundAdjustment()) }
    }

    /// The current time on the recording's timeline, which follows the source of the sound.
    public func timelineNow() -> Double {
        hostSeconds() - (lock.withLock { audioSource.flatMap { inputs[$0] } }?.clockLag ?? 0)
    }

    /// Plays the sound as it is recorded, whether or not a recording is running.
    public func setHeadphones(_ headphones: HeadphoneMonitor?) { lock.withLock { self.headphones = headphones } }

    public func setRecorder(_ recorder: Recorder?) { lock.withLock { self.recorder = recorder } }

    func receiveVideo(_ buffer: CVPixelBuffer, from id: UUID, time: Double, lag: Double, frameRate: Double) {
        let accepted = lock.withLock {
            guard id == layout.main else { return false }
            // Never let work pile up: a skipped frame is far better than running out of memory.
            guard waiting < 4 else { _skippedFrames += 1; return false }
            waiting += 1
            return true
        }
        guard accepted else { return }
        let master = lock.withLock { audioSource.flatMap { inputs[$0] } }
        var aligned = time
        if let master, master.id != id { aligned = SourceClock.align(time, lag: lag, to: master.clockLag) }
        let frameTime = aligned
        queue.async { [self] in
            let (layout, second, recorder) = lock.withLock { (self.layout, self.layout.visibleInset.flatMap { inputs[$0] }, self.recorder) }
            defer { lock.withLock { waiting -= 1 } }
            var output = buffer
            if let inset = second?.recentFrame(now: hostSeconds()) {
                guard let combined = compositor.combine(main: buffer, inset: inset, layout: layout) else {
                    return lock.withLock { _skippedFrames += 1 }
                }
                output = combined
            }
            recorder?.appendVideo(output, time: frameTime, frameRate: frameRate)
            preview.show(output)
        }
    }

    func receiveAudio(_ samples: [Float], sampleRate: Double, from id: UUID, time: Double) {
        let (isUsed, recorder, headphones, delay) = lock.withLock { (id == audioSource, self.recorder, self.headphones, audioDelay) }
        guard isUsed else { return }
        headphones?.write(samples, sampleRate: sampleRate)
        recorder?.appendAudio(samples, sampleRate: sampleRate, time: time + delay)
    }
}
