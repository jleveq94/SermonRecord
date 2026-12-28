import AVFoundation
import SermonCore
import SermonMedia
import SwiftUI

/// Messages lie over the picture or in space that is always kept for them, so that the picture never changes size.
struct RecordView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingStop = false
    @State private var isChangingLevel = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                PreviewView(layer: model.pipeline.preview.layer)
                    .overlay { if !model.hasVideo { placeholder } }
                    .overlay(alignment: .topLeading) { if model.hasVideo { badge(model.formatText).padding(10) } }
                    .overlay(alignment: .topTrailing) { if model.isRecording { badge("● REC", .red).padding(10) } }
                    .overlay(alignment: .bottom) { WarningsOverlay(issues: model.issues).padding(10) }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(spacing: 6) {
                    LevelMeters(left: model.status.left, right: model.status.right)
                    Button { isChangingLevel = true } label: { SoundLevelLabel(level: model.settings.soundLevel, isMuted: model.isMuted) }
                        .controlSize(.small)
                        .help("Make the recorded sound louder or quieter")
                        .accessibilityLabel("Change the sound level")
                        .popover(isPresented: $isChangingLevel, arrowEdge: .leading) {
                            VStack(alignment: .leading) {
                                Text("Sound level").font(Brand.title(18))
                                LevelSlider()
                                Text(LevelSlider.advice).font(.caption).foregroundStyle(Brand.softInk).fixedSize(horizontal: false, vertical: true)
                                Toggle("Mute the recording", isOn: Binding { model.isMuted } set: { model.setMuted($0) })
                                Divider().padding(.vertical, 4)
                                HeadphoneControls()
                            }
                            .padding().frame(width: 340)
                        }
                }
            }
            if model.settings.sources.count > 1 { SourceBar() }
            HStack(alignment: .center, spacing: 24) {
                recordButton
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(headline).font(Brand.title(28))
                        if isRunning { Text(clockText(model.elapsed)).font(.system(size: 25, weight: .medium)).monospacedDigit() }
                    }
                    Text(subline).font(.title3).foregroundStyle(Brand.softInk).monospacedDigit().minimumScaleFactor(0.7)
                }
                .lineLimit(1)
                Spacer()
                if !model.isRecording, let next = model.nextOccurrence, !next.isSpecial {
                    Button(next.isSkipped ? "Don't Skip" : "Skip This One") { model.setSkipped(!next.isSkipped, next) }
                        .controlSize(.large)
                }
            }
            HStack {
                BrandField("Sermon title", text: $model.draft.title)
                BrandField("Speaker", text: $model.draft.speaker).frame(maxWidth: 220)
                BrandField("Scripture", text: $model.draft.scripture).frame(maxWidth: 180)
            }
            if !model.fillingSources.isEmpty {
                Text("Filled in from \(model.fillingSources.map(\.name).joined(separator: " and ")). You can type over it.").font(.caption).foregroundStyle(Brand.softInk)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(isFilledIn ? 1 : 0).accessibilityHidden(!isFilledIn)
            }
        }
        .padding(20)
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
            HStack(spacing: 12) {
                if model.isRecording {
                    RoundedRectangle(cornerRadius: 3).fill(Brand.ink).frame(width: 18, height: 18)
                } else {
                    Circle().fill(Color(red: 0.93, green: 0.23, blue: 0.2)).padding(4).overlay { Circle().strokeBorder(Brand.cream, lineWidth: 2) }.frame(width: 26, height: 26)
                }
                Text(buttonTitle.uppercased()).padding(.top, 4) // these capitals sit high on their line
            }
        }
        .buttonStyle(RecordButtonStyle(isRecording: model.isRecording))
        .accessibilityLabel(buttonTitle)
        .disabled(model.isFinishing || (!model.isRecording && !model.hasSource))
        .opacity(model.isFinishing || (!model.isRecording && !model.hasSource) ? 0.5 : 1)
        .confirmationDialog("Stop recording?", isPresented: $isConfirmingStop) {
            Button("Stop Recording") { model.stopRecording() }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text(model.activeOccurrence == nil ? "The video will be saved." : "The video will be saved, and this scheduled service won't start again.")
        }
    }

    private var buttonTitle: String { model.isFinishing ? "Saving…" : model.isRecording ? "Stop" : "Record" }

    private var isRunning: Bool { model.isRecording && !model.isFinishing && model.recorderStats.hasStarted }

    private var headline: String {
        if model.isFinishing { return "Saving the recording…" }
        if model.isRecording { return model.recorderStats.hasStarted ? "Recording" : "Waiting for video…" }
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

/// The current warnings. Each can be folded down to its title, to see the picture behind it.
struct WarningsOverlay: View {
    let issues: [HealthIssue]
    @Environment(AppModel.self) private var model
    var body: some View {
        let folded = model.foldedIssues
        VStack(alignment: .leading, spacing: 8) {
            ForEach(issues) { issue in
                if folded.contains(issue.title) {
                    Button { model.foldedIssues.remove(issue.title) } label: {
                        Label(issue.title, systemImage: "exclamationmark.triangle.fill").font(.callout.bold()).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .foregroundStyle(issue.foreground).background(issue.background, in: Capsule())
                    }
                    .buttonStyle(.plain).help("Show the whole message")
                } else {
                    IssueBanner(issue: issue) { model.foldedIssues.insert(issue.title) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension HealthIssue {
    var foreground: Color { severity == .critical ? .white : .black }
    var background: Color { severity == .critical ? Color(red: 0.75, green: 0.1, blue: 0.1) : Color(red: 1, green: 0.82, blue: 0.3) }
}

struct IssueBanner: View {
    @Environment(AppModel.self) private var model
    let issue: HealthIssue
    let fold: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title2)
            VStack(alignment: .leading) {
                Text(issue.title).font(.headline)
                Text(issue.advice)
            }
            Spacer()
            if issue.id == "muted" { Button("Unmute") { model.setMuted(false) } }
            if issue.id == "start" || issue.id == "recorder" { Button("Save Log…") { model.saveLog() } }
            if issue.id == "start" || issue.id == "recorder" { Button("Dismiss") { model.dismissProblem() } }
            Button(action: fold) { Image(systemName: "chevron.down").font(.headline).padding(4).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Make this message smaller").accessibilityLabel("Make this message smaller")
        }
        .padding(12)
        .foregroundStyle(issue.foreground)
        .background(issue.background, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
    }
}

func soundLevelText(_ level: Int) -> String { (level > 0 ? "+" : "") + "\(level) dB" }

/// Always as wide as its longest text, so that changing the level doesn't change the size of the picture beside it.
struct SoundLevelLabel: View {
    let level: Int
    let isMuted: Bool
    var body: some View {
        ZStack {
            Text(soundLevelText(AudioGain.range.upperBound)).hidden()
            Text("Muted").hidden()
            Text(isMuted ? "Muted" : soundLevelText(level)).foregroundStyle(isMuted ? Color.red : Brand.ink)
        }
        .monospacedDigit().lineLimit(1).fixedSize()
    }
}

/// Makes the recorded sound louder or quieter.
struct LevelSlider: View {
    static let advice = "Loud parts should reach yellow, but not stay in red. This changes only the recording, not the sound in the room."
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            Image(systemName: "speaker.fill").foregroundStyle(Brand.softInk).accessibilityHidden(true)
            Slider(value: Binding { Double(model.settings.soundLevel) } set: { value in
                let level = Int(value.rounded())
                if level != model.settings.soundLevel { model.settings.soundLevel = level }
            }, in: Double(AudioGain.range.lowerBound)...Double(AudioGain.range.upperBound))
            .labelsHidden()
            .accessibilityLabel("Sound level").accessibilityValue(soundLevelText(model.settings.soundLevel))
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(Brand.softInk).accessibilityHidden(true)
            Text(soundLevelText(model.settings.soundLevel)).monospacedDigit().frame(width: 52, alignment: .trailing)
            Button("Reset") { model.settings.soundLevel = 0 }.disabled(model.settings.soundLevel == 0)
        }
    }
}

/// Chooses where to hear the recorded sound.
struct HeadphoneControls: View {
    @Environment(AppModel.self) private var model
    @State private var devices: [AudioDevice] = []
    var body: some View {
        @Bindable var model = model
        Group {
            Picker("Listen on headphones", selection: choice) {
                Text("Off").tag(String?.none)
                ForEach(devices) { Text($0.name).tag(String?.some($0.uid)) }
                if let chosen = model.settings.headphones, !devices.contains(where: { $0.uid == chosen.uid }) {
                    Text("\(chosen.name) (not found)").tag(String?.some(chosen.uid))
                }
            }
            if model.settings.headphones != nil {
                LabeledContent("Volume") { Slider(value: $model.settings.headphoneVolume, in: 0...1).accessibilityLabel("Headphone volume") }
            }
            if let problem = model.headphoneProblem { Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
        .task {
            while !Task.isCancelled {
                devices = AudioDevice.outputs().sorted { $0.name < $1.name }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var choice: Binding<String?> {
        Binding {
            model.settings.headphones?.uid
        } set: { uid in
            guard uid != model.settings.headphones?.uid else { return }
            model.settings.headphones = devices.first { $0.uid == uid }.map { Headphones(uid: $0.uid, name: $0.name) }
        }
    }
}

struct LevelMeters: View {
    let left, right: Float
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) { bar(left); bar(right) }
            Text("Sound").font(.caption).foregroundStyle(Brand.softInk)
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
                Brand.ink.opacity(0.13)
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
