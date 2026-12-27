import XCTest
@testable import SermonCore

final class AudioGainTests: XCTestCase {
    private func tone(_ level: Float, seconds: Double = 0.5, right: Float = 1) -> [Float] {
        (0..<Int(48_000 * seconds)).flatMap { i -> [Float] in
            let v = level * Float(sin(2 * .pi * 1000 * Double(i) / 48_000))
            return [v, v * right]
        }
    }
    private func peak(_ samples: some Sequence<Float>) -> Float { samples.map(abs).max() ?? 0 }

    func testNoChangeLeavesTheSoundAlone() {
        var gain = AudioGain(), sound = tone(1)
        gain.process(&sound, sampleRate: 48_000)
        XCTAssertEqual(sound, tone(1))
        XCTAssertTrue(gain.isUnchanged)
    }

    func testLouderAndQuieter() {
        for (decibels, factor) in [(6.0, 1.9953), (-12, 0.2512), (100, 15.849), (-100, 0.0631)] {
            var gain = AudioGain(), sound = tone(0.02, right: 0.5)
            gain.decibels = decibels
            gain.process(&sound, sampleRate: 48_000)
            XCTAssertEqual(Double(peak(sound) / 0.02), factor, accuracy: factor * 0.002, "from the first sample, and never more than 24 dB")
            XCTAssertEqual(peak(stride(from: 1, to: sound.count, by: 2).map { sound[$0] }), peak(sound) / 2, accuracy: 0.001)
        }
    }

    func testNeverGoesOverTheTop() {
        var gain = AudioGain()
        gain.decibels = 20
        var loud = tone(0.7, right: 0.5)
        gain.process(&loud, sampleRate: 48_000)
        XCTAssertLessThanOrEqual(peak(loud), 0.8901)
        XCTAssertGreaterThan(peak(loud.suffix(4800)), 0.85)
        XCTAssertEqual(peak(stride(from: 1, to: loud.count, by: 2).map { loud[$0] }), 0.445, accuracy: 0.01, "both sides are held back together")
        var quiet = tone(0.01, seconds: 2)
        gain.process(&quiet, sampleRate: 48_000)
        XCTAssertEqual(peak(quiet.suffix(4800)), 0.1, accuracy: 0.001, "the level comes back after a loud moment")
    }

    func testChangesWithoutAClick() {
        var gain = AudioGain()
        var steady = [Float](repeating: 0.1, count: 9600)
        gain.process(&steady, sampleRate: 48_000)
        gain.decibels = 6
        // Split into packets, as it arrives.
        var output: [Float] = []
        for _ in 0..<10 { var packet = [Float](repeating: 0.1, count: 960); gain.process(&packet, sampleRate: 48_000); output += packet }
        let steps = stride(from: 2, to: output.count, by: 2).map { abs(output[$0] - output[$0 - 2]) }
        XCTAssertLessThan(steps.max()!, 0.001)
        XCTAssertEqual(output.last!, 0.19953, accuracy: 0.0001)
        gain.decibels = 0
        for _ in 0..<20 { var packet = [Float](repeating: 0.1, count: 960); gain.process(&packet, sampleRate: 48_000) }
        XCTAssertTrue(gain.isUnchanged, "back to exactly the original sound")
    }
}
