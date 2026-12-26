import XCTest
@testable import SermonCore

final class DriftTests: XCTestCase {
    /// Three hours with two devices whose clocks run at slightly different speeds, and frames that arrive unevenly.
    func testSourcesStayTogether() {
        var sound = SourceClock(), camera = SourceClock()
        var worst = 0.0, last = -1.0, backwards = 0
        for frame in 0..<(3 * 3600 * 30) {
            let real = Double(frame) / 30
            let late = Double(frame * 7919 % 97) / 97 * 0.01
            let soundTime = sound.hostTime(source: real * 1.00004, now: real + late)
            let raw = camera.hostTime(source: 500 + real * 0.99996, now: real + 0.01 - late)
            let pictureTime = SourceClock.align(raw, lag: camera.lag, to: sound.lag)
            worst = max(worst, abs(pictureTime - soundTime))
            if pictureTime <= last { backwards += 1 }
            last = pictureTime
        }
        XCTAssertLessThan(worst, 0.03)
        XCTAssertEqual(backwards, 0)
    }

    func testOneSourceIsNeverAdjusted() {
        var clock = SourceClock()
        let first = clock.hostTime(source: 0, now: 100)
        for i in 1..<3000 { XCTAssertEqual(clock.hostTime(source: Double(i) / 30, now: 100 + Double(i) / 30 * 1.0001), first + Double(i) / 30, accuracy: 1e-9) }
    }
}
