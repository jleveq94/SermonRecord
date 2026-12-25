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
                           skipping gap: Range<Double> = 0..<0, resizeAfter: Double = .infinity) async throws -> (URL, Recorder) {
        let url = folder.appendingPathComponent("\(UUID().uuidString).mov")
        let recorder = Recorder(url: url, quality: .recommended, resolution: .source)
        let samples = Int(rate / 30)
        for frame in 0..<Int(seconds * 30) {
            let time = Double(frame) / 30
            if !gap.contains(time) {
                let picture = time < resizeAfter ? buffer(width, height, shade: UInt8(60 + frame % 100)) : buffer(640, 480, kCVPixelFormatType_32BGRA, shade: 90)
                recorder.appendVideo(picture, time: 1000 + time, frameRate: 30)
                let tone = (0..<samples * 2).map { Float(sin(Double($0 / 2) * 0.05) * 0.3) }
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
        let pipeline = CapturePipeline()
        try pipeline.connect(TestPatternSource(width: 1280, height: 720))
        let url = folder.appendingPathComponent("p.mov")
        let recorder = Recorder(url: url, quality: .recommended, resolution: .source)
        pipeline.setRecorder(recorder)
        try await Task.sleep(for: .seconds(4))
        let status = pipeline.readStatus()
        XCTAssertEqual(status.height, 720)
        XCTAssertGreaterThan(status.left, -20)
        pipeline.setRecorder(nil)
        let hasFile = await recorder.finish()
        XCTAssertTrue(hasFile)
        pipeline.disconnect()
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
        XCTAssertThrowsError(try DeckLinkSource(deviceName: "x", mode: 0).start(with: CapturePipeline()))
        if !NDISource.isRuntimeInstalled { XCTAssertThrowsError(try NDISource(sourceName: "x").start(with: CapturePipeline())) }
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
