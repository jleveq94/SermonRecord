import SermonCore
import SermonMedia
import SwiftUI

/// One step at a time: the live picture with a scale on the left, and what to change on the right.
struct LightingView: View {
    @Environment(AppModel.self) private var model
    /// False in tests, which set the guide themselves.
    private let isLive: Bool
    @State private var drawing: PictureArea?

    init(isLive: Bool = true) { self.isLive = isLive }

    private var guide: LightingGuide { model.lighting }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Lighting and color").font(Brand.title(24))
                if model.isRecording {
                    Label("Recording. Changes you make now can be seen in it.", systemImage: "record.circle").font(.callout).foregroundStyle(.red).lineLimit(1)
                }
                Spacer()
                if model.settings.sources.count > 1 {
                    Picker("Camera", selection: Binding { guide.source(in: model.settings) } set: { id in if let id { guide.choose(id) } }) {
                        ForEach(Array(model.settings.sources.enumerated()), id: \.element.id) { index, config in Text(config.label(index)).tag(Optional(config.id)) }
                    }
                    .fixedSize()
                }
                Button("Start Over") { guide.startOver() }.disabled(guide.step == .ready)
            }
            .frame(height: 30)
            StepBar(guide: guide)
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 10) {
                    if guide.step == .compare { comparison } else { picture }
                    // Always the same height, so that the picture keeps its size.
                    GaugeArea(gauges: guide.shape == nil ? [] : LightingGauge.gauges(guide.step, guide.reading)).frame(height: 76)
                }
                panel.frame(width: 310)
            }
        }
        .padding(20)
        .task { if isLive { await guide.watch(model) } }
    }

    // MARK: The picture

    private var picture: some View {
        ZStack {
            Color.black
            if let input = guide.source(in: model.settings).flatMap({ model.inputs[$0] }) { PreviewView(layer: input.preview.layer) }
            if let shape = guide.shape { GeometryReader { marks(in: fitted(shape, in: $0.size)) } } else { placeholder }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    /// Where the video is, between the black bars.
    private func fitted(_ shape: Double, in size: CGSize) -> CGRect {
        let width = min(size.width, size.height * shape), height = width / shape
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private func marks(in video: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if guide.step.usesPaper {
                if let area = drawing ?? guide.paper { AreaMark(title: "White paper", area: area, video: video, isDashed: guide.reading.paper == nil) }
            } else if let area = drawing ?? guide.face {
                AreaMark(title: "Face", area: area, video: video, isDashed: false)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 6).onChanged { drawing = area($0, video) }.onEnded { value in
            guide.draw(area(value, video))
            drawing = nil
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(guide.step.usesPaper ? "Live picture with a box for the white paper" : guide.face == nil ? "Live picture. No face found." : "Live picture. Face found.")
    }

    private func area(_ drag: DragGesture.Value, _ video: CGRect) -> PictureArea {
        let (a, b) = (drag.startLocation, drag.location)
        return PictureArea(x: (min(a.x, b.x) - video.minX) / video.width, y: (min(a.y, b.y) - video.minY) / video.height,
                           width: abs(a.x - b.x) / video.width, height: abs(a.y - b.y) / video.height).clipped
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "video.slash").font(.system(size: 44))
            Text(model.hasSource ? "Waiting for video" : "Choose your video source to begin")
            if !model.hasSource { SettingsLink { Text("Open Settings…") }.controlSize(.large) }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }

    private var comparison: some View {
        VStack(spacing: 10) {
            still(guide.before, "Before")
            still(guide.after, "Now")
        }
    }

    private func still(_ image: CGImage?, _ title: String) -> some View {
        ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
        }
        .overlay(alignment: .topLeading) {
            Text(title).font(.callout.bold()).foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.6), in: Capsule()).padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore).accessibilityLabel("Picture: \(title)")
    }

    // MARK: What to do

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(guide.step.title).font(Brand.title(22))
                    Text(guide.step.explanation).foregroundStyle(Brand.softInk)
                    switch guide.step {
                    case .ready: NumberedList(items: LightingAdvice.preparation)
                    case .compare: results
                    default: measured
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if guide.step != .ready { Button("Back") { guide.back() } }
                Spacer()
                switch guide.step {
                case .ready: mainButton("Start")
                case .compare: Button("Start Over") { guide.startOver() }
                default: if guide.advice[guide.step]?.state == .good { mainButton("Next") } else { Button("Skip for Now") { guide.next() } }
                }
            }
            .controlSize(.large)
        }
        .padding(16)
        .frame(maxHeight: .infinity)
        .card()
    }

    private func mainButton(_ title: String) -> some View {
        Button(title) { guide.next() }.buttonStyle(BrandButtonStyle(isMain: true)).keyboardShortcut(.defaultAction).disabled(guide.shape == nil)
    }

    @ViewBuilder private var measured: some View {
        if let advice = guide.advice[guide.step] {
            StatusLabel(advice: advice)
            if advice.state == .good { Text("Go on to the next step.") } else { NumberedList(items: advice.actions) }
        } else {
            Label("Looking at the picture…", systemImage: "eye").font(.headline)
        }
        if let tip = guide.step.tip { Text(tip).font(.callout).foregroundStyle(Brand.softInk) }
        if guide.hasDrawing {
            Button("Remove My Box") { guide.removeDrawing() }.controlSize(.small).help("Find the place automatically again")
        }
    }

    @ViewBuilder private var results: some View {
        ForEach(LightingStep.measured) { step in
            let isGood = guide.advice[step]?.state == .good
            HStack {
                Image(systemName: isGood ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(isGood ? Color.green : Color.orange)
                VStack(alignment: .leading) {
                    Text(step.name).bold()
                    if !isGood { Text(guide.advice[step].map { $0.state == .adjust ? $0.title : "Not checked" } ?? "Not checked").font(.callout).foregroundStyle(Brand.softInk) }
                }
                Spacer()
                if !isGood { Button("Go Back") { guide.go(to: step) }.controlSize(.small) }
            }
            .accessibilityElement(children: .combine)
        }
        Text("To keep it this way").font(.headline)
        NumberedList(items: LightingAdvice.finish)
    }
}

