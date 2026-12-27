import PixelOps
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
        XCTAssertEqual(output[0], 0.1, accuracy: 0.001, "the first change is smooth too")
        let steps = stride(from: 2, to: output.count, by: 2).map { abs(output[$0] - output[$0 - 2]) }
        XCTAssertLessThan(steps.max()!, 0.001)
        XCTAssertEqual(output.last!, 0.19953, accuracy: 0.0001)
        gain.decibels = 0
        for _ in 0..<20 { var packet = [Float](repeating: 0.1, count: 960); gain.process(&packet, sampleRate: 48_000) }
        XCTAssertTrue(gain.isUnchanged, "back to exactly the original sound")
    }

    func testMuteAndUnmute() {
        var gain = AudioGain(), sound = tone(0.5)
        gain.process(&sound, sampleRate: 48_000)
        gain.isMuted = true
        sound = tone(0.5)
        gain.process(&sound, sampleRate: 48_000)
        XCTAssertGreaterThan(peak(sound.prefix(480)), 0.1, "fades rather than clicks")
        XCTAssertEqual(peak(sound.suffix(4800)), 0)
        gain.decibels = 6
        sound = tone(0.1)
        gain.process(&sound, sampleRate: 48_000)
        XCTAssertEqual(peak(sound), 0, "stays muted when the level changes")
        gain.isMuted = false
        sound = tone(0.1)
        gain.process(&sound, sampleRate: 48_000)
        XCTAssertEqual(peak(sound.suffix(4800)), 0.1995, accuracy: 0.001)
    }

    func testReportsHowMuchIsHeldBack() {
        var gain = AudioGain()
        gain.decibels = 20
        var loud = tone(0.89)
        XCTAssertEqual(gain.process(&loud, sampleRate: 48_000), 20, accuracy: 0.1)
        gain = AudioGain()
        gain.decibels = 6
        var quiet = tone(0.1)
        XCTAssertEqual(gain.process(&quiet, sampleRate: 48_000), 0)
    }
}

final class SoundTests: XCTestCase {
    private func tone(_ frequency: Double, _ level: Double, seconds: Double, rate: Double = 48_000) -> [Float] {
        (0..<Int(rate * seconds)).flatMap { i -> [Float] in
            let v = Float(level * sin(2 * .pi * frequency * Double(i) / rate))
            return [v, v]
        }
    }
    private func decibels(_ value: Double) -> Double { pow(10, value / 20) }

    func testRumbleFilter() {
        for rate in [44_100.0, 48_000, 96_000] {
            var filter = RumbleFilter()
            func level(_ frequency: Double) -> Double {
                var sound = tone(frequency, 0.5, seconds: 1, rate: rate)
                filter.isOn = false; filter.isOn = true
                filter.process(&sound, sampleRate: rate)
                return 20 * log10(Double(sound.suffix(sound.count / 2).map(abs).max()!) / 0.5)
            }
            XCTAssertLessThan(level(20), -23)
            XCTAssertEqual(level(80), -3, accuracy: 0.1)
            XCTAssertEqual(level(300), 0, accuracy: 0.1, "speech is left alone")
        }
        var off = RumbleFilter(), sound = tone(20, 0.5, seconds: 0.1)
        off.process(&sound, sampleRate: 48_000)
        XCTAssertEqual(sound, tone(20, 0.5, seconds: 0.1))
    }

    /// From EBU Tech 3341, which measuring devices have to pass.
    func testLoudness() throws {
        for rate in [44_100.0, 48_000] {
            var meter = LoudnessMeter(sampleRate: rate)
            meter.add(tone(1000, decibels(-23), seconds: 4, rate: rate))
            XCTAssertEqual(try XCTUnwrap(meter.loudness), -23, accuracy: 0.1)
        }
        var meter = LoudnessMeter(sampleRate: 48_000)
        for (level, seconds) in [(-36.0, 2.0), (-23, 12), (-36, 2)] { meter.add(tone(1000, decibels(level), seconds: seconds)) }
        XCTAssertEqual(try XCTUnwrap(meter.loudness), -23, accuracy: 0.2, "quiet parts don't count")
        var silent = LoudnessMeter(sampleRate: 48_000)
        silent.add([Float](repeating: 0, count: 200_000))
        XCTAssertNil(silent.loudness)
        XCTAssertNil(LoudnessMeter(sampleRate: 48_000).loudness)
    }

    func testWatch() {
        func watch(_ seconds: Int, _ loudest: Float = -12, cut: Set<Int> = [], held: Set<Int> = [], change: (inout SoundWatch) -> Void = { _ in }) -> SoundWatch.Verdict {
            var watch = SoundWatch()
            for tenth in 0..<seconds * 10 {
                watch.add(now: 1000 + Double(tenth) / 10, loudest: loudest, isCut: cut.contains(tenth / 10), heldBack: held.contains(tenth / 10) ? 8 : 2)
            }
            change(&watch)
            return watch.verdict
        }
        XCTAssertEqual(watch(300), .good)
        XCTAssertEqual(watch(100, cut: [95, 96, 97, 98]), .good, "a few bangs are fine")
        XCTAssertEqual(watch(100, cut: [75, 80, 85, 90, 95], held: Set(70...99)), .distorted)
        XCTAssertEqual(watch(140, cut: [75, 80, 85, 90, 95]), .good, "it goes away by itself")
        XCTAssertEqual(watch(100, held: Set(90...94)), .tooLoud)
        XCTAssertEqual(watch(100, -40), .good, "a quiet moment is fine")
        XCTAssertEqual(watch(185, -40), .tooQuiet)
        XCTAssertEqual(watch(185, -70), .good, "silence has its own warning")
        XCTAssertEqual(watch(185, -40) { $0.add(now: 1185, loudest: -15, isCut: false, heldBack: 0) }, .good)
        XCTAssertEqual(watch(185, -40) { $0.reset() }, .good)
    }

