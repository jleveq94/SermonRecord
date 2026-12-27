import AVFoundation
import CaptureBridge
import Network
import SermonCore
import XCTest
@testable import SermonMedia

final class MediaTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func buffer(_ width: Int, _ height: Int, _ format: OSType = kCVPixelFormatType_422YpCbCr8, shade: UInt8) -> CVPixelBuffer {
        var result: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &result)
        CVPixelBufferLockBaseAddress(result!, [])
        memset(CVPixelBufferGetBaseAddress(result!)!, Int32(shade), CVPixelBufferGetDataSize(result!))
        CVPixelBufferUnlockBaseAddress(result!, [])
        return result!
    }

    private func recording(width: Int = 1280, height: Int = 720, seconds: Double = 6, rate: Double = 48_000,
                           level: Double = 0.3, skipping gap: Range<Double> = 0..<0, resizeAfter: Double = .infinity) async throws -> (URL, Recorder) {
        let url = folder.appendingPathComponent("\(UUID().uuidString).mov")
        let recorder = Recorder(url: url, quality: .recommended, resolution: .source)
        let samples = Int(rate / 30)
        for frame in 0..<Int(seconds * 30) {
            let time = Double(frame) / 30
            if !gap.contains(time) {
                let picture = time < resizeAfter ? buffer(width, height, shade: UInt8(60 + frame % 100)) : buffer(640, 480, kCVPixelFormatType_32BGRA, shade: 90)
                recorder.appendVideo(picture, time: 1000 + time, frameRate: 30)
                let tone = (0..<samples * 2).map { Float(sin(Double($0 / 2) * 0.05) * level) }
                recorder.appendAudio(tone, sampleRate: rate, time: 1000 + time)
            }
            recorder.tick(now: 1000 + time)
            // Feed at roughly the speed the encoder can take.
            try await Task.sleep(for: .milliseconds(width > 2000 ? 60 : 12))
        }
        let hasFile = await recorder.finish()
        XCTAssertTrue(hasFile)
        XCTAssertNil(recorder.stats.error)
        return (url, recorder)
    }

    private func inspect(_ url: URL) async throws -> (video: Double, audio: Double, size: CGSize, codec: FourCharCode) {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video), audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let video = try XCTUnwrap(videoTracks.first), audio = try XCTUnwrap(audioTracks.first)
        let (range, size, formats) = try await video.load(.timeRange, .naturalSize, .formatDescriptions)
        let audioRange = try await audio.load(.timeRange)
        return (range.duration.seconds, audioRange.duration.seconds, size, CMFormatDescriptionGetMediaSubType(formats[0]))
    }

    func testRecordsHEVCAndTrims() async throws {
        let (url, _) = try await recording()
        let info = try await inspect(url)
        XCTAssertEqual(info.codec, kCMVideoCodecType_HEVC)
        XCTAssertEqual(info.size, CGSize(width: 1280, height: 720))
        XCTAssertEqual(info.video, 6, accuracy: 0.2)
        XCTAssertEqual(info.audio, info.video, accuracy: 0.15)

        let trimmed = folder.appendingPathComponent("trimmed.mp4"), audio = folder.appendingPathComponent("audio.m4a")
        for _ in 0..<2 { // the second time replaces the first
            try await Exporter.trim(url, from: 1.5, to: 4.5, destination: trimmed) { _ in }
        }
        let result = try await inspect(trimmed)
        XCTAssertEqual(result.codec, kCMVideoCodecType_HEVC)
        XCTAssertEqual(result.video, 3, accuracy: 0.15)
        try await Exporter.audio(trimmed, destination: audio) { _ in }
        let length = await Exporter.duration(audio)
        XCTAssertEqual(try XCTUnwrap(length), 3, accuracy: 0.2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }, [])
    }

    /// Quiet and loud recordings end up equally loud, in step with the picture, and the recording itself isn't touched.
    func testEvensOutTheVolume() async throws {
        for level in [0.02, 0.8] {
            let (url, _) = try await recording(seconds: 8, level: level, skipping: 3..<5)
            let original = try Data(contentsOf: url), asset = AVURLAsset(url: url)
            let all = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
            let change = try await VolumeEvener.change(for: asset, all) { _ in }
            XCTAssertEqual(try XCTUnwrap(change), level < 0.1 ? 18 : -14, accuracy: 3)

            let trimmed = folder.appendingPathComponent("even.mp4"), audio = folder.appendingPathComponent("even.m4a")
            try await Exporter.trim(url, from: 1.5, to: 7.5, evensVolume: true, destination: trimmed) { _ in }
            try await Exporter.audio(url, evensVolume: true, destination: audio) { _ in }
            let result = try await inspect(trimmed)
            XCTAssertEqual(result.codec, kCMVideoCodecType_HEVC)
            XCTAssertEqual(result.size, CGSize(width: 1280, height: 720))
            XCTAssertEqual(result.video, 6, accuracy: 0.15)
            XCTAssertEqual(result.audio, 6, accuracy: 0.15)
            let length = await Exporter.duration(audio)
            XCTAssertEqual(try XCTUnwrap(length), all.duration.seconds, accuracy: 0.15)
            for file in [trimmed, audio] {
                let even = AVURLAsset(url: file)
                let left = try await VolumeEvener.change(for: even, CMTimeRange(start: .zero, duration: try await even.load(.duration))) { _ in }
                XCTAssertLessThan(abs(left ?? 0), 1, "\(file.lastPathComponent) at level \(level)")
            }
            let before = try await soundReturns(url, after: 4), after = try await soundReturns(trimmed, after: 2.5)
            XCTAssertEqual(after, before - 1.5, accuracy: 0.03, "in step with the picture")
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }, [])
    }

    /// When the sound comes back after a silent moment.
    private func soundReturns(_ url: URL, after start: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        var frame = 0, found: Int?
        try await VolumeEvener.read(asset, CMTimeRange(start: .zero, duration: try await asset.load(.duration)), progress: { _ in }) { samples in
            for i in stride(from: 0, to: samples.count, by: 2) where found == nil && frame + i / 2 > Int(start * 48_000) && abs(samples[i]) > 0.01 { found = frame + i / 2 }
            frame += samples.count / 2
        }
        return Double(try XCTUnwrap(found)) / 48_000
    }

    func testNoticesSoundThatArrivesDistorted() {
        let (pipeline, input) = onePipeline()
        let clean = (0..<3200).map { Float(sin(Double($0 / 2) * 0.05)) }
        input.didReceiveAudio(clean.map { $0 * 0.9 }, frames: 1600, sampleRate: 48_000, time: 0)
        XCTAssertFalse(input.readStatus().isCut)
        input.didReceiveAudio(clean.map { min(max($0 * 3, -1), 1) }, frames: 1600, sampleRate: 48_000, time: 0.1)
        XCTAssertTrue(input.readStatus().isCut)
        XCTAssertFalse(input.readStatus().isCut, "only once")
        input.adjust(SoundAdjustment(gain: 12))
        for i in 0..<10 { input.didReceiveAudio(clean.map { $0 * 0.9 }, frames: 1600, sampleRate: 48_000, time: 0.2 + Double(i) / 30) }
        XCTAssertGreaterThan(input.readStatus().heldBack, 6)
        withExtendedLifetime(pipeline) {}
    }

    func testRecords4K() async throws {
        let (url, _) = try await recording(width: 3840, height: 2160, seconds: 2)
        let info = try await inspect(url)
        XCTAssertEqual(info.size, CGSize(width: 3840, height: 2160))
        XCTAssertEqual(info.codec, kCMVideoCodecType_HEVC)
    }

    func testStaysInSyncWhenCameraDropsOut() async throws {
        let (url, _) = try await recording(seconds: 9, skipping: 2..<6)
        let info = try await inspect(url)
        XCTAssertEqual(info.video, 9, accuracy: 0.2)
        XCTAssertEqual(info.audio, 9, accuracy: 0.2)
    }

    func testChangeOfSizeAndSampleRate() async throws {
        let (url, _) = try await recording(seconds: 4, rate: 44_100, resizeAfter: 2)
        let info = try await inspect(url)
        XCTAssertEqual(info.size, CGSize(width: 1280, height: 720))
        XCTAssertEqual(info.video, 4, accuracy: 0.2)
        XCTAssertEqual(info.audio, 4, accuracy: 0.2)
    }

    /// Copies the file mid-recording, which is what a power cut would leave behind.
    func testInterruptedFileIsPlayable() async throws {
        let url = folder.appendingPathComponent("a.mov")
        let recorder = Recorder(url: url, quality: .smaller, resolution: .source)
        for frame in 0..<(30 * 25) {
            let time = Double(frame) / 30
            recorder.appendVideo(buffer(640, 360, shade: UInt8(frame % 200)), time: time, frameRate: 30)
            recorder.appendAudio([Float](repeating: 0.1, count: 3200), sampleRate: 48_000, time: time)
            try await Task.sleep(for: .milliseconds(8))
        }
        let copy = folder.appendingPathComponent("b.mov")
        try FileManager.default.copyItem(at: url, to: copy)
        let length = await Exporter.duration(copy)
        XCTAssertGreaterThan(try XCTUnwrap(length), 9)
        _ = await recorder.finish()
    }

    func testPipelineWithTestPattern() async throws {
        let (pipeline, input) = onePipeline()
        try input.connect(TestPatternSource(width: 1280, height: 720))
        let url = folder.appendingPathComponent("p.mov")
        let recorder = Recorder(url: url, quality: .recommended, resolution: .source)
        pipeline.setRecorder(recorder)
        try await Task.sleep(for: .seconds(4))
        let status = input.readStatus()
        XCTAssertEqual(status.height, 720)
        XCTAssertGreaterThan(status.left, -20)
        pipeline.setRecorder(nil)
        let hasFile = await recorder.finish()
        XCTAssertTrue(hasFile)
        input.disconnect()
        let info = try await inspect(url)
        XCTAssertEqual(info.video, 4, accuracy: 0.7)
        XCTAssertEqual(info.audio, info.video, accuracy: 0.2)
    }

    func testNothingRecordedWithoutVideo() async {
        let recorder = Recorder(url: folder.appendingPathComponent("none.mov"), quality: .recommended, resolution: .source)
        let hasFile = await recorder.finish()
        XCTAssertFalse(hasFile)
    }

    func testMissingDriversAreReported() throws {
        try XCTSkipIf(DeckLinkSource.isDriverInstalled, "Desktop Video is installed here")
        XCTAssertEqual(DeckLinkSource.deviceNames(), [])
        XCTAssertThrowsError(try DeckLinkSource(deviceName: "x", mode: 0, leftChannel: 1, rightChannel: 2).start(with: onePipeline().1))
        if !NDISource.isRuntimeInstalled { XCTAssertThrowsError(try NDISource(sourceName: "x").start(with: onePipeline().1)) }
    }

    @MainActor
    func testControlServer() async throws {
        let server = ControlServer()
        var commands: [RemoteCommand] = []
        server.onCommand = { if $0 == .stopRecording { throw ExportError.failed("no") }; commands.append($0) }
        server.start(port: 48_771, passcode: "1234")
        for _ in 0..<50 where server.port == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(server.port, 48_771)
        var state = RemoteState(); state.recording = true
        server.publish(state)

        func talk(_ text: String) async throws -> String {
            let connection = NWConnection(host: "127.0.0.1", port: 48_771, using: .tcp)
            connection.start(queue: .main)
            connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
            var reply = Data()
            for _ in 0..<4 {
                let chunk: Data? = await withCheckedContinuation { done in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 9000) { data, _, _, _ in done.resume(returning: data) }
                }
                guard let chunk else { break }
                reply += chunk
                if String(decoding: reply, as: UTF8.self).contains("\"error\"") { break }
            }
            connection.cancel()
            return String(decoding: reply, as: UTF8.self)
        }
        let refused = try await talk("{\"cmd\":\"hello\",\"passcode\":\"0\"}\n")
        XCTAssertTrue(refused.contains("bad_passcode"))
        let early = try await talk("{\"cmd\":\"record_start\"}\n")
        XCTAssertTrue(early.contains("not_authorized"))
        XCTAssertEqual(commands, [])
        let good = try await talk("{\"cmd\":\"hello\",\"passcode\":\"1234\"}\n{\"cmd\":\"record_start\"}\n{\"cmd\":\"record_stop\"}\n")
        XCTAssertTrue(good.contains("\"recording\":true"), good)
        XCTAssertTrue(good.contains("rejected"), good)
        XCTAssertEqual(commands, [.startRecording])
        server.stop()
    }
}

