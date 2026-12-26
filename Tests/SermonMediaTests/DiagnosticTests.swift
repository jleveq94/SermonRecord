import AVFoundation
import VideoToolbox
import SermonCore
import XCTest
@testable import SermonMedia

final class DiagnosticTests: XCTestCase {
    func note(_ s: String) { print("DIAG \(s)") }
    func run(_ name: String, _ w: Int, _ h: Int, _ fps: Double, _ seconds: Int, during: (() -> Void)? = nil) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let pipeline = CapturePipeline()
        try pipeline.connect(TestPatternSource(width: w, height: h, frameRate: fps))
        try await Task.sleep(for: .seconds(1))
        let r = Recorder(url: url, quality: .recommended, resolution: .source)
        pipeline.setRecorder(r)
        for i in 0..<seconds * 2 {
            r.tick(now: hostSeconds())
            if i == 16 { during?() }
            if let e = r.stats.error { note("\(name) FAILED at \(r.stats.duration)s dropped \(r.stats.droppedFrames): \(e)"); break }
            try await Task.sleep(for: .milliseconds(500))
        }
        pipeline.setRecorder(nil)
        _ = await r.finish()
        note("\(name) end \(r.stats.duration)s dropped \(r.stats.droppedFrames) error \(r.stats.error ?? "none")")
        pipeline.disconnect()
    }
    func testDiagnose() async throws {
        guard ProcessInfo.processInfo.environment["DIAG"] != nil else { throw XCTSkip("diagnostics only") }
        var list: CFArray?
        VTCopyVideoEncoderList(nil, &list)
        for e in (list as? [[String: Any]]) ?? [] where (e["CodecType"] as? UInt32) == kCMVideoCodecType_HEVC { note("encoder \(e["EncoderID"] ?? "?") hw=\(e["IsHardwareAccelerated"] ?? "no")") }
        note(ProcessInfo.processInfo.operatingSystemVersionString)
        for (name, times) in patterns() {
            for size in [(1920, 1080), (1280, 720)] { try await stress("\(name) \(size.1)", size.0, size.1, times) }
        }
    }

    /// Frame times that a busy Mac or an unsteady network could produce.
    func patterns() -> [(String, [Double])] {
        var even: [Double] = [], jitter: [Double] = [], pairs: [Double] = [], bursts: [Double] = [], bursts3: [Double] = [], gaps: [Double] = []
        for i in 0..<900 {
            let t: Double = Double(i) / 30
            let group: Double = Double(i / 10) / 3
            let step: Double = Double(i % 10)
            even.append(t)
            jitter.append(t + Double.random(in: 0...0.03))
            pairs.append(i % 2 == 0 ? t + 0.0321 : t)
            bursts.append(group + step * 0.0012)
            bursts3.append(group + step * 0.003)
            var g: Double = t
            if t > 10 { g += 4 }
            if t > 20 { g += 0.9 }
            gaps.append(g)
        }
        return [("even", even), ("jitter", jitter), ("pairs1.2ms", pairs), ("bursts1.2ms", bursts), ("bursts3ms", bursts3), ("gaps", gaps)]
    }

    func stress(_ name: String, _ w: Int, _ h: Int, _ times: [Double]) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = Recorder(url: url, quality: .recommended, resolution: .source)
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_422YpCbCr8, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h, kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &pool)
        for (i, t) in times.enumerated() {
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool!, &b)
            CVPixelBufferLockBaseAddress(b!, []); memset(CVPixelBufferGetBaseAddress(b!)!, Int32(i % 200), CVPixelBufferGetDataSize(b!)); CVPixelBufferUnlockBaseAddress(b!, [])
            r.appendVideo(b!, time: 50 + t, frameRate: 30)
            r.appendAudio([Float](repeating: 0.1, count: 3200), sampleRate: 48_000, time: 50 + Double(i) / 30)
            if i % 15 == 0 { r.tick(now: 50 + max(t, Double(i) / 30)) }
            try await Task.sleep(for: .milliseconds(5))
            if r.stats.error != nil { break }
        }
        let e = r.stats.error, at = r.stats.duration
        _ = await r.finish()
        let during: String = e == nil ? "ok" : "FAILED at \(at) \(e!)"
        let final: String = r.stats.error ?? "ok"
        note("\(name): \(during) dropped \(r.stats.droppedFrames) final \(final)")
    }
}
