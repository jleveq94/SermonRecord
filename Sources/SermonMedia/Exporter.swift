import AVFoundation

public enum ExportError: LocalizedError {
    case failed(String)
    public var errorDescription: String? { if case .failed(let text) = self { return text } else { return nil } }
}

public enum Exporter {
    /// Copies part of a recording without re-encoding it, so it is quick and loses no quality.
    public static func trim(_ source: URL, from start: Double, to end: Double, destination: URL,
                            progress: @escaping @Sendable (Double) -> Void) async throws {
        try await export(source, preset: AVAssetExportPresetPassthrough, type: .mp4, from: start, to: end, destination: destination, progress: progress)
    }

    public static func audio(_ source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await export(source, preset: AVAssetExportPresetAppleM4A, type: .m4a, from: nil, to: nil, destination: destination, progress: progress)
    }

    public static func duration(_ url: URL) async -> Double? {
        guard let time = try? await AVURLAsset(url: url).load(.duration), time.isNumeric else { return nil }
        return time.seconds
    }

    private static func export(_ source: URL, preset: String, type: AVFileType, from start: Double?, to end: Double?,
                               destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: preset) else {
            throw ExportError.failed("This recording can't be exported.")
        }
        // Work beside the final file, and replace that only when finished.
        let partial = destination.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + "." + destination.pathExtension)
        defer { try? FileManager.default.removeItem(at: partial) }
        session.outputURL = partial
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true
        if let start, let end {
            session.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48_000), end: CMTime(seconds: end, preferredTimescale: 48_000))
        }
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
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: destination)
        }
    }
}
