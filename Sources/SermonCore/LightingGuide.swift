import Foundation

/// The steps to a good picture. The lights come first, because the camera is set to match them.
public enum LightingStep: Int, CaseIterable, Identifiable, Sendable {
    case ready, face, background, brightness, color, compare
    public var id: Int { rawValue }

    /// The steps in which something is measured.
    public static let measured: [LightingStep] = [.face, .background, .brightness, .color]

    public var name: String {
        switch self {
        case .ready: "Get ready"
        case .face: "Face"
        case .background: "Background"
        case .brightness: "Brightness"
        case .color: "Color"
        case .compare: "Compare"
        }
    }

    public var title: String {
        switch self {
        case .ready: "Get ready"
        case .face: "Light the face evenly"
        case .background: "Check the background"
        case .brightness: "Set the brightness"
        case .color: "Set the color"
        case .compare: "Before and after"
        }
    }

    public var explanation: String {
        switch self {
        case .ready: "This takes about ten minutes and two people: one at the pulpit, and one at the lights and the camera."
        case .face: "Lights. Both sides of the face should be easy to see."
        case .background: "Lights. The speaker should stand out, so what is behind should be darker."
        case .brightness: "Camera. The white paper shows how bright the picture is, whoever is speaking."
        case .color: "Camera. White paper should look white, not orange or blue."
        case .compare: "This is the picture when you started, and now."
        }
    }

    /// Something to look at that can't be measured.
    public var tip: String? {
        switch self {
        case .face: "Look for yourself: dark shadows under the eyes mean that the light hangs too high. Move it lower and more in front."
        case .brightness: "Leave the shutter at about 1/50 or 1/60. Other settings can make lights flicker."
        case .color: "Lamps of different colors can't all be right. Close the blinds, and use the same kind of lamp everywhere on the stage."
        default: nil
        }
    }

    public var usesPaper: Bool { self == .background || self == .brightness || self == .color }
}

/// What to do in one step.
public struct LightingAdvice: Equatable, Sendable {
    public enum State: Sendable { case good, adjust, missing }
    public var state: State
    public var title: String
    public var actions: [String]

    public static let preparation = [
        "Turn on the lights that you use during the sermon.",
        "Ask someone to stand where the speaker stands and look at the camera.",
        "Give them a sheet of plain white printer paper.",
        "On the camera, change brightness (iris or exposure) and white balance from automatic to manual. If you can't, go on: the steps about lights still help.",
    ]

    public static let finish = [
        "Keep the camera on manual, so that the picture stays this way.",
        "Write down the camera's settings, and mark the lights and dimmers with tape.",
        "Do this again when the lights, the camera or its place changes.",
    ]

    public static func evaluate(_ step: LightingStep, _ reading: LightingReading) -> LightingAdvice? {
        switch step {
        case .ready, .compare: nil
        case .face: face(reading)
        case .background: background(reading)
        case .brightness: brightness(reading)
        case .color: color(reading)
        }
    }

    // MARK: Limits

    static let sideLimit = 1.0 // one side with twice the light of the other still looks natural
    static let backgroundLimit = -0.3
    static let glareLimit = 0.02
    static let paperLevels = 0.75...0.92
    static let warmthLimit = 0.08
    static let greenLimit = 0.05

    private static func findPaper(_ reading: LightingReading) -> LightingAdvice {
        reading.hasPaperPlace ? holdPaper : LightingAdvice(state: .missing, title: "Looking for the face", actions: [
            "Ask the person to look straight at the camera, and to hold the white paper flat under the chin.",
            "Still nothing? Drag a box on the white paper in the picture.",
        ])
    }

    private static let holdPaper = LightingAdvice(state: .missing, title: "Hold up the white paper", actions: [
        "Hold the paper flat under the chin, facing the camera, so that it fills the box in the picture.",
        "Is the box in the wrong place? Drag a new one on the paper in the picture.",
    ])

    private static let tooDarkToJudge = LightingAdvice(state: .adjust, title: "It is too dark to judge", actions: [
        "Turn on the lights that you use during the sermon.",
        "Still dark? Open the iris on the camera for now: choose a smaller f-number.",
    ])

    private static let tooBrightToJudge = LightingAdvice(state: .adjust, title: "It is too bright to judge", actions: [
        "Close the iris on the camera for now: choose a larger f-number.",
    ])

    private static func face(_ reading: LightingReading) -> LightingAdvice {
        guard reading.hasFace, let sides = reading.sides, let level = reading.faceLevel else {
            return LightingAdvice(state: .missing, title: "Looking for the face", actions: [
                "Ask the person to look straight at the camera.",
                "If they are very small in the picture, zoom in.",
                "Still nothing? Drag a box around the face in the picture, from the forehead to the chin.",
            ])
        }
        if reading.faceBurnedOut > 0.2 { return tooBrightToJudge }
        if level < 0.08 { return tooDarkToJudge }
        guard abs(sides) > sideLimit else { return LightingAdvice(state: .good, title: "The face is evenly lit", actions: []) }
        let (dark, bright) = sides > 0 ? ("left", "right") : ("right", "left")
        return LightingAdvice(state: .adjust, title: "The \(dark) side is \(abs(sides) > 2 ? "much " : "")too dark", actions: [
            "Turn up a light on the \(dark) of the picture, or turn down the one on the \(bright).",
            "No dimmers? Move the light on the \(bright) further away, or more in front of the speaker.",
            "Is a window making one side bright? Close the blinds.",
        ])
    }

