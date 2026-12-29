import AVFoundation
import CaptureBridge
import SermonCore

/// One connected video source or sound device: its clock, sound level, newest frame and small preview.
public final class SourceInput: NSObject, CaptureSink, @unchecked Sendable {
    public struct Status: Sendable, Equatable {
        public var lastVideo: Double?
        public var lastAudio: Double?
        public var lastLoudAudio: Double?
        public var width = 0
        public var height = 0
        public var frameRate = 0.0
        /// Peak level per channel in dBFS since the status was last read.
        public var left: Float = -100
        public var right: Float = -100
        /// Whether the sound arrived already distorted, and by how many decibels loud moments were held back, since then.
        public var isCut = false
        public var heldBack: Float = 0
        /// Totals since connecting, for the troubleshooting log.
        public var videoFrames = 0
        public var audioPackets = 0
        public var clockRestarts = 0
        public init() {}

        /// Uses another source's sound with this one's picture.
        public mutating func takeSound(from other: Status) {
            (left, right, lastLoudAudio, isCut, heldBack) = (other.left, other.right, other.lastLoudAudio, other.isCut, other.heldBack)
        }
    }

    public let id: UUID
    public let preview = PreviewRenderer()
    private weak var pipeline: CapturePipeline?
    private let lock = NSLock()
    private var clock = SourceClock()
    private var status = Status()
    private var peaks: (Float, Float) = (0, 0)
    private var isCut = false
    private var heldBack: Float = 0
    private var rumble = RumbleFilter()
    private var gain = AudioGain()
    private var newest: (buffer: CVPixelBuffer, time: Double)?
    private var source: CaptureSource?

    public init(id: UUID, pipeline: CapturePipeline) {
        self.id = id
        self.pipeline = pipeline
    }

    public func connect(_ source: CaptureSource) throws {
        disconnect()
        try source.start(with: self)
        self.source = source
    }

    public func disconnect() {
        source?.stop()
        source = nil
        lock.withLock { status = Status(); clock.reset(); newest = nil }
        preview.clear()
    }

    /// Reads the status and restarts the peak meters.
    public func readStatus() -> Status {
        lock.withLock {
            var result = status
            func decibels(_ v: Float) -> Float { v > 0.00001 ? 20 * log10(v) : -100 }
            result.left = decibels(peaks.0)
            result.right = decibels(peaks.1)
            (result.isCut, result.heldBack) = (isCut, heldBack)
            peaks = (0, 0)
            (isCut, heldBack) = (false, 0)
            return result
        }
    }

    /// The meters show the result.
    func adjust(_ sound: SoundAdjustment) {
        lock.withLock {
            gain.decibels = sound.gain
            gain.isMuted = sound.isMuted
            rumble.isOn = sound.reducesRumble
        }
    }

    var clockLag: Double { lock.withLock { clock.lag } }

    /// Reads the status without touching the meters.
    public func peekStatus() -> Status { lock.withLock { status } }

    /// The latest picture, unless the source has gone quiet.
    func recentFrame(now: Double) -> CVPixelBuffer? {
        lock.withLock { newest.flatMap { now - $0.time < 3 ? $0.buffer : nil } }
    }

    /// The latest picture, for the Lighting tab.
    public func currentFrame() -> CameraFrame? { recentFrame(now: hostSeconds()).map(CameraFrame.init) }

    // MARK: CaptureSink

    public func didReceiveVideo(_ pixelBuffer: CVPixelBuffer, time: Double, frameRate: Double) {
        let now = hostSeconds()
        let (hostTime, lag) = lock.withLock {
            status.lastVideo = now
            status.width = CVPixelBufferGetWidth(pixelBuffer)
            status.height = CVPixelBufferGetHeight(pixelBuffer)
            status.frameRate = frameRate
            status.videoFrames += 1
            newest = (pixelBuffer, now)
            let hostTime = clock.hostTime(source: time, now: now)
            return (hostTime, clock.lag)
        }
        pipeline?.receiveVideo(pixelBuffer, from: id, time: hostTime, lag: lag, frameRate: frameRate)
        if pipeline?.showsSourcePreviews == true { preview.show(pixelBuffer) }
    }

    public func didReceiveAudio(_ samples: UnsafePointer<Float>, frames: Int, sampleRate: Double, time: Double) {
        let now = hostSeconds()
        var sound = Array(UnsafeBufferPointer(start: samples, count: frames * 2))
        func peak() -> (Float, Float) {
            var left: Float = 0, right: Float = 0
            for i in 0..<frames {
                left = max(left, abs(sound[i * 2]))
                right = max(right, abs(sound[i * 2 + 1]))
            }
            return (left, right)
        }
        var (left, right) = peak()
        // Hiss that was made louder is still silence.
        let isMoreThanHiss = max(left, right) > pow(10, (Health.silenceLevel - 10) / 20)
        let arrivedCut = max(left, right) >= 0.999 && SoundWatch.isCut(sound)
        let isChanged = lock.withLock {
            isCut = isCut || arrivedCut
            rumble.process(&sound, sampleRate: sampleRate)
            let isChanged = rumble.isOn || !gain.isUnchanged
            heldBack = max(heldBack, gain.process(&sound, sampleRate: sampleRate))
            return isChanged
        }
        if isChanged { (left, right) = peak() }
        let isLoud = isMoreThanHiss && max(left, right) > pow(10, Health.silenceLevel / 20)
        let hostTime = lock.withLock {
            peaks = (max(peaks.0, left), max(peaks.1, right))
            status.audioPackets += 1
            status.lastAudio = now
            if isLoud { status.lastLoudAudio = now }
            return clock.hostTime(source: time, now: now)
        }
        pipeline?.receiveAudio(sound, sampleRate: sampleRate, from: id, time: hostTime)
    }

    public func clockDidRestart() { lock.withLock { clock.reset(); status.clockRestarts += 1 } }
}

/// Shows frames on screen as soon as they arrive.
public final class PreviewRenderer: @unchecked Sendable {
    public let layer = AVSampleBufferDisplayLayer()
    private let queue = DispatchQueue(label: "SermonRecord.preview", qos: .userInteractive)

    init() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    func clear() {
        queue.async { self.layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil) }
    }

    func show(_ buffer: CVPixelBuffer) { queue.async { self.enqueue(buffer) } }

    private func enqueue(_ buffer: CVPixelBuffer) {
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        guard renderer.isReadyForMoreMediaData else { return }
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        renderer.enqueue(sample)
    }
}