    func testCutOffSound() {
        XCTAssertFalse(SoundWatch.isCut(tone(1000, 0.9, seconds: 0.1)))
        XCTAssertTrue(SoundWatch.isCut(tone(1000, 2, seconds: 0.1).map { min(max($0, -1), 1) }))
        XCTAssertFalse(SoundWatch.isCut([1, 0, 1, 0, 0, 0, 1, 0]))
        XCTAssertFalse(SoundWatch.isCut([]))
    }

    func testSoundWarnings() {
        var i = HealthInput()
        (i.isRecording, i.sound) = (true, .tooQuiet)
        XCTAssertEqual(Health.evaluate(i).map(\.id), ["sound-level"])
        i.secondsOfSilence = 60
        XCTAssertEqual(Health.evaluate(i).map(\.id), ["audio"])
        i.isMuted = true
        XCTAssertEqual(Health.evaluate(i).map(\.id), ["muted"], "silence is expected")
        XCTAssertEqual(Health.evaluate(i)[0].severity, .warning)
        i = HealthInput()
        i.sound = .tooLoud
        XCTAssertTrue(Health.evaluate(i).isEmpty, "nobody needs to know during the week")
    }

    /// Sound arrives in packets at one speed and is played at a slightly different one.
    func testHeadphonesNeverClick() {
        for (rate, outputRate, drift) in [(48_000.0, 48_000.0, 1.0003), (48_000, 44_100, 0.9997), (44_100, 48_000, 1)] {
            let buffer = MonitorBuffer(outputRate: outputRate)
            var sent = 0, output: [Float] = [], played = 0.0
            for packet in 0..<600 { // twenty seconds
                let frames = Int(rate / 30)
                buffer.write((sent..<sent + frames).flatMap { i -> [Float] in
                    let v = Float(0.5 * sin(2 * .pi * 400 * Double(i) / rate))
                    return [v, -v]
                }, rate: rate)
                sent += frames
                while played < Double(packet + 1) / 30 * outputRate * drift { output += buffer.read(512); played += 512 }
            }
            let left = stride(from: 0, to: output.count, by: 2).map { output[$0] }
            let start = left.firstIndex { $0 != 0 } ?? 0
            XCTAssertLessThan(Double(start) / outputRate, 0.2)
            let steps = zip(left[start...], left[(start + 1)...]).map { abs($1 - $0) }
            XCTAssertLessThan(steps.max()!, Float(0.5 * 2 * .pi * 400 / outputRate * 1.05), "no jumps")
            XCTAssertFalse((start..<left.count - 200).contains { i in i % 100 == 0 && left[i..<i + 100].allSatisfy { $0 == 0 } }, "no gaps")
            XCTAssertEqual(output[output.count - 1], -output[output.count - 2], accuracy: 0.0001)
        }
        let empty = MonitorBuffer(outputRate: 48_000)
        XCTAssertEqual(empty.read(2), [0, 0, 0, 0])
        empty.write([Float](repeating: 1, count: 96_000 * 2), rate: 48_000)
        XCTAssertEqual(empty.read(1), [1, 1], "catches up after a pause")
    }

    func testPicksChannels() {
        let full = Int32(1) << 30
        let source: [Int32] = [0, full, -full, 0, 0, full / 2, 0, -2 * full]
        var output = [Float](repeating: 9, count: 4)
        sr_pick_channels(&output, source, 4, 3, 2, 2)
        XCTAssertEqual(output, [-0.5, 0.5, 0, 0.25])
        sr_pick_channels(&output, source, 4, 4, 4, 2)
        XCTAssertEqual(output, [0, 0, -1, -1])
    }

    func testRemoteCommands() throws {
        func parse(_ text: String) throws -> RemoteCommand { try RemoteCommand.parse(Data(text.utf8)) }
        XCTAssertEqual(try parse(#"{"cmd":"sound_level","level":-6}"#), .setSoundLevel(-6))
        XCTAssertEqual(try parse(#"{"cmd":"sound_change","level":3}"#), .changeSoundLevel(3))
        XCTAssertEqual(try parse(#"{"cmd":"mute"}"#), .mute)
        XCTAssertEqual(try parse(#"{"cmd":"unmute"}"#), .unmute)
        XCTAssertEqual(try parse(#"{"cmd":"mute_toggle"}"#), .toggleMute)
        XCTAssertThrowsError(try parse(#"{"cmd":"sound_level"}"#))
        XCTAssertThrowsError(try parse(#"{"cmd":"sound_change","level":9223372036854775807}"#))
    }
}
