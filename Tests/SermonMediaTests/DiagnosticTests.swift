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
        try await run("1080p30", 1920, 1080, 30, 45)
        try await run("1080p60", 1920, 1080, 59.94, 20)
        try await run("4K30", 3840, 2160, 30, 20)
        try await run("sleepdisplay", 1920, 1080, 30, 25) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]; try? p.run()
        }
    }
}