/// The steps, which can be opened in any order.
private struct StepBar: View {
    let guide: LightingGuide
    var body: some View {
        HStack(spacing: 6) {
            ForEach(LightingStep.allCases) { step in
                let isCurrent = step == guide.step
                Button { guide.go(to: step) } label: {
                    HStack(spacing: 6) {
                        if guide.advice[step]?.state == .good { Image(systemName: "checkmark").foregroundStyle(isCurrent ? Brand.cream : Color.green) } else { Text("\(step.rawValue + 1)") }
                        Text(step.name).lineLimit(1)
                    }
                    .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .foregroundStyle(isCurrent ? Brand.cream : Brand.ink)
                    .background(isCurrent ? Brand.action : Brand.card, in: Capsule())
                    .overlay { if !isCurrent { Capsule().strokeBorder(Brand.line) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(guide.shape == nil && step != .ready)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
    }
}

private struct StatusLabel: View {
    let advice: LightingAdvice
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(advice.title)
        }
        .font(.title2.bold()) // easy to read from a distance
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch advice.state {
        case .good: "checkmark.circle.fill"
        case .adjust: "arrow.up.arrow.down.circle.fill"
        case .missing: "hand.raised.circle.fill"
        }
    }
    private var color: Color {
        switch advice.state {
        case .good: .green
        case .adjust: .orange
        case .missing: Brand.highlight
        }
    }
}

private struct NumberedList: View {
    let items: [String]
    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(index + 1).").bold().monospacedDigit()
                Text(item)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// A box on the picture.
private struct AreaMark: View {
    let title: String
    let area: PictureArea
    let video: CGRect
    let isDashed: Bool
    var body: some View {
        let width = max(area.width * video.width, 4), height = max(area.height * video.height, 4)
        RoundedRectangle(cornerRadius: 4)
            .strokeBorder(Brand.honey, style: StrokeStyle(lineWidth: 2, dash: isDashed ? [6, 4] : []))
            .frame(width: width, height: height)
            .shadow(color: .black, radius: 1)
            .overlay(alignment: .top) {
                Text(title).font(.caption.bold()).foregroundStyle(.white).fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.6), in: Capsule())
                    .offset(y: -22)
            }
            .offset(x: video.minX + area.x * video.width, y: video.minY + area.y * video.height)
    }
}

private struct GaugeArea: View {
    let gauges: [LightingGauge]
    var body: some View {
        VStack(spacing: 8) {
            ForEach(gauges) { gauge in
                HStack(spacing: 10) {
                    Text(gauge.low).frame(width: 105, alignment: .trailing)
                    scale(gauge)
                    Text(gauge.high).frame(width: 105, alignment: .leading)
                }
                .font(.callout).lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Scale from \(gauge.low) to \(gauge.high)")
                .accessibilityValue(gauge.good.contains(gauge.value) ? "Good" : gauge.value < 0 ? gauge.low : gauge.high)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// From 0 at the left end to 1 at the right.
    private func place(_ value: Double) -> CGFloat { CGFloat((value + 1) / 2) }

    private func scale(_ gauge: LightingGauge) -> some View {
        GeometryReader { area in
            let width = area.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Brand.ink.opacity(0.13)).frame(height: 12)
                Rectangle().fill(.green.opacity(0.7)).frame(width: width * (place(gauge.good.upperBound) - place(gauge.good.lowerBound)), height: 12)
                    .offset(x: width * place(gauge.good.lowerBound))
                RoundedRectangle(cornerRadius: 2).fill(Brand.ink).frame(width: 5, height: 26)
                    .offset(x: min(max(width * place(gauge.value) - 2.5, 0), width - 5))
                    .animation(.easeOut(duration: 0.25), value: gauge.value)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 28)
    }
}
