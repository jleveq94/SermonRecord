import AVFoundation
import SermonCore
import VideoToolbox

public func hostSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }

/// Writes one movie file: HEVC video and AAC audio.
///
/// The file is written in ten-second fragments, so a crash or power cut loses at most the last few seconds.
/// It opens on the first video frame, because that is when the picture size is known.
public final class Recorder: @unchecked Sendable {
    public struct Stats: Sendable {
        public var hasStarted = false
        public var duration = 0.0
        public var droppedFrames = 0
        public var error: String?
        public init() {}
    }

    /// Simpler encoding, used after a failure.
    public enum Mode: Int, Sendable {
        case normal
        /// Without out-of-order frames, which not every encoder handles well when frame timing is uneven.
        case simple
        /// H.264, handled by a different encoder. Files are larger for the same quality.
        case h264
    }

    public let url: URL
    public let mode: Mode
    private let quality: QualityPreset
    private let resolution: ResolutionLimit
    private let queue = DispatchQueue(label: "SermonRecord.recorder", qos: .userInitiated)
    private let lock = NSLock()
    private var _stats = Stats()
    public var stats: Stats { lock.withLock { _stats } }

    // Everything below is used only on `queue`.
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput!
    private var audioInput: AVAssetWriterInput!
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor!
    private var outputSize = (width: 0, height: 0)
    private var transfer: VTPixelTransferSession?
    private var startTime = 0.0
    private var lastVideoTime = -1.0
    private var lastBuffer: CVPixelBuffer?
    private var timeline = AudioTimeline()
    private var converter: AVAudioConverter?
    private var isDone = false
    private var minimumGap = 0.004

    private static let timeScale: CMTimeScale = 90_000
    private static let audioFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!

    public init(url: URL, quality: QualityPreset, resolution: ResolutionLimit, mode: Mode = .normal) {
        self.url = url; self.mode = mode; self.quality = quality; self.resolution = resolution
    }

    // MARK: Input. Times are host-clock seconds.

    public func appendVideo(_ buffer: CVPixelBuffer, time: Double, frameRate: Double) {
        queue.async { [self] in
            guard !isDone else { return }
            if writer == nil {
                do { try open(buffer, time: time, frameRate: frameRate) } catch { return fail(error) }
            }
            write(buffer, at: time - startTime)
        }
    }

    public func appendAudio(_ samples: [Float], sampleRate: Double, time: Double) {
        queue.async { [self] in
            guard !isDone, writer != nil else { return }
            guard sampleRate == 48_000 else {
                if let converted = convert(samples, from: sampleRate) { writeAudio(converted, at: time - startTime) }
                return
            }
            writeAudio(samples, at: time - startTime)
        }
    }

    /// Call a few times a second. If the camera or sound drops out, this holds the last picture and adds silence,
    /// so the rest of the recording stays in sync.
    public func tick(now: Double) {
        queue.async { [self] in
            guard !isDone, let writer else { return }
            if writer.status == .failed { return fail(writer.error) }
            let time = now - startTime
            if time - lastVideoTime > 0.75, let lastBuffer { write(lastBuffer, at: time - 0.25) }
            if time - Double(timeline.written) / timeline.sampleRate > 1 { writeSilence(until: time - 0.75) }
        }
    }

