import Foundation

/// What can be measured in a picture of a speaker who holds up a sheet of white paper.
///
/// Brightness and color are judged by the paper and never by the face, so that the advice is right for every skin tone.
/// Differences in light are in stops: one stop is twice as much light.
public struct LightingReading: Equatable, Sendable {
    public struct Paper: Equatable, Sendable {
        /// From 0 for black to 1 for white in the video signal.
        public var level: Double
        /// Above 0 is orange and below 0 is blue.
        public var warmth: Double
        /// Above 0 is green and below 0 is pink.
        public var greenness: Double
        /// The share of the paper that is too bright for the camera.
        public var burnedOut: Double
        public init(level: Double, warmth: Double = 0, greenness: Double = 0, burnedOut: Double = 0) {
            self.level = level; self.warmth = warmth; self.greenness = greenness; self.burnedOut = burnedOut
        }
    }

    public var hasFace = false
    /// How much more light falls on the right of the face than on the left, as seen in the picture.
    public var sides: Double?
    public var faceLevel: Double?
    public var faceBurnedOut = 0.0
    /// Whether it is known where the paper should be.
    public var hasPaperPlace = false
    public var paper: Paper?
    /// How much brighter the background is than the paper.
    public var background: Double?
    /// The share of the picture outside the speaker that is too bright for the camera.
    public var glare = 0.0

    public init() {}

    /// Where someone holds the paper: flat under the chin.
    public static func paperArea(under face: PictureArea) -> PictureArea {
        let width = face.width * 0.8, height = face.height * 0.5
        // It stays whole at the bottom of the picture.
        return PictureArea(x: face.midX - width / 2, y: min(face.y + face.height * 1.3, 1 - height), width: width, height: height)
    }

    public init(_ sample: PictureSample, face: PictureArea?, paper paperArea: PictureArea?) {
        if let face {
            // Without the edges, where there is hair or background, and without the nose in the middle.
            let inner = PictureArea(x: face.x + face.width * 0.15, y: face.y + face.height * 0.2, width: face.width * 0.28, height: face.height * 0.6)
            var other = inner
            other.x = face.x + face.width * 0.57
            let left = sample.pixels(in: inner), right = sample.pixels(in: other), all = left + right
            if all.count >= 24 {
                hasFace = true
                faceLevel = median(all.map(\.luma))
                faceBurnedOut = share(all) { $0.isBurnedOut }
                sides = stops(median(right.map(\.luma)), median(left.map(\.luma)))
            }
        }
        if let paperArea {
            hasPaperPlace = true
            let pixels = sample.pixels(in: paperArea)
            let lumas = pixels.map(\.luma).sorted()
            if lumas.count >= 16 {
                let level = Double(lumas[lumas.count / 2])
                let spread = Double(lumas[lumas.count * 9 / 10] - lumas[lumas.count / 10])
                // Paper is one even patch, and reflects far more light than skin does.
                let isBrighter = faceLevel.map { stops(level, $0) > 0.2 || (level > 0.97 && $0 > 0.9) } ?? true
                if level > 0.1, spread < level * 0.3, isBrighter {
                    let mean = pixels.reduce(SIMD3<Float>(), +) / Float(pixels.count)
                    let luma = Double(max(mean.luma, 0.01))
                    paper = Paper(level: level, warmth: Double(mean.x - mean.z) / luma, greenness: Double(mean.y - (mean.x + mean.z) / 2) / luma,
                                  burnedOut: share(pixels) { $0.isBurnedOut })
                }
            }
        }
        guard let head = face ?? paperArea.map({ PictureArea(x: $0.x, y: $0.y - $0.height * 2.5, width: $0.width, height: $0.height * 2) }) else { return }
        let person = PictureArea(x: head.midX - head.width * 1.6, y: head.y - head.height * 0.6, width: head.width * 3.2, height: 2)
        let everything = PictureArea(x: 0, y: 0, width: 1, height: 1)
        let outside = sample.pixels(in: everything) { !person.contains($0, $1) }
        glare = Double(outside.filter(\.isBurnedOut).count) / Double(max(sample.pixels.count, 1))
        if let paper {
            // What is close to the speaker matters most.
            let near = PictureArea(x: head.midX - head.width * 5, y: head.y - head.height * 2.5, width: head.width * 10, height: head.height * 6.5)
            var around = sample.pixels(in: near) { !person.contains($0, $1) }
            if around.count < 100 { around = outside }
            if around.count >= 100 { background = stops(median(around.map(\.luma)), paper.level) }
        }
    }

    /// Mixes in a new reading, so that a gauge moves calmly.
    public func moved(towards new: LightingReading, by share: Double) -> LightingReading {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * share }
        func mix(_ a: Double?, _ b: Double?) -> Double? { if let a, let b { return a + (b - a) * share }; return b }
        var result = new
        result.sides = mix(sides, new.sides)
        result.faceLevel = mix(faceLevel, new.faceLevel)
        result.faceBurnedOut = mix(faceBurnedOut, new.faceBurnedOut)
        result.background = mix(background, new.background)
        result.glare = mix(glare, new.glare)
        if let old = paper, let paper = new.paper {
            result.paper = Paper(level: mix(old.level, paper.level), warmth: mix(old.warmth, paper.warmth),
                                 greenness: mix(old.greenness, paper.greenness), burnedOut: mix(old.burnedOut, paper.burnedOut))
        }
        return result
    }
}

private func median(_ values: [Float]) -> Double { values.isEmpty ? 0 : Double(values.sorted()[values.count / 2]) }

private func share(_ pixels: [SIMD3<Float>], _ test: (SIMD3<Float>) -> Bool) -> Double {
    pixels.isEmpty ? 0 : Double(pixels.filter(test).count) / Double(pixels.count)
}

/// How much more light made the first level than the second. Cameras store brightness on a curve, which this undoes.
private func stops(_ a: Double, _ b: Double) -> Double { 2.2 * log2(max(a, 0.02) / max(b, 0.02)) }
