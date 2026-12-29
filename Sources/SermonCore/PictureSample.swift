import Foundation

/// A part of a picture, from 0 to 1, measured from its top left corner.
public struct PictureArea: Equatable, Sendable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }

    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    /// The part that lies inside the picture.
    public var clipped: PictureArea {
        let left = min(max(x, 0), 1), top = min(max(y, 0), 1)
        return PictureArea(x: left, y: top, width: max(0, min(x + width, 1) - left), height: max(0, min(y + height, 1) - top))
    }

    func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px < x + width && py >= y && py < y + height }

    /// Moves part of the way towards a new place, or all the way if it is somewhere else.
    public func moved(towards new: PictureArea, by share: Double) -> PictureArea {
        guard abs(new.midX - midX) < width / 2, abs(new.midY - midY) < height / 2 else { return new }
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * share }
        return PictureArea(x: mix(x, new.x), y: mix(y, new.y), width: mix(width, new.width), height: mix(height, new.height))
    }
}

/// A small copy of a video frame. 0 is black and 1 is white, as in the video signal, which can go slightly above white.
public struct PictureSample: Sendable {
    public let width, height: Int
    /// Red, green and blue.
    public let pixels: [SIMD3<Float>]

    public init(width: Int, height: Int, pixels: [SIMD3<Float>]) {
        precondition(pixels.count == width * height)
        self.width = width; self.height = height; self.pixels = pixels
    }

    /// Reads an 8-bit UYVY image, taking every so many pixels to stay within `maxWidth`.
    public init(uyvy base: UnsafePointer<UInt8>, stride: Int, width: Int, height: Int, isSD: Bool, maxWidth: Int) {
        let step = max(1, (width + maxWidth - 1) / maxWidth)
        let columns = width / step, rows = height / step
        // How much each color difference adds to red, green and blue.
        let (redV, greenU, greenV, blueU): (Float, Float, Float, Float) = isSD ? (1.402, -0.3441, -0.7141, 1.772) : (1.5748, -0.1873, -0.4681, 1.8556)
        var pixels: [SIMD3<Float>] = []
        pixels.reserveCapacity(columns * rows)
        for row in 0..<rows {
            let line = base + (row * step + step / 2) * stride
            for column in 0..<columns {
                let x = column * step + step / 2
                let pair = min(x / 2, width / 2 - 1) * 4
                let y = (Float(line[x * 2 + 1]) - 16) / 219
                let u = (Float(line[pair]) - 128) / 224, v = (Float(line[pair + 2]) - 128) / 224
                pixels.append(SIMD3(y + redV * v, y + greenU * u + greenV * v, y + blueU * u))
            }
        }
        self.init(width: columns, height: rows, pixels: pixels)
    }

    /// Red, green, blue and an unused byte for each pixel.
    public var bytes: [UInt8] {
        var bytes = [UInt8](repeating: 255, count: pixels.count * 4)
        for (index, pixel) in pixels.enumerated() {
            for channel in 0..<3 { bytes[index * 4 + channel] = UInt8(min(max(pixel[channel], 0), 1) * 255 + 0.5) }
        }
        return bytes
    }

    func pixels(in area: PictureArea, where isIncluded: (Double, Double) -> Bool = { _, _ in true }) -> [SIMD3<Float>] {
        let area = area.clipped
        let columns = Int(area.x * Double(width))..<max(Int(area.x * Double(width)), Int((area.x + area.width) * Double(width)))
        let rows = Int(area.y * Double(height))..<max(Int(area.y * Double(height)), Int((area.y + area.height) * Double(height)))
        var result: [SIMD3<Float>] = []
        for row in rows {
            for column in columns where isIncluded((Double(column) + 0.5) / Double(width), (Double(row) + 0.5) / Double(height)) {
                result.append(pixels[row * width + column])
            }
        }
        return result
    }
}

extension SIMD3<Float> {
    /// The brightness in the video signal.
    var luma: Float { 0.2126 * x + 0.7152 * y + 0.0722 * z }
    /// Too bright for the camera, so that detail or color is lost.
    var isBurnedOut: Bool { Swift.max(x, y, z) >= 0.99 }
}
