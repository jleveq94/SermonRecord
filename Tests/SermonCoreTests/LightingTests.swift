import XCTest
@testable import SermonCore

final class LightingTests: XCTestCase {
    private typealias Color = SIMD3<Float>
    private let face = PictureArea(x: 0.45, y: 0.25, width: 0.1, height: 0.18)
    private var paper: PictureArea { LightingReading.paperArea(under: face) }

    /// A speaker with a sheet of paper. `gain` is how much light reaches the camera, and `tint` is its color.
    private func picture(skin: Float = 0.4, leftLight: Float = 1, wall: Float = 0.2, gain: Float = 1, tint: Color = Color(1, 1, 1),
                         window: Bool = false, hasPaper: Bool = true) -> PictureSample {
        let width = 480, height = 270
        var pixels: [Color] = []
        for row in 0..<height {
            for column in 0..<width {
                let x = (Double(column) + 0.5) / Double(width), y = (Double(row) + 0.5) / Double(height)
                var light = Color(repeating: wall)
                if abs(x - face.midX) < 0.12, y > 0.45 { light = Color(repeating: 0.05) } // a dark suit
                if face.contains(x, y) { light = Color(1.15, 0.97, 0.8) * skin * (x < face.midX ? leftLight : 1) }
                var sheet = paper
                (sheet.x, sheet.y, sheet.width, sheet.height) = (sheet.x - 0.01, sheet.y - 0.01, sheet.width + 0.02, sheet.height + 0.02)
                if hasPaper, sheet.contains(x, y) { light = Color(repeating: 0.7) }
                if window, x < 0.15, y < 0.5 { light = Color(repeating: 5) }
                light = light * tint * gain
                pixels.append(Color(pow(light.x, 1 / 2.2), pow(light.y, 1 / 2.2), pow(light.z, 1 / 2.2)).clamped(lowerBound: Color(), upperBound: Color(repeating: 1.05)))
            }
        }
        return PictureSample(width: width, height: height, pixels: pixels)
    }

    private func advice(_ step: LightingStep, _ picture: PictureSample) throws -> LightingAdvice {
        try XCTUnwrap(LightingAdvice.evaluate(step, LightingReading(picture, face: face, paper: paper)))
    }

    func testGoodPictureIsGoodForEverySkinTone() throws {
        for skin: Float in [0.03, 0.08, 0.2, 0.4] {
            for step in LightingStep.measured { XCTAssertEqual(try advice(step, picture(skin: skin)).state, .good, "\(step), skin \(skin)") }
        }
    }

    func testAdviceIsTheSameForEverySkinTone() throws {
        for skin: Float in [0.05, 0.2, 0.4] {
            XCTAssertEqual(try advice(.brightness, picture(skin: skin, gain: 0.5)).title, "A little too dark", "skin \(skin)")
            XCTAssertEqual(try advice(.brightness, picture(skin: skin, gain: 0.2)).title, "Much too dark", "skin \(skin)")
            XCTAssertEqual(try advice(.brightness, picture(skin: skin, gain: 1.3)).title, "A little too bright", "skin \(skin)")
            XCTAssertEqual(try advice(.brightness, picture(skin: skin, gain: 2)).title, "Much too bright", "skin \(skin)")
            XCTAssertEqual(try advice(.face, picture(skin: skin, leftLight: 0.3)).title, "The left side is too dark", "skin \(skin)")
        }
    }

    func testFindsTheDarkSideAtAnyBrightness() throws {
        for gain: Float in [0.4, 1, 1.5] {
            XCTAssertEqual(try advice(.face, picture(leftLight: 0.35, gain: gain)).title, "The left side is too dark")
            XCTAssertEqual(try advice(.face, picture(leftLight: 0.15, gain: gain)).title, "The left side is much too dark")
            XCTAssertEqual(try advice(.face, picture(skin: 0.15, leftLight: 3, gain: gain)).title, "The right side is too dark")
            XCTAssertEqual(try advice(.face, picture(leftLight: 0.7, gain: gain)).state, .good, "a little shadow looks natural")
        }
        let dark = try advice(.face, picture(leftLight: 0.35))
        XCTAssertTrue(dark.actions[0].hasPrefix("Turn up a light on the left"), "the dark side needs more light")
    }

    func testBackground() throws {
        XCTAssertEqual(try advice(.background, picture(wall: 0.7)).title, "The background is too bright")
        XCTAssertEqual(try advice(.background, picture(wall: 0.7, gain: 0.4)).title, "The background is too bright", "also in a dark picture")
        XCTAssertEqual(try advice(.background, picture(wall: 0.005)).state, .good, "a black stage is fine")
        XCTAssertEqual(try advice(.background, picture(window: true)).title, "Something in the picture is too bright")
    }

