import Foundation

public struct HealthIssue: Identifiable, Hashable, Sendable {
    public enum Severity: Int, Comparable, Sendable {
        case warning, critical
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public var id: String
    public var severity: Severity
    public var title: String
    public var advice: String
    public init(id: String, severity: Severity, title: String, advice: String) {
        self.id = id; self.severity = severity; self.title = title; self.advice = advice
    }
}

public struct HealthInput: Sendable {
    public var isRecording = false
    /// A scheduled service starts within the next few minutes.
    public var isStartingSoon = false
    public var sourceChosen = true
    public var sourceError: String?
    public var secondsWithoutVideo = 0.0
    /// The main source's name, given only when there are several.
    public var sourceName: String?
    /// Other sources in use, such as the small picture or the sound, that aren't working.
    public var otherSourcesDown: [String] = []
    /// The sound device's name, when the sound doesn't come with the video.
    public var soundDevice: String?
    /// Why the sound device isn't working.
    public var soundDeviceProblem: String?
    public var secondsOfSilence = 0.0
    /// Someone muted the sound of the recording.
    public var isMuted = false
    public var sound = SoundWatch.Verdict.good
    public var freeBytes: Int64?
    public var bytesPerHour: Int64 = 0
    public var hoursNeeded = 1.0
    public var recentDroppedFrames = 0
    public init() {}
}

public enum Health {
    /// Recording stops itself below this, so that the file can still be closed properly.
    public static let criticalFreeBytes: Int64 = 2_000_000_000
    public static let silenceLevel: Float = -50
    public static let silenceSeconds = 20.0

    public static func evaluate(_ i: HealthInput) -> [HealthIssue] {
        var issues: [HealthIssue] = []
        let matters = i.isRecording || i.isStartingSoon
        if !i.sourceChosen {
            issues.append(.init(id: "source", severity: .critical, title: "No camera selected",
                                advice: "Open Settings and choose the video source."))
        } else if let error = i.sourceError {
            issues.append(.init(id: "source", severity: .critical, title: "Can't connect to the camera", advice: error))
        } else if i.secondsWithoutVideo > 3 {
            issues.append(.init(id: "video", severity: matters ? .critical : .warning, title: "No video signal",
                                advice: "Check that the camera or switcher is on and its cable is plugged in."))
        }
        if let name = i.sourceName, !issues.isEmpty { issues[0].title += ": \(name)" }
        for name in i.otherSourcesDown {
            issues.append(.init(id: "source-" + name, severity: matters ? .critical : .warning, title: "No signal: \(name)",
                                advice: "Check that it is on and connected. The recording continues without it."))
        }
        if let device = i.soundDevice, let problem = i.soundDeviceProblem {
            issues.append(.init(id: "sound", severity: matters ? .critical : .warning, title: "No sound from \(device)",
                                advice: problem + " The recording continues without sound, and picks it up again when it returns."))
        }
        if i.isMuted {
            issues.append(.init(id: "muted", severity: .warning, title: "The sound is muted",
                                advice: i.isRecording ? "The recording continues without sound until you unmute it." : "It is unmuted when a recording starts."))
        } else if i.isRecording, issues.isEmpty, i.secondsOfSilence > silenceSeconds {
            issues.append(.init(id: "audio", severity: .critical, title: "No sound",
                                advice: i.soundDevice.map { "The recording is silent. Check that the sound board is sending to \($0), and the channels chosen in Settings." }
                                    ?? "The recording is silent. Check the sound board's feed to the camera or switcher."))
        } else if matters {
            switch i.sound {
            case .good: break
            case .distorted:
                issues.append(.init(id: "sound-level", severity: .warning, title: "The sound is distorted",
                                    advice: "It is too loud before it reaches this Mac. Turn it down at the sound board or camera."))
            case .tooLoud:
                issues.append(.init(id: "sound-level", severity: .warning, title: "The sound is too loud", advice: "Turn down the sound level, below the sound meters."))
            case .tooQuiet where !i.isRecording: break // nobody may be speaking yet
            case .tooQuiet:
                issues.append(.init(id: "sound-level", severity: .warning, title: "The sound is very quiet",
                                    advice: "If someone is speaking or singing, turn up the sound level, below the sound meters, or turn it up at the sound board."))
            }
        }
        if let free = i.freeBytes {
            let hours = i.bytesPerHour > 0 ? Double(free - criticalFreeBytes) / Double(i.bytesPerHour) : .infinity
            if free < criticalFreeBytes {
                issues.append(.init(id: "disk", severity: .critical, title: "The disk is full",
                                    advice: "Free up space before recording. Old recordings can be moved to the Trash."))
            } else if hours < i.hoursNeeded {
                issues.append(.init(id: "disk", severity: matters ? .critical : .warning, title: "Disk space is low",
                                    advice: String(format: "There is room for about %.1f more hours of recording.", max(hours, 0))))
            }
        }
        if i.isRecording, i.recentDroppedFrames > 30 {
            issues.append(.init(id: "drops", severity: .warning, title: "This Mac is struggling to keep up",
                                advice: "Close other apps. If this keeps happening, choose Full HD in Settings."))
        }
        return issues.sorted { $0.severity > $1.severity }
    }
}