/// A pipeline with one source, shown full screen and heard.
func onePipeline() -> (CapturePipeline, SourceInput) {
    let pipeline = CapturePipeline(), id = UUID()
    let input = pipeline.addInput(id: id)
    var scene = SceneLayout()
    scene.main = id
    pipeline.setScene(scene, audioSource: id)
    return (pipeline, input)
}

final class PictureInPictureTests: XCTestCase {
    /// Records a gray main source with a white 4K inset, then reads the pixels back from the finished movie.
    func testRecordsBothPictures() async throws {
        let pipeline = CapturePipeline(), a = UUID(), b = UUID()
        let main = pipeline.addInput(id: a), inset = pipeline.addInput(id: b)
        var scene = SceneLayout()
        (scene.main, scene.inset, scene.mode, scene.corner) = (a, b, .pictureInPicture, .topLeft)
        pipeline.setScene(scene, audioSource: a)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = Recorder(url: url, quality: .maximum, resolution: .source)
        pipeline.setRecorder(recorder)
        let gray = flat(1280, 720, 80), white = flat(3840, 2160, 220)
        let quiet = [Float](repeating: 0.1, count: 3200)
        // Real time, because a busy Mac can take much longer than a frame per frame.
        let start = hostSeconds()
        var swapped: Double?
        while true {
            let time = hostSeconds() - start
            if let swapped, time > swapped + 1.2 { break }
            if swapped == nil, time > 1.5 { scene.swap(); pipeline.setScene(scene, audioSource: a); swapped = time }
            inset.didReceiveVideo(white, time: time, frameRate: 30)
            main.didReceiveVideo(gray, time: time, frameRate: 30)
            main.didReceiveAudio(quiet, frames: 1600, sampleRate: 48_000, time: time)
            try await Task.sleep(for: .milliseconds(33))
        }
        pipeline.setRecorder(nil)
        let hasFile = await recorder.finish()
        XCTAssertTrue(hasFile)
        XCTAssertNil(recorder.stats.error)
        // A slow virtual Mac may need a moment to set up scaling, at the start and after the swap.
        XCTAssertLessThan(pipeline.skippedFrames, 6)

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let before = try await generator.image(at: CMTime(seconds: 0.7, preferredTimescale: 600)).image
        XCTAssertEqual(before.width, 1280)
        XCTAssertGreaterThan(brightness(before, 0.1, 0.1), 180, "small picture, top left")
        XCTAssertLessThan(brightness(before, 0.8, 0.8), 110, "main picture")
        let after = try await generator.image(at: CMTime(seconds: swapped! + 0.6, preferredTimescale: 600)).image
        XCTAssertLessThan(brightness(after, 0.1, 0.1), 110, "small picture after swapping")
        XCTAssertGreaterThan(brightness(after, 0.8, 0.8), 180, "main picture after swapping")
    }

