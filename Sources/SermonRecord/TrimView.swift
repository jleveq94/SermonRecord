import AVKit
import SermonCore
import SwiftUI

struct TrimView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let recording: Recording
    @State private var player: AVPlayer
    @State private var duration: Double
    @State private var start: Double
    @State private var end: Double
    @State private var position: Double
    @State private var isPlaying = false
    @State private var thumbnails: [CGImage] = []
    @State private var observer: Any?

    init(recording: Recording) {
        self.recording = recording
        let duration = max(recording.duration, 1)
        _player = State(initialValue: AVPlayer(url: recording.url(.full)))
        _duration = State(initialValue: duration)
        _start = State(initialValue: recording.trimStart ?? 0)
        _end = State(initialValue: min(recording.trimEnd ?? duration, duration))
        _position = State(initialValue: recording.trimStart ?? 0)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("Find where the video should begin and press “Start Here”. Then find the end and press “End Here”.").font(Brand.title(18))
            PlayerView(player: player).clipShape(RoundedRectangle(cornerRadius: 8)).frame(minHeight: 300)
            TrimBar(duration: duration, start: $start, end: $end, position: position, thumbnails: thumbnails) { seek($0) }
                .frame(height: 64)
            HStack {
                Button { setStart() } label: { Label("Start Here", systemImage: "arrow.right.to.line") }
                Spacer()
                Button("−1 min") { seek(position - 60) }
                Button("−10 s") { seek(position - 10) }
                Button("−1 s") { seek(position - 1) }
                Button { togglePlay() } label: { Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 30) }
                    .keyboardShortcut(.space, modifiers: []).accessibilityLabel(isPlaying ? "Pause" : "Play")
                Button("+1 s") { seek(position + 1) }
                Button("+10 s") { seek(position + 10) }
                Button("+1 min") { seek(position + 60) }
                Spacer()
                Button { setEnd() } label: { Label("End Here", systemImage: "arrow.left.to.line") }
            }
            HStack {
                Text("At \(clockText(position))").frame(width: 110, alignment: .leading)
                Spacer()
                Text("Keeping \(clockText(start)) to \(clockText(end)), \(clockText(end - start)) long")
                Spacer()
                Text("").frame(width: 110)
            }
            .monospacedDigit().foregroundStyle(Brand.softInk)
            HStack {
                Text("The full recording is always kept.").font(.caption).foregroundStyle(Brand.softInk)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Trimmed Video") { model.saveTrim(recording.id, start: start, end: end); dismiss() }
                    .buttonStyle(BrandButtonStyle(isMain: true)).disabled(end - start < 1)
            }
        }
        .controlSize(.large)
        .padding(20)
        .frame(minWidth: 860, minHeight: 640)
        .branded()
        .task { await prepare() }
        .onDisappear {
            player.pause()
            if let observer { player.removeTimeObserver(observer) }
            observer = nil
        }
    }

    private func setStart() {
        start = min(position, duration - 1)
        if end <= start { end = duration }
    }

    private func setEnd() {
        end = max(position, 1)
        if start >= end { start = 0 }
    }

    private func seek(_ time: Double) {
        position = min(max(time, 0), duration)
        player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func togglePlay() {
        if isPlaying { player.pause() } else {
            if position >= duration - 0.1 { seek(0) }
            player.play()
        }
        isPlaying.toggle()
    }

    private func prepare() async {
        seek(start)
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { time in
            MainActor.assumeIsolated {
                guard isPlaying else { return }
                position = min(time.seconds, duration)
                if player.rate == 0 { isPlaying = false }
            }
        }
        let asset = AVURLAsset(url: recording.url(.full))
        if let length = try? await asset.load(.duration).seconds, length.isFinite, length > 1 {
            if end >= duration || end > length { end = length }
            duration = length
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 200, height: 120)
        generator.appliesPreferredTrackTransform = true
        for index in 0..<10 {
            if Task.isCancelled { return }
            let time = CMTime(seconds: duration * (Double(index) + 0.5) / 10, preferredTimescale: 600)
            if let image = try? await generator.image(at: time).image { thumbnails.append(image) }
        }
    }
}

struct TrimBar: View {
    let duration: Double
    @Binding var start: Double
    @Binding var end: Double
    let position: Double
    let thumbnails: [CGImage]
    let onSeek: (Double) -> Void
    private let handle: CGFloat = 14

    var body: some View {
        GeometryReader { area in
            let width = max(area.size.width - handle * 2, 1)
            let x = { (time: Double) in handle + width * CGFloat(time / duration) }
            let time = { (x: CGFloat) in min(max(Double((x - handle) / width), 0), 1) * duration }
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, image in
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: width / 10, height: area.size.height).clipped()
                    }
                }
                .frame(width: width, height: area.size.height, alignment: .leading).background(.black).offset(x: handle)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("bar")).onChanged { onSeek(time($0.location.x)) })
                Rectangle().fill(.black.opacity(0.6)).frame(width: x(start) - handle).offset(x: handle).allowsHitTesting(false)
                Rectangle().fill(.black.opacity(0.6)).frame(width: handle + width - x(end)).offset(x: x(end)).allowsHitTesting(false)
                Rectangle().strokeBorder(Brand.honey, lineWidth: 3).frame(width: max(x(end) - x(start), 0)).offset(x: x(start)).allowsHitTesting(false)
                grip("chevron.compact.left").offset(x: x(start) - handle)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("bar")).onChanged {
                        start = min(time($0.location.x + handle / 2), end - 1); onSeek(start)
                    })
                grip("chevron.compact.right").offset(x: x(end))
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("bar")).onChanged {
                        end = max(time($0.location.x - handle / 2), start + 1); onSeek(end)
                    })
                Rectangle().fill(.white).frame(width: 2).shadow(radius: 1).offset(x: x(position) - 1).allowsHitTesting(false)
            }
            .coordinateSpace(name: "bar")
        }
    }

    private func grip(_ symbol: String) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Brand.honey).frame(width: handle)
            .overlay { Image(systemName: symbol).foregroundStyle(Brand.burgundy) }
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.player = player
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
}
