import XCTest
@testable import SermonCore

final class StereoBatcherTests: XCTestCase {
    func testPicksChannelsAndJoinsBuffers() {
        var batcher = StereoBatcher(minimumFrames: 6)
        // Four interleaved channels: 10, 20, 30, 40, then 11, 21, 31, 41 and so on.
        func buffer(_ first: Int) -> [Float] { (first..<first + 4).flatMap { f in (1...4).map { Float($0 * 10 + f) } } }
        func add(_ position: Double, _ data: [Float]) -> [StereoBatcher.Packet] {
            data.withUnsafeBufferPointer { batcher.add(position: position, frames: 4, left: $0.baseAddress! + 2, leftStride: 4, right: $0.baseAddress! + 1, rightStride: 4) }
        }
        XCTAssertEqual(add(100, buffer(0)), [])
        XCTAssertEqual(add(104, buffer(4)), [.init(samples: (0..<8).flatMap { [Float(30 + $0), Float(20 + $0)] }, position: 100)])
        // A gap keeps the two parts separate, each with its own time.
        XCTAssertEqual(add(108, buffer(0)), [])
        let parts = add(500, buffer(0))
        XCTAssertEqual(parts.map(\.position), [108]); XCTAssertEqual(parts[0].samples.count, 8)
        XCTAssertEqual(add(504, buffer(0)).map(\.position), [500])
    }

    func testLocatesChannels() {
        XCTAssertEqual(StereoBatcher.locate(channel: 1, in: [2, 1, 4])?.buffer, 0)
        XCTAssertEqual(StereoBatcher.locate(channel: 5, in: [2, 1, 4])?.buffer, 2)
        XCTAssertEqual(StereoBatcher.locate(channel: 5, in: [2, 1, 4])?.offset, 1)
        XCTAssertNil(StereoBatcher.locate(channel: 8, in: [2, 1, 4])); XCTAssertNil(StereoBatcher.locate(channel: 0, in: [2]))
    }

    func testWarnsAboutTheSoundDevice() {
        var i = HealthInput(); i.isRecording = true; i.secondsOfSilence = 60
        i.soundDevice = "Dante Virtual Soundcard"
        XCTAssertEqual(Health.evaluate(i).map(\.id), ["audio"])
        XCTAssertTrue(Health.evaluate(i)[0].advice.contains("Dante"))
        i.soundDeviceProblem = "It isn't connected."
        XCTAssertEqual(Health.evaluate(i).map(\.title), ["No sound from Dante Virtual Soundcard"])
        XCTAssertEqual(Health.evaluate(i).map(\.severity), [.critical])
    }
}
