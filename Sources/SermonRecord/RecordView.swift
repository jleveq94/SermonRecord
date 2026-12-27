import AVFoundation
import SermonCore
import SermonMedia
import SwiftUI

struct RecordView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingStop = false
    @State private var isChangingLevel = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 14) {
            ForEach(model.issues) { IssueBanner(issue: $0) }
            HStack(alignment: .top, spacing: 14) {
                PreviewView(layer: model.pipeline.preview.layer)
                    .overlay { if !model.hasVideo { placeholder } }
                    .overlay(alignment: .topLeading) { if model.hasVideo { badge(model.formatText).padding(10) } }
                    .overlay(alignment: .topTrailing) { if model.isRecording { badge("● REC", .red).padding(10) } }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(spacing: 6) {
                    LevelMeters(left: model.status.left, right: model.status.right)
                    Button(soundLevelText(model.settings.soundLevel)) { isChangingLevel = true }
                        .controlSize(.small).monospacedDigit()
                        .help("Make the recorded sound louder or quieter")
                        .accessibilityLabel("Change the sound level")
                        .popover(isPresented: $isChangingLevel, arrowEdge: .leading) {
                            VStack(alignment: .leading) {
                                Text("Sound level").font(.headline)
                                LevelSlider()
                                Text(LevelSlider.advice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding().frame(width: 320)
                        }
                }
            }
            if model.settings.sources.count > 1 { SourceBar() }
            HStack(alignment: .center, spacing: 24) {
                recordButton
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.title.weight(.semibold)).monospacedDigit()
                    Text(subline).font(.title3).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if !model.isRecording, let next = model.nextOccurrence, !next.isSpecial {
                    Button(next.isSkipped ? "Don't Skip" : "Skip This One") { model.setSkipped(!next.isSkipped, next) }
                        .controlSize(.large)
                }
            }
            HStack {
                TextField("Sermon title", text: $model.draft.title)
                TextField("Speaker", text: $model.draft.speaker).frame(maxWidth: 220)
                TextField("Scripture", text: $model.draft.scripture).frame(maxWidth: 180)
            }
            .textFieldStyle(.roundedBorder).controlSize(.large)
            if isFilledIn {
                Text("Filled in from \(model.fillingSources.map(\.name).joined(separator: " and ")). You can type over it.").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
    }

    private var isFilledIn: Bool {
        !model.fillingSources.isEmpty && [\SermonDetails.title, \.speaker, \.scripture].contains { !model.filled[keyPath: $0].isEmpty && model.filled[keyPath: $0] == model.draft[keyPath: $0] }
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "video.slash").font(.system(size: 44))
            Text(model.hasSource ? "Waiting for video from \(model.settings.label(model.settings.scene.main))" : "Choose your video source to begin")
            if !model.hasSource { SettingsLink { Text("Open Settings…") }.controlSize(.large) }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }

    private func badge(_ text: String, _ color: Color = .black.opacity(0.6)) -> some View {
        Text(text).font(.callout.bold()).foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 4)
            .background(color, in: Capsule())
    }

    private var recordButton: some View {
        Button {
            if model.isRecording { isConfirmingStop = true } else {
                do { try model.startRecording() } catch { model.errorMessage = error.localizedDescription }
            }
        } label: {
            Label(model.isFinishing ? "Saving…" : model.isRecording ? "Stop" : "Record",
                  systemImage: model.isRecording ? "stop.fill" : "record.circle")
                .font(.title.bold()).foregroundStyle(.white).frame(width: 190, height: 68)
                .background(model.isRecording ? Color(white: 0.25) : .red, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(model.isFinishing || (!model.isRecording && !model.hasSource))
        .opacity(model.isFinishing || (!model.isRecording && !model.hasSource) ? 0.5 : 1)
        .confirmationDialog("Stop recording?", isPresented: $isConfirmingStop) {
            Button("Stop Recording") { model.stopRecording() }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text(model.activeOccurrence == nil ? "The video will be saved." : "The video will be saved, and this scheduled service won't start again.")
        }
    }

    private var headline: String {
        if model.isFinishing { return "Saving the recording…" }
        if model.isRecording { return model.recorderStats.hasStarted ? "Recording  \(clockText(model.elapsed))" : "Waiting for video…" }
        return model.hasVideo ? "Ready" : "Not ready"
    }

    private var subline: String {
        if model.isRecording {
            guard let end = model.recordingEnd else { return "Press Stop when the service is over" }
            return "Stops by itself at \(end.formatted(date: .omitted, time: .shortened)) (\(clockText(end.timeIntervalSince(model.now))) left)"
        }
        guard let next = model.nextOccurrence else { return "Nothing scheduled" }
        let when = next.start.formatted(.dateTime.weekday(.wide).month().day().hour().minute())
        return next.isSkipped ? "Skipping \(next.name), \(when)" : "Next: \(next.name), \(when)"
    }
}

struct IssueBanner: View {
    @Environment(AppModel.self) private var model
    let issue: HealthIssue
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title2)
            VStack(alignment: .leading) {
                Text(issue.title).font(.headline)
                Text(issue.advice)
            }
            Spacer()
            if issue.id == "start" || issue.id == "recorder" { Button("Save Log…") { model.saveLog() } }
            if issue.id == "start" || issue.id == "recorder" { Button("Dismiss") { model.dismissProblem() } }
        }
        .padding(12)
        .foregroundStyle(issue.severity == .critical ? .white : .black)
        .background(issue.severity == .critical ? Color(red: 0.75, green: 0.1, blue: 0.1) : Color(red: 1, green: 0.82, blue: 0.3), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

func soundLevelText(_ level: Int) -> String { (level > 0 ? "+" : "") + "\(level) dB" }

/// Makes the recorded sound louder or quieter.
struct LevelSlider: View {
    static let advice = "Loud parts should reach yellow, but not stay in red. This changes only the recording, not the sound in the room."
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            Image(systemName: "speaker.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(value: Binding { Double(model.settings.soundLevel) } set: { value in
                let level = Int(value.rounded())
                if level != model.settings.soundLevel { model.settings.soundLevel = level }
            }, in: Double(AudioGain.range.lowerBound)...Double(AudioGain.range.upperBound))
            .labelsHidden()
            .accessibilityLabel("Sound level").accessibilityValue(soundLevelText(model.settings.soundLevel))
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(soundLevelText(model.settings.soundLevel)).monospacedDigit().frame(width: 52, alignment: .trailing)
            Button("Reset") { model.settings.soundLevel = 0 }.disabled(model.settings.soundLevel == 0)
        }
    }
}

struct LevelMeters: View {
    let left, right: Float
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) { bar(left); bar(right) }
            Text("Sound").font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sound level")
        .accessibilityValue("\(Int(max(left, right))) decibels")
    }
    private func bar(_ level: Float) -> some View {
        GeometryReader { area in
            let share = CGFloat(min(max((level + 60) / 60, 0), 1))
            ZStack(alignment: .bottom) {
                Color.secondary.opacity(0.2)
                LinearGradient(stops: [.init(color: .green, location: 0), .init(color: .green, location: 0.7), .init(color: .yellow, location: 0.85), .init(color: .red, location: 1)],
                               startPoint: .bottom, endPoint: .top)
                    .mask(alignment: .bottom) { Rectangle().frame(height: area.size.height * share) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .animation(.linear(duration: 0.1), value: level)
    }
}

struct PreviewView: NSViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        // The layer changes when a source is replaced in Settings.
        if view.layer !== layer { view.layer = layer }
    }
}