    private static func background(_ reading: LightingReading) -> LightingAdvice {
        guard let paper = reading.paper else { return findPaper(reading) }
        if paper.burnedOut > 0.2 { return tooBrightToJudge }
        if paper.level < 0.2 { return tooDarkToJudge }
        if let background = reading.background, background > backgroundLimit {
            return LightingAdvice(state: .adjust, title: "The background is too bright", actions: [
                "Turn down the lights that shine on the wall or stage behind the speaker.",
                "Turn up the lights on the speaker.",
                "Is there a window behind the speaker? Close the blinds, or move the camera.",
            ])
        }
        if reading.glare > glareLimit {
            return LightingAdvice(state: .adjust, title: "Something in the picture is too bright", actions: [
                "Look for a window, screen or lamp that is plain white in the picture.",
                "Turn it down or cover it.",
                "Or move or zoom the camera so that it is out of the picture.",
            ])
        }
        return LightingAdvice(state: .good, title: "The speaker stands out", actions: [])
    }

    private static func brightness(_ reading: LightingReading) -> LightingAdvice {
        guard let paper = reading.paper else { return findPaper(reading) }
        if paper.level < paperLevels.lowerBound {
            return LightingAdvice(state: .adjust, title: paper.level < 0.55 ? "Much too dark" : "A little too dark", actions: [
                "Open the iris on the camera: choose a smaller f-number.",
                "Is it open all the way? Turn up the lights on the speaker.",
                "Only if that isn't enough, raise the gain (also called ISO). It makes the picture grainy.",
            ])
        }
        if paper.level > paperLevels.upperBound || paper.burnedOut > 0.2 {
            return LightingAdvice(state: .adjust, title: paper.burnedOut > 0.5 ? "Much too bright" : "A little too bright", actions: [
                "Lower the gain (also called ISO) on the camera, if it was raised.",
                "Then close the iris: choose a larger f-number.",
                "Still too bright? Turn on the camera's ND filter, or turn down the lights on the speaker.",
            ])
        }
        return LightingAdvice(state: .good, title: "The brightness is right", actions: [])
    }

    private static func color(_ reading: LightingReading) -> LightingAdvice {
        guard let paper = reading.paper else { return findPaper(reading) }
        if paper.burnedOut > 0.2 || paper.level < 0.2 {
            return LightingAdvice(state: .adjust, title: "Set the brightness first", actions: ["The color can't be judged yet. Go back to Brightness."])
        }
        let warmth = paper.warmth / warmthLimit, greenness = paper.greenness / greenLimit
        guard max(abs(warmth), abs(greenness)) > 1 else { return LightingAdvice(state: .good, title: "White looks white", actions: []) }
        let title: String, byHand: String
        if abs(warmth) >= abs(greenness) {
            title = "The picture is \(abs(warmth) > 2.5 ? "much " : "")too \(warmth > 0 ? "orange" : "blue")"
            byHand = warmth > 0 ? "Or set it by hand: choose a lower white balance number, such as 3200K instead of 5600K."
                : "Or set it by hand: choose a higher white balance number, such as 5600K instead of 3200K."
        } else {
            title = "The picture is \(abs(greenness) > 2.5 ? "much " : "")too \(greenness > 0 ? "green" : "pink")"
            byHand = "Or set it by hand: move the camera's tint towards \(greenness > 0 ? "magenta (pink)" : "green")."
        }
        return LightingAdvice(state: .adjust, title: title, actions: [
            "While the paper is held up, point the camera at it and use the camera's button to set the white balance.",
            byHand,
            "Go in small steps, and wait a moment after each one.",
        ])
    }
}

/// A needle on a scale.
public struct LightingGauge: Equatable, Sendable, Identifiable {
    public var low, high: String
    /// From -1 to 1.
    public var value: Double
    /// The part of the scale that is good.
    public var good: ClosedRange<Double>
    public var id: String { low }

    private init(_ low: String, _ high: String, _ value: Double, isLowGood: Bool = false) {
        self.low = low; self.high = high
        self.value = min(max(value / 3, -1), 1)
        good = (isLowGood ? -1 : -1 / 3)...(1 / 3)
    }

    public static func gauges(_ step: LightingStep, _ reading: LightingReading) -> [LightingGauge] {
        switch step {
        case .ready, .compare: return []
        case .face: return reading.sides.map { [LightingGauge("Left is brighter", "Right is brighter", $0 / LightingAdvice.sideLimit)] } ?? []
        case .background:
            return reading.background.map { [LightingGauge("Darker", "Too bright", ($0 - LightingAdvice.backgroundLimit) / 1.5 + 1, isLowGood: true)] } ?? []
        case .brightness:
            guard let paper = reading.paper else { return [] }
            let range = LightingAdvice.paperLevels
            let middle = (range.lowerBound + range.upperBound) / 2
            let value = (paper.level - middle) / (range.upperBound - middle)
            return [LightingGauge("Too dark", "Too bright", paper.burnedOut > 0.2 ? max(value, 1.5) : value)]
        case .color:
            guard let paper = reading.paper else { return [] }
            return [LightingGauge("Too blue", "Too orange", paper.warmth / LightingAdvice.warmthLimit),
                    LightingGauge("Too pink", "Too green", paper.greenness / LightingAdvice.greenLimit)]
        }
    }
}

/// Changes only after the same new value came several times in a row, so that advice doesn't flicker.
public struct Steady<Value: Equatable> {
    public private(set) var value: Value?
    private var next: Value?
    private var count = 0
    public init() {}

    public mutating func add(_ new: Value, needed: Int = 3) {
        if new == value { next = nil; count = 0; return }
        count = new == next ? count + 1 : 1
        next = new
        if count >= needed { value = new; next = nil; count = 0 }
    }
}
