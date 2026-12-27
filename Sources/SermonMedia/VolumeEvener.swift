import AVFoundation
import SermonCore

/// Brings the sound of a recording to the loudness that podcast and video services ask for, so that every week sounds alike.
enum VolumeEvener {
    /// How much louder or quieter this part should be, in decibels. Empty if it is right already, or has no sound.
    static func change(for asset: AVAsset, _ range: CMTimeRange, progress: (Double) -> Void) async throws -> Double? {
        var meter = LoudnessMeter(sampleRate: 48_000)
        try await read(asset, range, progress: progress) { meter.add($0) }
        guard let loudness = meter.loudness else { return nil }
        let change = min(max(LoudnessMeter.target - loudness, Double(AudioGain.range.lowerBound)), Double(AudioGain.range.upperBound))
        return abs(change) < 0.5 ? nil : change
    }

    /// Writes the sound of this part as an audio file.
    static func write(_ asset: AVAsset, _ range: CMTimeRange, change: Double, to url: URL, progress: (Double) -> Void) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: AudioPackets.encoded(bitRate: QualityPreset.audioBitRate))
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ExportError.failed("The sound couldn't be saved.") }
        writer.startSession(atSourceTime: .zero)
        var gain = AudioGain(), written = 0
        gain.decibels = change
        do {
            try await read(asset, range, progress: progress) { samples in
                var samples = samples
                gain.process(&samples, sampleRate: 48_000)
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? ExportError.failed("The sound couldn't be saved.") }
                    try await Task.sleep(for: .milliseconds(2))
                }
                guard let packet = AudioPackets.packet(samples, start: written), input.append(packet) else {
                    throw writer.error ?? ExportError.failed("The sound couldn't be saved.")
                }
                written += samples.count / 2
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ExportError.failed("The sound couldn't be saved.") }
    }

    static func read(_ asset: AVAsset, _ range: CMTimeRange, progress: (Double) -> Void, _ body: ([Float]) async throws -> Void) async throws {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ExportError.failed("The sound can't be read.") }
        let total = max(range.duration.seconds, 0.1)
        var isFirst = true, count = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
            guard !samples.isEmpty, CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: samples.count * MemoryLayout<Float>.size, destination: &samples) == noErr else { continue }
            if isFirst {
                // Keep the sound in step with the picture if it doesn't begin exactly at the start.
                let offset = Int(((sample.presentationTimeStamp - range.start).seconds * 48_000).rounded())
                if offset > 0 { samples = [Float](repeating: 0, count: offset * 2) + samples }
                if offset < 0 { samples.removeFirst(min(-offset * 2, samples.count)) }
                isFirst = samples.isEmpty
                if samples.isEmpty { continue }
            }
            try await body(samples)
            count += samples.count / 2
            progress(min(Double(count) / 48_000 / total, 1))
        }
        guard reader.status == .completed else { throw reader.error ?? ExportError.failed("The sound can't be read.") }
    }
}
