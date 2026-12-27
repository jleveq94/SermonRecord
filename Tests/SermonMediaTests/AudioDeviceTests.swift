import AVFoundation
import CoreAudio
import SermonCore
import XCTest
@testable import SermonMedia

/// Plays a tone into BlackHole, a virtual sound device like Dante Virtual Soundcard, and records it back.
final class AudioDeviceTests: XCTestCase {
    private var player: AudioDeviceIOProcID?
    private var device = AudioObjectID(0)

    override func tearDown() {
        if let player { AudioDeviceStop(device, player); AudioDeviceDestroyIOProcID(device, player) }
        player = nil
    }

    private func blackHole() throws -> AudioDevice {
        guard let found = AudioDevice.inputs().first(where: { $0.name.contains("BlackHole") }) else {
            if ProcessInfo.processInfo.environment["REQUIRE_AUDIO"] != nil { XCTFail("BlackHole missing. Found: \(AudioDevice.inputs())") }
            throw XCTSkip("BlackHole not installed")
        }
        return found
    }

    /// Left at half volume and right at an eighth, so that the channels can be told apart.
    private func play(on uid: String) throws {
        device = try XCTUnwrap(AudioDevice.find(uid))
        var phase = 0.0
        let status = AudioDeviceCreateIOProcIDWithBlock(&player, device, DispatchQueue(label: "test.player", qos: .userInteractive)) { _, _, _, output, _ in
            for buffer in UnsafeMutableAudioBufferListPointer(output) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channels = Int(buffer.mNumberChannels)
                for frame in 0..<Int(buffer.mDataByteSize) / 4 / channels {
                    phase += 2 * .pi * 500 / 48_000
                    for channel in 0..<channels { data[frame * channels + channel] = Float(sin(phase)) * (channel == 0 ? 0.5 : 0.125) }
                }
            }
        }
        XCTAssertEqual(status, noErr)
        XCTAssertEqual(AudioDeviceStart(device, player), noErr)
    }

    func testRecordsChosenChannelsWithThePicture() async throws {
        let found = try blackHole()
        XCTAssertGreaterThanOrEqual(found.channels, 2)
        try play(on: found.uid)

        let pipeline = CapturePipeline(), video = UUID(), sound = UUID()
        let camera = pipeline.addInput(id: video), input = pipeline.addInput(id: sound)
        var scene = SceneLayout()
        scene.main = video
        pipeline.setScene(scene, audioSource: sound)
        try camera.connect(TestPatternSource(width: 1280, height: 720))
        // Channels the other way round, to prove that the choice is used.
        try input.connect(AudioDeviceSource(uid: found.uid, left: 2, right: 1))
        try await Task.sleep(for: .seconds(1))
        _ = input.readStatus()
        try await Task.sleep(for: .seconds(1))
        let status = input.readStatus()
        XCTAssertEqual(status.left, -18, accuracy: 1.5, "channel 2")
        XCTAssertEqual(status.right, -6, accuracy: 1.5, "channel 1")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = Recorder(url: url, quality: .recommended, resolution: .source)
        pipeline.setRecorder(recorder)
        try await Task.sleep(for: .seconds(6))
        pipeline.setRecorder(nil)
        let hasFile = await recorder.finish()
        XCTAssertTrue(hasFile)
        XCTAssertNil(recorder.stats.error)
        input.disconnect()
        camera.disconnect()

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let length = try await track.load(.timeRange).duration.seconds
        XCTAssertEqual(length, 6, accuracy: 0.8)
        let (loud, quiet) = try peaks(asset, track)
        XCTAssertEqual(loud, 0.5, accuracy: 0.12, "right channel in the file")
        XCTAssertEqual(quiet, 0.125, accuracy: 0.05, "left channel in the file")
    }

    func testLevelIsRecorded() async throws {
        let pipeline = CapturePipeline(), id = UUID(), other = UUID()
        let input = pipeline.addInput(id: id), unheard = pipeline.addInput(id: other)
        var scene = SceneLayout()
        scene.main = other
        pipeline.setScene(scene, audioSource: id, sound: SoundAdjustment(gain: 12))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = Recorder(url: url, quality: .recommended, resolution: .source)
        pipeline.setRecorder(recorder)
        try unheard.connect(TestPatternSource(width: 1280, height: 720))
        let start = hostSeconds()
        var sent = 0
        while sent < 4 * 48_000 {
            // Whatever is due by now, because a busy Mac can be late.
            let due = Int((hostSeconds() - start) * 48_000)
            if due > sent {
                let tone = (sent..<due).flatMap { i -> [Float] in
                    let v = 0.05 * Float(sin(2 * .pi * 500 * Double(i) / 48_000))
                    return [v, v / 2]
                }
                input.didReceiveAudio(tone, frames: due - sent, sampleRate: 48_000, time: Double(sent) / 48_000)
                sent = due
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        pipeline.setRecorder(nil)
        let hasFile = await recorder.finish()
        XCTAssertTrue(hasFile)
        unheard.disconnect()
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let (right, left) = try peaks(asset, try XCTUnwrap(tracks.first))
        XCTAssertEqual(left, 0.2, accuracy: 0.03, "12 dB louder in the file")
        XCTAssertEqual(right, 0.1, accuracy: 0.02)

        // The meters, and only for the sound in use.
        let quiet = [Float](repeating: 0.05, count: 3200)
        for (source, expected) in [(input, -14.0), (unheard, -26.0)] {
            _ = source.readStatus()
            source.didReceiveAudio(quiet, frames: 1600, sampleRate: 48_000, time: 0)
            source.didReceiveAudio([Float](repeating: 0.05, count: 96_000), frames: 48_000, sampleRate: 48_000, time: 0.1)
            _ = source.readStatus()
            source.didReceiveAudio(quiet, frames: 1600, sampleRate: 48_000, time: 1.1)
            XCTAssertEqual(Double(source.readStatus().left), expected, accuracy: 0.2)
        }
        // Hiss doesn't count as sound, however loud it is made.
        input.disconnect()
        input.didReceiveAudio([Float](repeating: 0.0009, count: 3200), frames: 1600, sampleRate: 48_000, time: 0)
        XCTAssertNil(input.readStatus().lastLoudAudio)
    }

    /// The headphones are BlackHole here, so that what they play can be measured.
    func testHeadphonesPlayTheRecordedSound() async throws {
        let found = try blackHole()
        XCTAssertFalse(AudioDevice.outputs().contains { $0.uid == found.uid }, "virtual devices aren't offered")
        let pipeline = CapturePipeline(), id = UUID(), listener = CapturePipeline().addInput(id: UUID())
        let input = pipeline.addInput(id: id)
        pipeline.setScene(SceneLayout(), audioSource: id, sound: SoundAdjustment(gain: 6))
        let monitor = try HeadphoneMonitor(uid: found.uid, volume: 0.5)
        pipeline.setHeadphones(monitor)
        try listener.connect(AudioDeviceSource(uid: found.uid, left: 1, right: 2))
        let start = hostSeconds()
        var sent = 0
        func play(_ seconds: Double) async throws {
            let end = sent + Int(seconds * 48_000)
            while sent < end {
                let due = Int((hostSeconds() - start) * 48_000)
                if due > sent {
                    let tone = (sent..<due).flatMap { i -> [Float] in
                        let v = 0.2 * Float(sin(2 * .pi * 500 * Double(i) / 48_000))
                        return [v, v / 4]
                    }
                    input.didReceiveAudio(tone, frames: due - sent, sampleRate: 48_000, time: Double(sent) / 48_000)
                    sent = due
                }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await play(2)
        _ = listener.readStatus()
        try await play(1)
        var status = listener.readStatus()
        XCTAssertEqual(status.left, -14, accuracy: 1.5, "6 dB louder, at half volume")
        XCTAssertEqual(status.right, -26, accuracy: 1.5)
        XCTAssertLessThan(hostSeconds() - monitor.lastPlayed, 0.5)

        pipeline.setScene(SceneLayout(), audioSource: id, sound: SoundAdjustment(isMuted: true))
        try await play(1)
        _ = listener.readStatus()
        try await play(1)
        status = listener.readStatus()
        XCTAssertLessThan(status.left, -90, "muted")
        pipeline.setHeadphones(nil)
        monitor.stop()
        listener.disconnect()
        XCTAssertThrowsError(try HeadphoneMonitor(uid: "not a device", volume: 1))
    }

    func testMissingDeviceIsReported() {
        let (_, input) = onePipeline()
        XCTAssertThrowsError(try input.connect(AudioDeviceSource(uid: "not a device", left: 1, right: 2)))
    }

    /// Typical peak of the right and left channels: the loudest sample of each packet, taking the middle packet.
    private func peaks(_ asset: AVAsset, _ track: AVAssetTrack) throws -> (right: Float, left: Float) {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVNumberOfChannelsKey: 2,
        ])
        reader.add(output)
        reader.startReading()
        var left: [Float] = [], right: [Float] = []
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: values.count * 4, destination: &values)
            left.append(stride(from: 0, to: values.count, by: 2).map { abs(values[$0]) }.max() ?? 0)
            right.append(stride(from: 1, to: values.count, by: 2).map { abs(values[$0]) }.max() ?? 0)
        }
        return (right.sorted()[right.count / 2], left.sorted()[left.count / 2])
    }
}
