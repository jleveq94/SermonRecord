import CoreGraphics
import Foundation
import Observation
import SermonCore
import SermonMedia

/// Walks someone through the lights and the camera settings, using the live picture. Kept while other tabs are open.
@MainActor @Observable
final class LightingGuide {
    private(set) var step = LightingStep.ready
    /// The latest advice for each step.
    private(set) var advice: [LightingStep: LightingAdvice] = [:]
    private(set) var reading = LightingReading()
    private(set) var face: PictureArea?
    private(set) var paper: PictureArea?
    /// Width divided by height, or nil without video.
    private(set) var shape: Double?
    private(set) var before: CGImage?
    private(set) var after: CGImage?
    /// The places that someone drew by hand.
    private(set) var drawnFace: PictureArea?
    private(set) var drawnPaper: PictureArea?
    /// The camera to look at, or nil for the main picture.
    private(set) var camera: UUID?
    var isOpen: Bool { viewers > 0 }

    @ObservationIgnored private var viewers = 0 // two for a moment, when someone leaves the tab and comes right back
    @ObservationIgnored private let analyzer = PictureAnalyzer()
    @ObservationIgnored private var steady = Steady<LightingAdvice>()
    @ObservationIgnored private var lastFace: PictureArea?
    @ObservationIgnored private var wantsImage = false

    func source(in settings: AppSettings) -> UUID? { settings.sources.contains { $0.id == camera } ? camera : settings.scene.main }

    func choose(_ id: UUID) {
        guard id != camera else { return }
        camera = id
        startOver()
        (reading, face, paper, shape, lastFace) = (LightingReading(), nil, nil, nil, nil)
    }

    func startOver() {
        (step, advice, before, after, drawnFace, drawnPaper) = (.ready, [:], nil, nil, nil, nil)
        steady = Steady()
        wantsImage = false
    }

    func go(to new: LightingStep) {
        guard new != step else { return }
        if new == .compare { after = nil }
        step = new
        steady = Steady()
        wantsImage = new == .compare || (before == nil && new != .ready)
    }

    func next() { if let new = LightingStep(rawValue: step.rawValue + 1) { go(to: new) } }
    func back() { if let new = LightingStep(rawValue: step.rawValue - 1) { go(to: new) } }

    /// Uses a box that someone drew on the picture: the paper in the steps that need it, and otherwise the face.
    func draw(_ area: PictureArea) {
        let area = area.clipped
        guard area.width > 0.01, area.height > 0.01, step != .compare else { return }
        if step.usesPaper { drawnPaper = area; paper = area } else { drawnFace = area; face = area }
        steady = Steady()
    }

    /// Goes back to finding the face and the paper automatically.
    func removeDrawing() {
        if step.usesPaper { drawnPaper = nil } else { drawnFace = nil }
        steady = Steady()
    }

    var hasDrawing: Bool { step.usesPaper ? drawnPaper != nil : drawnFace != nil }

    /// Runs for as long as the Lighting tab is open.
    func watch(_ model: AppModel) async {
        viewers += 1
        model.syncPreviews()
        defer {
            viewers -= 1
            model.syncPreviews()
        }
        while !Task.isCancelled {
            let source = source(in: model.settings)
            if let frame = source.flatMap({ model.inputs[$0] })?.currentFrame() {
                let asked = (step, drawnFace, drawnPaper)
                let result = await analyzer.analyze(frame, face: drawnFace, paper: drawnPaper, last: lastFace, wantsImage: wantsImage)
                // Someone may have gone on in the meantime.
                if let result, asked == (step, drawnFace, drawnPaper), source == self.source(in: model.settings) { receive(result, log: model.log) }
            } else if shape != nil {
                (shape, face, paper) = (nil, nil, nil)
            }
            // The recording comes first.
            try? await Task.sleep(for: .seconds(model.isRecording ? 1 : 0.25))
        }
    }

    func receive(_ result: PictureAnalyzer.Result, log: EventLog? = nil) {
        if shape != result.shape { shape = result.shape }
        if let found = result.face { lastFace = found }
        (face, paper) = (result.face, result.paper)
        reading = reading.moved(towards: result.reading, by: 0.5)
        if let image = result.image {
            if before == nil { before = image } else if step == .compare { after = image }
            wantsImage = step == .compare && after == nil
        }
        guard let new = LightingAdvice.evaluate(step, reading) else { return }
        steady.add(new)
        if let value = steady.value, advice[step] != value {
            advice[step] = value
            log?.write("lighting", "\(step.name): \(value.title)")
        }
    }
}