    func testColor() throws {
        for (tint, word, change) in [(Color(1.3, 1, 0.6), "orange", "lower white"), (Color(0.75, 1, 1.35), "blue", "higher white"),
                                     (Color(0.9, 1.1, 0.9), "green", "magenta"), (Color(1.1, 0.9, 1.1), "pink", "green")] {
            let result = try advice(.color, picture(gain: 0.75, tint: tint))
            XCTAssertTrue(result.title.hasSuffix("too \(word)"), "\(word): \(result.title)")
            XCTAssertTrue(result.actions[1].contains(change), "\(word): \(result.actions[1])")
        }
        XCTAssertEqual(try advice(.color, picture(gain: 3)).title, "Set the brightness first")
        XCTAssertEqual(try advice(.color, picture(tint: Color(1.04, 1, 0.98))).state, .good, "a trace of color is fine")
    }

    func testAsksForWhatIsMissing() throws {
        for step in LightingStep.measured where step.usesPaper {
            XCTAssertEqual(try advice(step, picture(hasPaper: false)).title, "Hold up the white paper", "a dark suit isn't paper: \(step)")
        }
        let nobody = LightingReading(picture(), face: nil, paper: nil)
        XCTAssertEqual(LightingAdvice.evaluate(.face, nobody)?.state, .missing)
        XCTAssertEqual(LightingAdvice.evaluate(.color, nobody)?.title, "Looking for the face", "there is no box to fill yet")
        XCTAssertNil(LightingAdvice.evaluate(.ready, nobody))
        // The paper alone is enough for the other steps.
        let onlyPaper = LightingReading(picture(), face: nil, paper: paper)
        XCTAssertEqual(LightingAdvice.evaluate(.brightness, onlyPaper)?.state, .good)
        XCTAssertEqual(LightingAdvice.evaluate(.background, onlyPaper)?.state, .good)
    }

    /// The needle must be in the green part exactly when the words say that all is well.
    func testGaugesAgreeWithTheAdvice() throws {
        var pictures = [picture(wall: 0.7), picture(leftLight: 0.35), picture(tint: Color(1.3, 1, 0.6)), picture(tint: Color(0.9, 1.1, 0.9))]
        for gain: Float in [0.1, 0.3, 0.5, 0.7, 0.9, 1, 1.1, 1.3, 2] { pictures.append(picture(gain: gain)) }
        for picture in pictures {
            let reading = LightingReading(picture, face: face, paper: paper)
            for step in LightingStep.measured {
                let gauges = LightingGauge.gauges(step, reading), advice = try XCTUnwrap(LightingAdvice.evaluate(step, reading))
                if advice.title.contains("judge") || advice.title.contains("first") || reading.glare > 0 { continue }
                XCTAssertFalse(gauges.isEmpty)
                XCTAssertEqual(gauges.allSatisfy { $0.good.contains($0.value) }, advice.state == .good, "\(step): \(gauges) \(advice.title)")
            }
        }
    }

    func testReadsVideo() {
        // White, black, and the 75% red and blue of color bars, in both kinds of video.
        for (isSD, red, blue) in [(false, (51, 109, 212), (28, 212, 120)), (true, (65, 100, 212), (35, 212, 114))] {
            let row = [(235, 128, 128), (16, 128, 128), red, blue].flatMap { y, u, v in (0..<4).flatMap { _ in [UInt8(u), UInt8(y), UInt8(v), UInt8(y)] } }
            let sample = PictureSample(uyvy: row + row, stride: row.count, width: 32, height: 2, isSD: isSD, maxWidth: 32)
            XCTAssertEqual([sample.width, sample.height], [32, 2])
            let expected = [Color(1, 1, 1), Color(0, 0, 0), Color(0.75, 0, 0), Color(0, 0, 0.75)]
            for (index, color) in expected.enumerated() {
                for channel in 0..<3 { XCTAssertEqual(sample.pixels[index * 8 + 3][channel], color[channel], accuracy: 0.015, "SD \(isSD), color \(index), channel \(channel)") }
            }
            XCTAssertEqual(Array(sample.bytes[0..<4]), [255, 255, 255, 255])
            XCTAssertEqual(PictureSample(uyvy: row + row, stride: row.count, width: 32, height: 2, isSD: isSD, maxWidth: 16).width, 16)
        }
    }

    func testAreasStayInsideThePicture() {
        let low = LightingReading.paperArea(under: PictureArea(x: 0.4, y: 0.7, width: 0.2, height: 0.25))
        XCTAssertLessThanOrEqual(low.y + low.height, 1)
        let edge = PictureArea(x: -0.1, y: 0.95, width: 0.3, height: 0.3)
        XCTAssertEqual(edge.clipped.x, 0)
        XCTAssertEqual(edge.clipped.width, 0.2, accuracy: 0.001)
        _ = LightingReading(picture(), face: edge, paper: edge) // must not crash
        _ = LightingReading(PictureSample(width: 0, height: 0, pixels: []), face: face, paper: paper)
    }

    func testAdviceDoesNotFlicker() {
        var steady = Steady<Int>()
        for value in [1, 2, 1, 2] { steady.add(value) }
        XCTAssertNil(steady.value)
        for _ in 0..<3 { steady.add(1) }
        XCTAssertEqual(steady.value, 1)
        for value in [2, 2, 1, 2, 2] { steady.add(value) }
        XCTAssertEqual(steady.value, 1)
        steady.add(2)
        XCTAssertEqual(steady.value, 2)
    }
}
