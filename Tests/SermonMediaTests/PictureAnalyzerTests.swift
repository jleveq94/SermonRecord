import CoreVideo
import SermonCore
import XCTest
@testable import SermonMedia

final class PictureAnalyzerTests: XCTestCase {
    /// The light patch beside the photo.
    private let paper = PictureArea(x: 0.05, y: 0.45, width: 0.1, height: 0.12)

    private func photo() throws -> CVPixelBuffer {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Pictures/speaker.jpg")
        return try XCTUnwrap(TestPatternSource.load(file.path))
    }

    /// Changes each pixel by its place and its blue, green and red.
    private func change(_ buffer: CVPixelBuffer, _ body: (Double, Int) -> Double) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidth(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<CVPixelBufferGetHeight(buffer) {
            for column in 0..<width {
                for channel in 0..<3 {
                    let place = row * stride + column * 4 + channel
                    base[place] = UInt8(min(Double(base[place]) * body(Double(column) / Double(width), channel), 255))
                }
            }
        }
    }

    private func analyze(_ buffer: CVPixelBuffer) async throws -> PictureAnalyzer.Result {
        let result = await PictureAnalyzer().analyze(CameraFrame(buffer), face: nil, paper: paper, last: nil, wantsImage: true)
        return try XCTUnwrap(result)
    }

    func testFindsTheFaceAndLikesAGoodPicture() async throws {
        let result = try await analyze(photo())
        let face = try XCTUnwrap(result.face, "finds the face")
        XCTAssertEqual(face.midX, 0.47, accuracy: 0.04)
        XCTAssertEqual(face.midY, 0.24, accuracy: 0.06)
        XCTAssertEqual(result.shape, 16.0 / 9, accuracy: 0.01)
        XCTAssertEqual(result.reading.paper?.level ?? 0, 222.0 / 255, accuracy: 0.02)
        for step in [LightingStep.face, .brightness, .color] { XCTAssertEqual(LightingAdvice.evaluate(step, result.reading)?.state, .good, "\(step): \(result.reading)") }
        let image = try XCTUnwrap(result.image)
        XCTAssertEqual([image.width, image.height], [1280, 720])
    }

    func testAdviceForBadPictures() async throws {
        let shadow = try photo()
        change(shadow) { x, _ in x < 0.47 ? 0.4 : 1 }
        var result = try await analyze(shadow)
        XCTAssertNotNil(result.face)
        XCTAssertEqual(LightingAdvice.evaluate(.face, result.reading)?.title.hasPrefix("The left side is"), true, "\(result.reading)")

        let dark = try photo()
        change(dark) { _, _ in 0.5 }
        result = try await analyze(dark)
        XCTAssertNotNil(result.face, "finds the face in a dark picture")
        XCTAssertEqual(LightingAdvice.evaluate(.brightness, result.reading)?.title, "Much too dark", "\(result.reading)")

        let orange = try photo()
        change(orange) { _, channel in channel == 0 ? 0.7 : 1 }
        result = try await analyze(orange)
        XCTAssertEqual(LightingAdvice.evaluate(.color, result.reading)?.title.hasSuffix("too orange"), true, "\(result.reading)")
    }

    /// Video as it comes from a camera, through a real input.
    func testReadsTheTestPattern() async throws {
        let pipeline = CapturePipeline(), input = pipeline.addInput(id: UUID())
        XCTAssertNil(input.currentFrame())
        try input.connect(TestPatternSource(width: 1920, height: 1080))
        defer { input.disconnect() }
        try await Task.sleep(for: .seconds(1))
        let frame = try XCTUnwrap(input.currentFrame())
        let yellow = PictureArea(x: 0.17, y: 0.2, width: 0.08, height: 0.1)
        let found = await PictureAnalyzer().analyze(frame, face: nil, paper: yellow, last: nil, wantsImage: false)
        let result = try XCTUnwrap(found)
        XCTAssertNil(result.face)
        XCTAssertNil(result.image)
        XCTAssertGreaterThan(result.reading.paper?.warmth ?? 0, 0.5, "\(result.reading)")
    }
}
