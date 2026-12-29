import CoreGraphics
import CoreVideo
import Foundation
import SermonCore
import Vision

/// One frame from a source.
public struct CameraFrame: @unchecked Sendable {
    let buffer: CVPixelBuffer
    public init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}

/// Finds the speaker's face and measures the light, for the Lighting tab. Nothing is stored, and nothing leaves the Mac.
public actor PictureAnalyzer {
    public struct Result: @unchecked Sendable {
        /// Width divided by height.
        public var shape = 16.0 / 9
        public var face: PictureArea?
        public var paper: PictureArea?
        public var reading = LightingReading()
        public var image: CGImage?
        public init() {}
    }

    private let scaler = Scaler()

    public init() {}

    /// Uses the given places, or finds the face and expects the paper below it. `last` is the face's place before.
    public func analyze(_ frame: CameraFrame, face: PictureArea?, paper: PictureArea?, last: PictureArea?, wantsImage: Bool) -> Result? {
        let width = CVPixelBufferGetWidth(frame.buffer), height = CVPixelBufferGetHeight(frame.buffer)
        guard width > 1, height > 1 else { return nil }
        let share = min(1, 1280 / Double(width))
        let size = PixelSize(max(2, Int(Double(width) * share) / 2 * 2), max(2, Int(Double(height) * share) / 2 * 2))
        guard let small = scaler.scale(frame.buffer, to: size) else { return nil }
        var result = Result()
        result.shape = Double(width) / Double(height)
        var image: CGImage?
        if face == nil || wantsImage { image = Self.sample(small, maxWidth: 1280).flatMap(Self.image) }
        if wantsImage { result.image = image }
        result.face = face ?? image.flatMap(Self.findFace).map { last?.moved(towards: $0, by: 0.4) ?? $0 }
        // Someone who looks down at the paper for a moment is still there.
        result.paper = paper ?? (result.face ?? last).map(LightingReading.paperArea)
        guard let sample = Self.sample(small, maxWidth: 480) else { return nil }
        result.reading = LightingReading(sample, face: result.face, paper: result.paper)
        return result
    }

    static func sample(_ buffer: CVPixelBuffer, maxWidth: Int) -> PictureSample? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let matrix = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
        return PictureSample(uyvy: base.assumingMemoryBound(to: UInt8.self), stride: CVPixelBufferGetBytesPerRow(buffer),
                             width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                             isSD: matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String, maxWidth: maxWidth)
    }

    static func image(_ sample: PictureSample) -> CGImage? {
        guard let data = CGDataProvider(data: Data(sample.bytes) as CFData), let colors = CGColorSpace(name: CGColorSpace.itur_709) else { return nil }
        return CGImage(width: sample.width, height: sample.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: sample.width * 4, space: colors,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The largest face, which is the speaker's unless there is a screen with a larger one.
    static func findFace(_ image: CGImage) -> PictureArea? {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let box = request.results?.map(\.boundingBox).max(by: { $0.height < $1.height }) else { return nil }
        return PictureArea(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}
