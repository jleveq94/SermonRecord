import AVFoundation
import SermonCore

public enum ExportError: LocalizedError {
    case failed(String)
    public var errorDescription: String? { if case .failed(let text) = self { return text } else { return nil } }
}

public enum Exporter {
    /// Copies part of a recording. The picture isn't encoded again, so this is quick and loses no quality.
    /// Neither is the sound, unless its volume is evened out.
    public static func trim(_ source: URL, from start: Double, to end: Double, evensVolume: Bool = false, destination: URL,
                            progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48_000), end: CMTime(seconds: end, preferredTimescale: 48_000))
        try await finish(destination) { partial in
            guard evensVolume, let change = try await VolumeEvener.change(for: asset, range, progress: { progress($0 * 0.4) }) else {
                return try await export(asset, AVAssetExportPresetPassthrough, .mp4, range, to: partial, progress: progress)
            }
            let sound = partial.deletingPathExtension().appendingPathExtension("m4a")
            defer { try? FileManager.default.removeItem(at: sound) }
            try await VolumeEvener.write(asset, range, change: change, to: sound) { progress(0.4 + $0 * 0.5) }
            // The original picture with the new sound.
            let combined = AVMutableComposition(), newSound = AVURLAsset(url: sound)
            guard let picture = try await asset.loadTracks(withMediaType: .video).first, let audio = try await newSound.loadTracks(withMediaType: .audio).first,
                  let pictureTrack = combined.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let audioTrack = combined.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw ExportError.failed("This recording can't be exported.")
            }
            pictureTrack.preferredTransform = try await picture.load(.preferredTransform)
            let length = try await audio.load(.timeRange).duration
            try pictureTrack.insertTimeRange(range, of: picture, at: .zero)
            try audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: min(length, range.duration)), of: audio, at: .zero)
            try await export(combined, AVAssetExportPresetPassthrough, .mp4, nil, to: partial) { progress(0.9 + $0 * 0.1) }
        }
    }

    public static func audio(_ source: URL, evensVolume: Bool = false, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        try await finish(destination) { partial in
            if evensVolume {
                let range = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
                if let change = try await VolumeEvener.change(for: asset, range, progress: { progress($0 * 0.4) }) {
                    return try await VolumeEvener.write(asset, range, change: change, to: partial) { progress(0.4 + $0 * 0.6) }
                }
            }
            try await export(asset, AVAssetExportPresetAppleM4A, .m4a, nil, to: partial, progress: progress)
        }
    }

    public static func duration(_ url: URL) async -> Double? {
        guard let time = try? await AVURLAsset(url: url).load(.duration), time.isNumeric else { return nil }
        return time.seconds
    }

    /// Works beside the final file, and replaces that only when finished.
    private static func finish(_ destination: URL, _ work: (URL) async throws -> Void) async throws {
        let partial = destination.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + "." + destination.pathExtension)
        defer { try? FileManager.default.removeItem(at: partial) }
        try await work(partial)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: destination)
        }
    }

    private static func export(_ asset: AVAsset, _ preset: String, _ type: AVFileType, _ range: CMTimeRange?,
                               to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ExportError.failed("This recording can't be exported.")
        }
        session.outputURL = url
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true
        if let range { session.timeRange = range }
        nonisolated(unsafe) let watched = session
        let watcher = Task {
            while !Task.isCancelled {
                progress(Double(watched.progress))
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { watcher.cancel() }
        await session.export()
        guard session.status == .completed else {
            throw ExportError.failed(session.error?.localizedDescription ?? "The export didn't finish.")
        }
    }
}