    /// Closes the file. The result is false if no video ever arrived, in which case there is no file.
    public func finish() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard let writer else {
                    isDone = true
                    return continuation.resume(returning: false)
                }
                // After a failure the fragments already on disk are still playable.
                guard !isDone, writer.status == .writing else {
                    isDone = true
                    return continuation.resume(returning: true)
                }
                isDone = true
                writeSilence(until: lastVideoTime)
                videoInput.markAsFinished()
                audioInput.markAsFinished()
                writer.finishWriting { [self] in
                    if writer.status == .failed { setError(writer.error) }
                    queue.async { self.lastBuffer = nil }
                    continuation.resume(returning: true)
                }
            }
        }
    }

    // MARK: Writing

    private func open(_ buffer: CVPixelBuffer, time: Double, frameRate: Double) throws {
        let size = resolution.outputSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)

        let isHD = size.height >= 720
        let isHEVC = mode != .h264
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: quality.videoBitRate(width: size.width, height: size.height, fps: frameRate) * (isHEVC ? 10 : 16) / 10,
            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
            // A key frame every two seconds keeps trimming precise and seeking quick.
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
            AVVideoAllowFrameReorderingKey: mode == .normal,
        ]
        compression[AVVideoProfileLevelKey] = isHEVC ? kVTProfileLevel_HEVC_Main_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel
        let video: [String: Any] = [
            AVVideoCodecKey: isHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: isHD ? AVVideoColorPrimaries_ITU_R_709_2 : AVVideoColorPrimaries_SMPTE_C,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: isHD ? AVVideoYCbCrMatrix_ITU_R_709_2 : AVVideoYCbCrMatrix_ITU_R_601_4,
            ],
            AVVideoCompressionPropertiesKey: compression,
        ]
        let audio: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: QualityPreset.audioBitRate,
        ]
        guard writer.canApply(outputSettings: video, forMediaType: .video), writer.canApply(outputSettings: audio, forMediaType: .audio) else {
            throw RecorderError.unsupportedFormat
        }
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: video)
        videoInput.expectsMediaDataInRealTime = true
        // Fine enough to tell any two frames apart, however unevenly they arrive.
        videoInput.mediaTimeScale = Self.timeScale
        minimumGap = max(0.004, 0.25 / max(frameRate, 1))
        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audio)
        audioInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr8,
            kCVPixelBufferWidthKey as String: size.width,
            kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else { throw writer.error ?? RecorderError.unsupportedFormat }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        outputSize = size
        startTime = time
        lock.withLock { _stats.hasStarted = true }
    }

    private func write(_ buffer: CVPixelBuffer, at time: Double) {
        guard time >= 0, lastVideoTime < 0 || time >= lastVideoTime + minimumGap, let writer, writer.status == .writing else { return }
        // Fragments and interleaving can make the writer busy for a moment. A lost frame is simply held on screen.
        guard videoInput.isReadyForMoreMediaData, let ready = conform(buffer) else { return countDrop() }
        guard adaptor.append(ready, withPresentationTime: CMTime(seconds: time, preferredTimescale: Self.timeScale)) else { return fail(writer.error) }
        lastVideoTime = time
        lastBuffer = buffer
        lock.withLock { _stats.duration = time }
    }

    /// The file's picture size is fixed once recording starts, so any other size is scaled to fit it.
    private func conform(_ buffer: CVPixelBuffer) -> CVPixelBuffer? {
        if CVPixelBufferGetWidth(buffer) == outputSize.width, CVPixelBufferGetHeight(buffer) == outputSize.height,
           CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_422YpCbCr8 { return buffer }
        if transfer == nil {
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
            if let transfer { VTSessionSetProperty(transfer, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Letterbox) }
        }
        guard let transfer, let pool = adaptor.pixelBufferPool else { return nil }
        var output: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output)
        guard let output, VTPixelTransferSessionTransferImage(transfer, from: buffer, to: output) == noErr else { return nil }
        return output
    }

    private func writeAudio(_ samples: [Float], at time: Double) {
        let frames = samples.count / 2
        let plan = timeline.plan(time: time, frames: frames)
        if plan.silence > 0 { writeSilence(frames: plan.silence) }
        guard plan.skip < frames else { return }
        append(plan.skip == 0 ? samples : Array(samples[(plan.skip * 2)...]))
    }

    private func writeSilence(until time: Double) {
        writeSilence(frames: Int(time * timeline.sampleRate) - timeline.written)
    }

    private func writeSilence(frames: Int) {
        var left = frames
        while left > 0 {
            let count = min(left, 24_000)
            guard append([Float](repeating: 0, count: count * 2)) else { return }
            left -= count
        }
    }

    /// If the writer can't take the samples, the timeline doesn't advance and the gap is later filled with silence.
    @discardableResult
    private func append(_ samples: [Float]) -> Bool {
        guard let writer, writer.status == .writing, audioInput.isReadyForMoreMediaData else { return false }
        let frames = samples.count / 2
        let bytes = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block, CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == noErr
        else { return false }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: Self.audioFormat.formatDescription, sampleCount: frames,
            presentationTimeStamp: CMTime(value: CMTimeValue(timeline.written), timescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample) == noErr, let sample else { return false }
        guard audioInput.append(sample) else { fail(writer.error); return false }
        timeline.advance(frames)
        return true
    }

    private func convert(_ samples: [Float], from rate: Double) -> [Float]? {
        guard let input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true) else { return nil }
        if converter?.inputFormat.sampleRate != rate { converter = AVAudioConverter(from: input, to: Self.audioFormat) }
        let frames = AVAudioFrameCount(samples.count / 2)
        guard let converter, let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: frames),
              let output = AVAudioPCMBuffer(pcmFormat: Self.audioFormat, frameCapacity: AVAudioFrameCount(Double(frames) * 48_000 / rate) + 64)
        else { return nil }
        source.frameLength = frames
        samples.withUnsafeBufferPointer { source.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        var isUsed = false
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = isUsed ? .noDataNow : .haveData
            defer { isUsed = true }
            return isUsed ? nil : source
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength) * 2))
    }

    private func countDrop() { lock.withLock { _stats.droppedFrames += 1 } }
    private func setError(_ error: Error?) {
        lock.withLock { _stats.error = _stats.error ?? error.map(describeError) ?? "The recording stopped unexpectedly." }
    }
    private func fail(_ error: Error?) {
        isDone = true
        setError(error)
    }
}

/// macOS often says only "The operation could not be completed", so include the codes that tell what really happened.
public func describeError(_ error: Error) -> String {
    var codes: [String] = []
    var current: NSError? = error as NSError
    while let e = current, codes.count < 5 {
        codes.append("\(e.domain) \(e.code)")
        current = e.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return "\(error.localizedDescription) (\(codes.joined(separator: ", ")))"
}

enum RecorderError: LocalizedError {
    case unsupportedFormat
    var errorDescription: String? { "This Mac can't record in this format." }
}