    private func flat(_ width: Int, _ height: Int, _ luma: UInt8) -> CVPixelBuffer {
        var result: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_422YpCbCr8, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &result)
        CVPixelBufferLockBaseAddress(result!, [])
        let base = CVPixelBufferGetBaseAddress(result!)!.assumingMemoryBound(to: UInt8.self)
        for i in 0..<CVPixelBufferGetDataSize(result!) { base[i] = i % 2 == 0 ? 128 : luma }
        CVPixelBufferUnlockBaseAddress(result!, [])
        return result!
    }

    /// Red value at a position given as fractions from the top left.
    private func brightness(_ image: CGImage, _ x: Double, _ y: Double) -> Int {
        var pixel = [UInt8](repeating: 0, count: 4)
        let area = CGRect(x: -Double(image.width) * x, y: -Double(image.height) * (1 - y), width: Double(image.width), height: Double(image.height))
        pixel.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: area)
        }
        return Int(pixel[0])
    }
}

final class UnevenTimingTests: XCTestCase {
    /// Frames about a millisecond apart, as a Mac that is catching up after a hiccup delivers them.
    func testBurstsInEveryMode() async throws {
        for mode in [Recorder.Mode.normal, .simple, .h264] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            defer { try? FileManager.default.removeItem(at: url) }
            let recorder = Recorder(url: url, quality: .recommended, resolution: .source, mode: mode)
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_422YpCbCr8, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &buffer)
            for frame in 0..<450 {
                let time = Double(frame / 10) / 3 + Double(frame % 10) * 0.0012 + Double(frame % 3) * 0.0004
                recorder.appendVideo(buffer!, time: 9 + time, frameRate: 30)
                recorder.appendAudio([Float](repeating: 0.1, count: 3200), sampleRate: 48_000, time: 9 + Double(frame) / 30)
                try await Task.sleep(for: .milliseconds(8))
            }
            let hasFile = await recorder.finish()
            XCTAssertTrue(hasFile)
            XCTAssertNil(recorder.stats.error, "\(mode)")
            let length = await Exporter.duration(url)
            XCTAssertGreaterThan(try XCTUnwrap(length), 14)
        }
    }
}
