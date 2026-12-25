import AVFoundation
import CaptureBridge
import NDITestSender
import SermonCore
import XCTest
@testable import SermonMedia

/// Runs a real NDI stream through the app's receiver. Skipped where the NDI runtime isn't installed.
final class NDITests: XCTestCase {
    func testReceivesAndRecordsNDI() async throws {
        guard ndi_test_sender_start("SermonRecord Test") else {
            if ProcessInfo.processInfo.environment["REQUIRE_NDI"] != nil { return XCTFail("NDI runtime missing") }
            throw XCTSkip("NDI runtime not installed")
        }
        defer { ndi_test_sender_stop() }
        XCTAssertTrue(NDISource.isRuntimeInstalled)
        var name: String?
        for _ in 0..<60 where name == nil {
            name = NDISource.sourceNames().first { $0.contains("SermonRecord Test") }
            try await Task.sleep(for: .milliseconds(250))
        }
        let pipeline = CapturePipeline()
        try pipeline.connect(NDISource(sourceName: try XCTUnwrap(name, "NDI source not found")))
        for _ in 0..<60 where pipeline.readStatus().height == 0 { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertEqual(pipeline.readStatus().height, 720)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = Recorder(url: url, quality: .recommended, resolution: .source)
        pipeline.setRecorder(recorder)
        try await Task.sleep(for: .seconds(6))
        let status = pipeline.readStatus()
        XCTAssertEqual(status.frameRate, 30)
        XCTAssertGreaterThan(status.left, -20)
        pipeline.setRecorder(nil)
        let hasFile = await recorder.finish()
        XCTAssertTrue(hasFile)
        pipeline.disconnect()
        let length = await Exporter.duration(url)
        XCTAssertEqual(try XCTUnwrap(length), 6, accuracy: 0.8)
    }
}
