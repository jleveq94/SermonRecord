import CoreVideo
import PixelOps
import SermonCore
import VideoToolbox

/// Draws two pictures into one. Use from a single queue.
final class Compositor {
    private let mainScaler = Scaler()
    private let insetScaler = Scaler()
    private var pool: CVPixelBufferPool?
    private var poolSize = PixelSize(0, 0)

    /// The result has the main picture's size.
    func combine(main: CVPixelBuffer, inset: CVPixelBuffer, layout: SceneLayout) -> CVPixelBuffer? {
        let mainSize = PixelSize(CVPixelBufferGetWidth(main), CVPixelBufferGetHeight(main))
        let insetSize = PixelSize(CVPixelBufferGetWidth(inset), CVPixelBufferGetHeight(inset))
        let canvas = PixelSize(mainSize.width / 2 * 2, mainSize.height / 2 * 2)
        let places = layout.arrange(canvas: canvas, main: mainSize, inset: insetSize)
        guard let insetPlace = places.inset,
              let mainPicture = mainScaler.scale(main, to: PixelSize(places.main.width, places.main.height)),
              let insetPicture = insetScaler.scale(inset, to: PixelSize(insetPlace.width, insetPlace.height)) else { return nil }
        if pool == nil || poolSize != canvas {
            pool = makePool(canvas)
            poolSize = canvas
        }
        guard let output = takeBuffer(pool) else { return nil }

        CVPixelBufferLockBaseAddress(output, [])
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let base = CVPixelBufferGetBaseAddress(output)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(output)
        if places.main.width != canvas.width || places.main.height != canvas.height {
            sr_fill_uyvy(base, stride, 0, 0, canvas.width, canvas.height, 16)
        }
        place(mainPicture, at: places.main, base, stride)
        if layout.mode == .pictureInPicture {
            let line = max(2, canvas.width / 960 * 2)
            sr_fill_uyvy(base, stride, insetPlace.x - line, insetPlace.y - line, insetPlace.width + line * 2, insetPlace.height + line * 2, 225)
        }
        place(insetPicture, at: insetPlace, base, stride)
        CVBufferPropagateAttachments(main, output)
        return output
    }

    private func place(_ picture: CVPixelBuffer, at place: PixelRect, _ base: UnsafeMutablePointer<UInt8>, _ stride: Int) {
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard let source = CVPixelBufferGetBaseAddress(picture)?.assumingMemoryBound(to: UInt8.self) else { return }
        sr_place_uyvy(base, stride, place.x, place.y, source, CVPixelBufferGetBytesPerRow(picture), place.width, place.height)
    }
}

private func makePool(_ size: PixelSize) -> CVPixelBufferPool? {
    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, [
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_422YpCbCr8,
        kCVPixelBufferWidthKey: size.width, kCVPixelBufferHeightKey: size.height,
        kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
    ] as CFDictionary, &pool)
    return pool
}

private func takeBuffer(_ pool: CVPixelBufferPool?) -> CVPixelBuffer? {
    guard let pool else { return nil }
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, [kCVPixelBufferPoolAllocationThresholdKey: 60] as CFDictionary, &buffer)
    return buffer
}

/// Resizes pictures and converts them to 8-bit UYVY.
final class Scaler {
    private var session: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var poolSize = PixelSize(0, 0)

    func scale(_ buffer: CVPixelBuffer, to size: PixelSize) -> CVPixelBuffer? {
        if CVPixelBufferGetWidth(buffer) == size.width, CVPixelBufferGetHeight(buffer) == size.height,
           CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_422YpCbCr8 { return buffer }
        if session == nil {
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
            guard let session else { return nil }
            VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Normal)
            VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, value: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        }
        if pool == nil || poolSize != size {
            pool = makePool(size)
            poolSize = size
        }
        guard let session, let output = takeBuffer(pool), VTPixelTransferSessionTransferImage(session, from: buffer, to: output) == noErr else { return nil }
        return output
    }
}
