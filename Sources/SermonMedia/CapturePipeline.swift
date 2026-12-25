import AVFoundation
import CaptureBridge
import SermonCore

/// Connects the video source to the preview, the level meters and the recorder.
public final class CapturePipeline: NSObject, CaptureSink, @unchecked Sendable {
    public struct Status: Sendable, Equatable {
        public var lastVideo: Double?
        public var lastLoudAudio: Double?
        public var width = 0
        public var height = 0
        public var frameRate = 0.0
        /// Peak level per channel in dBFS since the status was last read.
        public var left: Float = -100
        public var right: Float = -100
        public init() {}
    }

    public let previewLayer = AVSampleBufferDisplayLayer()
    private let previewQueue = DispatchQueue(label: "SermonRecord.preview", qos: .userInteractive)
    private let lock = NSLock()
    private var clock = SourceClock()
    private var status = Status()
    private var peaks: (Float, Float) = (0, 0)
    private var recorder: Recorder?
    private var source: CaptureSource?

    public override init() {
        super.init()
        previewLayer.videoGravity = .resizeAspect
        previewLayer.backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    public func connect(_ source: CaptureSource) throws {
        disconnect()
        try source.start(with: self)
        self.source = source
    }

    public func disconnect() {
        source?.stop()
        source = nil
        lock.withLock { status = Status(); clock.reset() }
        previewQueue.async { self.previewLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil) }
    }

    public func setRecorder(_ recorder: Recorder?) { lock.withLock { self.recorder = recorder } }

    /// Reads the status and restarts the peak meters.
    public func readStatus() -> Status {
        lock.withLock {
            var result = status
            func decibels(_ v: Float) -> Float { v > 0.00001 ? 20 * log10(v) : -100 }
            result.left = decibels(peaks.0)
            result.right = decibels(peaks.1)
            peaks = (0, 0)
            return result
        }
    }

    // MARK: CaptureSink

    public func didReceiveVideo(_ pixelBuffer: CVPixelBuffer, time: Double, frameRate: Double) {
        let now = hostSeconds()
        let (hostTime, recorder) = lock.withLock {
            status.lastVideo = now
            status.width = CVPixelBufferGetWidth(pixelBuffer)
            status.height = CVPixelBufferGetHeight(pixelBuffer)
            status.frameRate = frameRate
            return (clock.hostTime(source: time, now: now), self.recorder)
        }
        recorder?.appendVideo(pixelBuffer, time: hostTime, frameRate: frameRate)
        previewQueue.async { self.show(pixelBuffer) }
    }

    public func didReceiveAudio(_ samples: UnsafePointer<Float>, frames: Int, sampleRate: Double, time: Double) {
        let now = hostSeconds()
        var left: Float = 0, right: Float = 0
        for i in 0..<frames {
            left = max(left, abs(samples[i * 2]))
            right = max(right, abs(samples[i * 2 + 1]))
        }
        let isLoud = max(left, right) > pow(10, Health.silenceLevel / 20)
        let (hostTime, recorder) = lock.withLock {
            peaks = (max(peaks.0, left), max(peaks.1, right))
            if isLoud { status.lastLoudAudio = now }
            return (clock.hostTime(source: time, now: now), self.recorder)
        }
        recorder?.appendAudio(Array(UnsafeBufferPointer(start: samples, count: frames * 2)), sampleRate: sampleRate, time: hostTime)
    }

    public func clockDidRestart() { lock.withLock { clock.reset() } }

    private func show(_ buffer: CVPixelBuffer) {
        let renderer = previewLayer.sampleBufferRenderer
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
