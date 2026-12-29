import CaptureBridge
import CoreImage
import CoreVideo
import PixelOps
import Foundation

/// Colour bars with a moving line and a beep each second, for practice and testing without a camera.
public final class TestPatternSource: NSObject, CaptureSource, @unchecked Sendable {
    private let width, height: Int
    private let frameRate: Double
    private let queue = DispatchQueue(label: "SermonRecord.testPattern", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var pool: CVPixelBufferPool?
    private var frame = 0
    private let row: [UInt8]
    private let tone: Double
    private var picture: CVPixelBuffer?

    /// `variant` 1 looks and sounds different from 0, so that two patterns can be told apart.
    public init(width: Int = 1920, height: Int = 1080, frameRate: Double = 30, variant: Int = 0) {
        self.width = width; self.height = height; self.frameRate = frameRate
        tone = variant == 0 ? 1000 : 600
        let first: [(UInt8, UInt8, UInt8)] = [(180, 128, 128), (168, 44, 136), (145, 147, 44), (133, 63, 52), (63, 193, 204), (51, 109, 212), (28, 212, 120)]
        let second: [(UInt8, UInt8, UInt8)] = [(40, 170, 100), (70, 160, 110), (100, 150, 115), (130, 145, 120)]
        let bars = variant == 0 ? first : second
        var row = [UInt8](repeating: 0, count: width * 2)
        for x in stride(from: 0, to: width - 1, by: 2) {
            let (y, cb, cr) = bars[x * bars.count / width]
            row[x * 2] = cb; row[x * 2 + 1] = y; row[x * 2 + 2] = cr; row[x * 2 + 3] = y
        }
        self.row = row
        if let path = ProcessInfo.processInfo.environment["SERMONRECORD_TEST_PICTURE"] { picture = Self.load(path) }
    }

    /// A picture file as a video frame, for tests that need a face.
    static func load(_ path: String) -> CVPixelBuffer? {
        guard let image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(image.extent.width), Int(image.extent.height), kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &buffer)
        if let buffer { CIContext().render(image, to: buffer, bounds: image.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) }
        return buffer
    }

    public func start(with sink: CaptureSink) throws {
        CVPixelBufferPoolCreate(nil, nil, [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_422YpCbCr8,
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
        ] as CFDictionary, &pool)
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: 1 / frameRate, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.emit(to: sink) }
        self.timer = timer
        timer.resume()
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        queue.sync {}
    }

    private func emit(to sink: CaptureSink) {
        let time = Double(frame) / frameRate
        let samples = Int(48_000 / frameRate)
        var audio = [Float](repeating: 0, count: samples * 2)
        for i in 0..<samples {
            let t = time + Double(i) / 48_000
            // A beep for the first tenth of each second over a quiet hum.
            let value = Float(sin(2 * .pi * tone * t) * (t.truncatingRemainder(dividingBy: 1) < 0.1 ? 0.3 : 0.01))
            audio[i * 2] = value
            audio[i * 2 + 1] = value
        }
        sink.didReceiveAudio(audio, frames: samples, sampleRate: 48_000, time: time)

        if let picture {
            sink.didReceiveVideo(picture, time: time, frameRate: frameRate)
            frame += 1
            return
        }
        var buffer: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
        if let buffer {
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let line = (frame * 6) % height
            for y in 0..<height {
                let target = base + y * stride
                if abs(y - line) < height / 90 { sr_fill_uyvy(target, stride, 0, 0, width, 1, 235) } else { row.withUnsafeBufferPointer { _ = memcpy(target, $0.baseAddress!, width * 2) } }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            sink.didReceiveVideo(buffer, time: time, frameRate: frameRate)
        }
        frame += 1
    }
}
