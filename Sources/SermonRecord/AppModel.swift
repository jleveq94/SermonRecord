import AppKit
import AVFoundation
import CaptureBridge
import Observation
import SermonCore
import SermonMedia
import UserNotifications

struct MessageError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

@MainActor @Observable
final class AppModel {
    struct Job: Equatable { var label: String; var progress: Double }

    private struct Connection {
        var config: SourceConfig
        var isConnected = false
        var since = hostSeconds()
        var nextAttempt = 0.0
        var error: String?
        var lastFormat = ""
    }

    private struct SoundLink {
        var device: SoundDevice
        var isConnected = false
        var nextAttempt = 0.0
        /// When sound last arrived, or when the device was chosen.
        var lastSound = hostSeconds()
        var error: String?
    }

    private struct HeadphoneLink {
        var headphones: Headphones
        var monitor: HeadphoneMonitor?
        var nextAttempt = 0.0
    }

    /// Everything that affects how loud the sound is.
    private struct SoundSetup: Equatable {
        var source: UUID?
        var device: SoundDevice?
        var adjustment = SoundAdjustment()
    }

    static let shared = AppModel()

    // Saved
    var settings: AppSettings { didSet { settingsChanged(from: oldValue) } }
    var schedule: Schedule { didSet { storage.save(schedule, as: "schedule") } }
    private(set) var recordings: [Recording] { didSet { storage.save(recordings, as: "library") } }
    private var handled: Set<String> { didSet { storage.save(handled, as: "handled") } }

    // Live
    struct SourceState: Equatable { var hasVideo = false; var error: String?; var format = "" }

    /// The main source's picture and the chosen source's sound.
    private(set) var status = SourceInput.Status()
    private(set) var sourceStates: [UUID: SourceState] = [:]
    private(set) var inputs: [UUID: SourceInput] = [:]
    private(set) var hasVideo = false
    /// Why the chosen sound device isn't working, if it isn't.
    private(set) var soundProblem: String?
    /// Lasts until someone unmutes it or the next recording starts, so that no service is lost to a forgotten button.
    private(set) var isMuted = false
    /// Why nothing can be heard on the headphones.
    private(set) var headphoneProblem: String?
    /// Set by `checkHealth`, and by tests.
    var issues: [HealthIssue] = [] {
        // A problem that comes back is shown in full again.
        didSet { foldedIssues.formIntersection(issues.map(\.title)) }
    }
    /// The titles of the warnings that are folded down on the Record tab.
    var foldedIssues: Set<String> = []
    private(set) var now = Date()
    private(set) var recorderStats = Recorder.Stats()
    private(set) var current: Recording?
    private(set) var activeOccurrence: Occurrence?
    private(set) var isFinishing = false
    private(set) var freeBytes: Int64?
    private(set) var jobs: [UUID: Job] = [:]
    private(set) var backupMessage: String?
    private(set) var remoteStatus = ""
    /// Title, speaker and scripture for the current or next recording.
    var draft = SermonDetails()
    /// The parts of the draft that came from Planning Center or Church Community Builder.
    private(set) var filled = SermonDetails()
    let planningCenter = PlanReaders.planningCenter()
    let churchCommunityBuilder = PlanReaders.churchCommunityBuilder()
    let lighting = LightingGuide()
    var errorMessage: String?

    var isRecording: Bool { current != nil }
    var calendar: Calendar { .current }

    @ObservationIgnored let pipeline = CapturePipeline()
    @ObservationIgnored private let storage = Storage()
    @ObservationIgnored private let remote = ControlServer()
    @ObservationIgnored private var recorder: Recorder?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var tickCount = 0
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var connections: [UUID: Connection] = [:]
    @ObservationIgnored private let soundID = UUID()
    @ObservationIgnored private var soundInput: SourceInput?
    @ObservationIgnored private var soundLink: SoundLink?
    @ObservationIgnored private var hasAskedForMicrophone = false
    @ObservationIgnored private var recentFailures: [Double] = []
    @ObservationIgnored private var continuesAfterFinish = false
    @ObservationIgnored private var nextStatusLog = 0.0
    @ObservationIgnored let log: EventLog
    @ObservationIgnored private var recordingSince = 0.0
    /// When the sound was last muted or unmuted.
    @ObservationIgnored private var soundSince = 0.0
    @ObservationIgnored private var soundWatch = SoundWatch()
    @ObservationIgnored private var soundSetup = SoundSetup()
    @ObservationIgnored private var headphoneLink: HeadphoneLink?
    @ObservationIgnored private var nextStartAttempt = 0.0
    @ObservationIgnored private var nextBackupAttempt = 0.0
    @ObservationIgnored private var isBackingUp = false
    @ObservationIgnored private var dropHistory: [Int] = []
    @ObservationIgnored private var announced: Set<String> = []
    @ObservationIgnored private var recordingProblem: HealthIssue?

    private init() {
        log = EventLog(folder: storage.folder)
        settings = storage.load("settings", default: AppSettings())
        schedule = storage.load("schedule", default: Schedule())
        recordings = storage.load("library", default: [])
        handled = storage.load("handled", default: [])
    }

    // MARK: Life cycle

    func launch() {
        guard timer == nil else { return }
        // Keep the Mac awake for as long as the app is open, so that scheduled recordings always start.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Waiting for scheduled recordings")
        log.write("app", "Opened. " + SystemReport.summary())
        log.write("settings", describe(settings))
        storage.save(settings, as: "settings") // keeps settings converted from an older version
        recoverUnfinished()
        schedule.removeOutdated(now: Date(), calendar: calendar)
        let recent = Day(Date().addingTimeInterval(-14 * 86_400), calendar: calendar).text
        handled = handled.filter { ($0.split(separator: "|").last ?? "") >= recent }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        remote.onCommand = { [weak self] in try self?.perform($0) }
        applyRemoteSettings()
        syncInputs()
        let timer = Timer(timeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { AppModel.shared.tick() } }
        RunLoop.main.add(timer, forMode: .common) // keeps running while a menu is open
        self.timer = timer
        tick()
    }

    private func recoverUnfinished() {
        for index in recordings.indices where recordings[index].isUnfinished {
            recordings[index].isUnfinished = false
            log.write("recording", "Recovered after an unexpected exit: \(recordings[index].baseName)")
            let id = recordings[index].id, url = recordings[index].url(.full)
            Task {
                if let seconds = await Exporter.duration(url) { update(id) { $0.duration = seconds } }
                else if !FileManager.default.fileExists(atPath: url.path) { recordings.removeAll { $0.id == id } }
            }
        }
    }

    private func settingsChanged(from old: AppSettings) {
        guard settings != old else { return }
        storage.save(settings, as: "settings")
        var repaired = settings
        repaired.repairScene()
        if repaired != settings {
            settings = repaired // runs this again with the repaired settings
            return
        }
        var levelOnly = old
        levelOnly.soundLevels = settings.soundLevels
        levelOnly.headphoneVolume = settings.headphoneVolume
        if levelOnly == settings { // often, while someone moves a slider
            if settings.soundLevel != old.soundLevel { log.write("sound", "Level \(settings.soundLevel) dB") }
            return syncInputs()
        }
        log.write("settings", describe(settings))
        syncInputs()
        if settings.backupPath != old.backupPath {
            backupMessage = nil
            nextBackupAttempt = 0
            for index in recordings.indices { recordings[index].backedUp = [] }
        }
        if (settings.remoteEnabled, settings.remotePort, settings.remotePasscode) != (old.remoteEnabled, old.remotePort, old.remotePasscode) {
            applyRemoteSettings()
        }
        if settings.planningCenter != old.planningCenter {
            schedule.recordsPlanned = settings.planningCenter.recordsPlannedTimes
            planningCenter.refresh(after: 2) // waits for someone who is still typing
        }
        if settings.churchCommunityBuilder != old.churchCommunityBuilder {
            schedule.recordsEvents = settings.churchCommunityBuilder.recordsEventTimes
            churchCommunityBuilder.refresh(after: 2)
        }
    }

    private func tick() {
        let host = hostSeconds()
        tickCount += 1
        readSources(host)
        guard tickCount % 5 == 1 else { return }

        now = Date()
        let video = status.lastVideo.map { host - $0 < 3 } ?? false
        if video != hasVideo { hasVideo = video }
        if let recorder {
            recorder.tick(now: pipeline.timelineNow())
            recorderStats = recorder.stats
            if recorderStats.duration > 300 { recentFailures = [] }
            if let error = recorderStats.error, !isFinishing { recordingFailed(error) }
        }
        if tickCount % 20 == 1 { measureDisk() }
        checkHealth(host)
        runSchedule(host)
        updatePlans()
        fillDraft()
        if let free = freeBytes, free < Health.criticalFreeBytes, isRecording, !isFinishing {
            // Stop while there is still room to close the file properly.
            stopRecording()
            errorMessage = "Recording stopped because the disk is full. What was recorded so far is saved."
        }
        backUpIfNeeded(host)
        publishRemoteState()
        logStatus(host)
    }

    // MARK: Planning Center and Church Community Builder

    func connectPlanningCenter(clientID: String, secret: String) async throws {
        let types = try await planningCenter.connect(account: clientID, secret: secret)
        log.write("planning center", "Connected, \(types.count) service types")
        var options = settings.planningCenter
        options.isConnected = true
        options.serviceTypes = types.count == 1 ? types : options.serviceTypes.filter { types.contains($0) }
        settings.planningCenter = options
    }

    func disconnectPlanningCenter() {
        planningCenter.disconnect()
        settings.planningCenter.isConnected = false
        schedule.updatePlanned(.init(services: []), now: Date(), isRecording: false)
        log.write("planning center", "Disconnected")
    }

    func connectChurchCommunityBuilder(address: String, username: String, password: String) async throws {
        let account = ChurchCommunityBuilderClient.account(address: address, username: username)
        let events = try await churchCommunityBuilder.connect(account: account, secret: password)
        log.write("church community builder", "Connected, \(events.count) different events")
        settings.churchCommunityBuilder.isConnected = true
    }

    func disconnectChurchCommunityBuilder() {
        churchCommunityBuilder.disconnect()
        // Another church may be connected next.
        settings.churchCommunityBuilder.isConnected = false
        settings.churchCommunityBuilder.events = []
        schedule.updatePlanned(.init(services: []), from: .churchCommunityBuilder, now: Date(), isRecording: false)
        log.write("church community builder", "Disconnected")
    }

    private func updatePlans() {
        guard settings.planningCenter.isConnected || settings.churchCommunityBuilder.isConnected else { return }
        let isNear = isRecording || nextOccurrence.map { $0.start.timeIntervalSince(now) < 2 * 3600 } ?? false
        updatePlans(from: planningCenter, \.planningCenter, isConnected: settings.planningCenter.isConnected, isNear: isNear)
        updatePlans(from: churchCommunityBuilder, \.churchCommunityBuilder, isConnected: settings.churchCommunityBuilder.isConnected, isNear: isNear)
    }

    private func updatePlans<Reader: PlanReader>(from sync: PlanSync<Reader>, _ path: KeyPath<AppSettings, Reader.Options>, isConnected: Bool, isNear: Bool) where Reader.Options: Equatable {
        guard isConnected else { return }
        let options = settings[keyPath: path]
        sync.tick(options, isServiceNear: isNear, log: log) { [self] fetch in
            // Settings that changed in the meantime are about to be used for another try.
            guard settings[keyPath: path] == options else { return }
            let old = schedule.planned
            schedule.updatePlanned(fetch, from: sync.source, now: Date(), isRecording: isRecording)
            if schedule.planned != old {
                log.write(sync.source.name.lowercased(), "Schedule updated, \(schedule.planned.filter { $0.source == sync.source }.count) service times")
            }
        }
    }

    /// The services that fill in the title, speaker and scripture.
    var fillingSources: [PlanSource] {
        (settings.planningCenter.isConnected && settings.planningCenter.fillsDetails ? [.planningCenter] : [])
            + (settings.churchCommunityBuilder.isConnected && settings.churchCommunityBuilder.fillsDetails ? [.churchCommunityBuilder] : [])
    }

    /// Planning Center comes first, and an event can fill in what it leaves empty.
    func plannedDetails(of occurrence: Occurrence?) -> SermonDetails {
        let sources = fillingSources
        let planned = sources.contains(.planningCenter) ? occurrence?.planned?.details : nil
        let event = sources.contains(.churchCommunityBuilder) ? occurrence?.event?.details : nil
        return (planned ?? SermonDetails()).completed(from: event ?? SermonDetails())
    }

    /// Fills in the title, speaker and scripture of the current recording, or of a service in the next hours.
    private func fillDraft() {
        guard !fillingSources.isEmpty, !isFinishing else { return }
        let target: Occurrence?
        if isRecording {
            guard let active = activeOccurrence else { return }
            target = schedule.occurrences(from: active.start.addingTimeInterval(-86_400), to: active.end.addingTimeInterval(86_400), calendar: calendar)
                .first { $0.id == active.id } ?? active
        } else {
            target = schedule.occurrences(from: now, to: now.addingTimeInterval(12 * 3600), calendar: calendar).first { !$0.isHandled(in: handled) }
        }
        var newDraft = draft, newFilled = filled
        newDraft.fill(from: plannedDetails(of: target), filled: &newFilled)
        if newDraft != draft { draft = newDraft }
        if newFilled != filled { filled = newFilled }
    }

    /// What Planning Center says now about a finished recording.
    func plannedDetails(of recording: Recording) async throws -> SermonDetails {
        guard let plan = recording.plan else { return SermonDetails() }
        return try await planningCenter.savedClient().details(of: plan, settings.planningCenter)
    }

    // MARK: Video sources

    var hasSource: Bool { settings.sources.contains { $0.choice != .none } }

    /// Makes the open inputs match the settings, leaving unchanged ones running.
    private func syncInputs() {
        guard timer != nil || connections.isEmpty else { return }
        for (id, connection) in connections {
            let config = settings.sources.first { $0.id == id }
            if config == nil || config!.choice != connection.config.choice || config!.deckLinkMode != connection.config.deckLinkMode
                || (config!.leftChannel, config!.rightChannel) != (connection.config.leftChannel, connection.config.rightChannel) {
                pipeline.removeInput(id)
                inputs[id] = nil
                connections[id] = nil
                sourceStates[id] = nil
            }
        }
        for config in settings.sources where connections[config.id] == nil && config.choice != .none {
            inputs[config.id] = pipeline.addInput(id: config.id)
            connections[config.id] = Connection(config: config)
            sourceStates[config.id] = SourceState()
        }
        syncSoundDevice()
        let sound = SoundSetup(source: settings.soundDevice == nil ? settings.audioSource : soundID, device: settings.soundDevice,
                               adjustment: SoundAdjustment(delay: Double(settings.soundDevice?.delayMilliseconds ?? 0) / 1000, gain: Double(settings.soundLevel),
                                                           isMuted: isMuted, reducesRumble: settings.reducesRumble))
        pipeline.setScene(settings.scene, audioSource: sound.source, sound: sound.adjustment)
        if sound != soundSetup { // judge it afresh
            soundSetup = sound
            soundWatch.reset()
        }
        syncHeadphones()
        syncPreviews()
    }

    /// The Lighting tab shows one camera by itself, without the small picture.
    func syncPreviews() { pipeline.showsSourcePreviews = settings.sources.count > 1 || lighting.isOpen }

    func setMuted(_ muted: Bool) {
        guard muted != isMuted else { return }
        isMuted = muted
        soundSince = hostSeconds()
        log.write("sound", muted ? "Muted" : "Unmuted")
        syncInputs()
    }

    private func syncHeadphones() {
        if headphoneLink?.headphones != settings.headphones {
            stopHeadphones()
            headphoneLink = settings.headphones.map { HeadphoneLink(headphones: $0) }
            headphoneProblem = nil
        }
        headphoneLink?.monitor?.volume = Float(settings.headphoneVolume)
    }

    private func stopHeadphones() {
        pipeline.setHeadphones(nil)
        headphoneLink?.monitor?.stop()
        headphoneLink?.monitor = nil
    }

    /// Connects the headphones, and again whenever they come back.
    private func checkHeadphones(_ host: Double) {
        guard let link = headphoneLink, host >= link.nextAttempt else { return }
        if let monitor = link.monitor {
            guard host - monitor.lastPlayed > 2 else { return }
            log.write("sound", "Headphones stopped: \(link.headphones.name)")
            stopHeadphones()
        }
        headphoneLink?.nextAttempt = host + 3
        var problem: String?
        do {
            let monitor = try HeadphoneMonitor(uid: link.headphones.uid, volume: Float(settings.headphoneVolume))
            headphoneLink?.monitor = monitor
            pipeline.setHeadphones(monitor)
            log.write("sound", "Listening on \(link.headphones.name)")
        } catch {
            problem = "Nothing can be played on \(link.headphones.name): \(error.localizedDescription)"
            if problem != headphoneProblem { log.write("sound", "\(link.headphones.name): \(describeError(error))") }
        }
        if problem != headphoneProblem { headphoneProblem = problem }
    }

    private func syncSoundDevice() {
        var chosen = settings.soundDevice
        var current = soundLink?.device
        // A change of timing alone doesn't need a new connection.
        chosen?.delayMilliseconds = 0
        current?.delayMilliseconds = 0
        guard chosen != current else { return }
        if soundLink != nil { pipeline.removeInput(soundID) }
        soundProblem = nil
        soundLink = chosen.map { SoundLink(device: $0) }
        soundInput = chosen == nil ? nil : pipeline.addInput(id: soundID)
    }

    private func readSoundDevice(_ host: Double, _ program: inout SourceInput.Status) {
        guard let input = soundInput, var link = soundLink else { return }
        if !link.isConnected, host >= link.nextAttempt {
            link.nextAttempt = host + 3
            let oldError = link.error
            do {
                guard AudioDevice.inputs().contains(where: { $0.uid == link.device.uid }) else { throw MessageError("It isn't connected or isn't running.") }
                try checkMicrophonePermission()
                try input.connect(AudioDeviceSource(uid: link.device.uid, left: link.device.left, right: link.device.right))
                link.isConnected = true
                link.nextAttempt = host + 3
                log.write("sound", "Connected to \(link.device.name), channels \(link.device.left) and \(link.device.right)")
            } catch {
                link.error = error.localizedDescription
                if link.error != oldError { log.write("sound", "\(link.device.name): \(describeError(error))") }
            }
        }
        let now = input.readStatus()
        if let last = now.lastAudio, last > link.lastSound {
            link.lastSound = last
            link.error = nil
        } else if link.isConnected, host - link.lastSound > 2, host >= link.nextAttempt {
            // Unplugged, or its software stopped. Start again from the beginning.
            log.write("sound", "\(link.device.name) stopped sending sound")
            input.disconnect()
            link.isConnected = false
            link.error = link.error ?? "It stopped sending sound."
        }
        soundLink = link
        let problem = host - link.lastSound > 3 ? link.error ?? "It isn't sending any sound." : nil
        if problem != soundProblem { soundProblem = problem }
        program.takeSound(from: now)
    }

    /// macOS treats every sound input as a microphone, and gives silence to an app that isn't allowed to use it.
    private func checkMicrophonePermission() throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined:
            if !hasAskedForMicrophone {
                hasAskedForMicrophone = true
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            throw MessageError("macOS is asking for permission to use the microphone. Choose Allow.")
        default:
            throw MessageError("macOS isn't letting SermonRecord use sound devices. Turn it on in System Settings > Privacy & Security > Microphone.")
        }
    }

    private func readSources(_ host: Double) {
        var program = SourceInput.Status()
        for (index, config) in settings.sources.enumerated() {
            guard let input = inputs[config.id], var connection = connections[config.id] else { continue }
            if !connection.isConnected, host >= connection.nextAttempt {
                connection.nextAttempt = host + 5
                let oldError = connection.error
                do {
                    if let source = makeSource(config, index: index) { try input.connect(source) }
                    connection.isConnected = true
                    connection.since = hostSeconds()
                    connection.error = nil
                    log.write("source", "\(config.label(index)): connected to \(config.choice.label)")
                } catch {
                    connection.error = error.localizedDescription
                    if oldError != connection.error { log.write("source", "\(config.label(index)): \(describeError(error))") }
                }
            }
            let now = input.readStatus()
            var state = SourceState(hasVideo: now.lastVideo.map { host - $0 < 3 } ?? false, error: connection.error)
            state.format = state.hasVideo ? Self.formatText(now) : ""
            if state.format != connection.lastFormat {
                log.write("source", "\(config.label(index)): " + (state.hasVideo ? "receiving \(now.width)x\(now.height) at \(now.frameRate)" : "video stopped"))
                connection.lastFormat = state.format
            }
            connections[config.id] = connection
            if sourceStates[config.id] != state { sourceStates[config.id] = state }
            if config.id == settings.scene.main {
                (program.lastVideo, program.width, program.height, program.frameRate) = (now.lastVideo, now.width, now.height, now.frameRate)
            }
            if settings.soundDevice == nil, config.id == settings.audioSource { program.takeSound(from: now) }
        }
        readSoundDevice(host, &program)
        if status != program { status = program }
        if !isMuted { soundWatch.add(now: host, loudest: max(program.left, program.right), isCut: program.isCut, heldBack: program.heldBack) }
        checkHeadphones(host)
    }

    private func makeSource(_ config: SourceConfig, index: Int) -> CaptureSource? {
        switch config.choice {
        case .none: return nil
        case .deckLink(let name): return DeckLinkSource(deviceName: name, mode: config.deckLinkMode,
                                                           leftChannel: config.leftChannel ?? 1, rightChannel: config.rightChannel ?? 2)
        case .ndi(let name): return NDISource(sourceName: name)
        case .testPattern: return TestPatternSource(variant: index % 2)
        }
    }

    func changeScene(_ change: (inout SceneLayout) -> Void) { change(&settings.scene) }

    // MARK: Recording

    var nextOccurrence: Occurrence? {
        schedule.occurrences(from: now, to: now.addingTimeInterval(60 * 86_400), calendar: calendar, includeSkipped: true)
            .first { $0.start > now && !$0.isHandled(in: handled) }
    }

    var recordingEnd: Date? { activeOccurrence.map { Scheduler.currentEnd(of: $0, schedule: schedule, calendar: calendar) } }

    var elapsed: Double { recorderStats.duration }

    var estimatedBytesPerHour: Int64 {
        let known = status.height > 0
        let size = settings.resolution.outputSize(width: known ? status.width : 3840, height: known ? status.height : 2160)
        return settings.quality.bytesPerHour(width: size.width, height: size.height, fps: status.frameRate > 0 ? status.frameRate : 30)
    }

    var hoursFree: Double? {
        freeBytes.map { max(0, Double($0 - Health.criticalFreeBytes) / Double(estimatedBytesPerHour)) }
    }

    private func runSchedule(_ host: Double) {
        guard !isFinishing else { return }
        switch Scheduler.decide(now: now, schedule: schedule, isRecording: isRecording, active: activeOccurrence, handled: handled, calendar: calendar) {
        case .none: break
        case .adopt(let occurrence):
            activeOccurrence = occurrence
            current?.serviceName = occurrence.name
            current?.plan = occurrence.planned?.plan
        case .stop: stopRecording()
        case .start(let occurrence):
            guard host >= nextStartAttempt else { return }
            do { try startRecording(occurrence) } catch {
                nextStartAttempt = host + 10
                log.write("recording", "Scheduled start failed: \(describeError(error))")
                recordingProblem = HealthIssue(id: "start", severity: .critical, title: "The scheduled recording couldn't start", advice: error.localizedDescription)
            }
        }
    }

    func startRecording(_ occurrence: Occurrence? = nil) throws {
        guard !isRecording, !isFinishing else { throw MessageError("Already recording") }
        guard hasSource else { throw MessageError("Choose a video source in Settings first.") }
        measureDisk()
        if let freeBytes, freeBytes < Health.criticalFreeBytes { throw MessageError("The disk is full.") }
        let folder = URL(fileURLWithPath: settings.folderPath, isDirectory: true)
        // Without this, an unplugged drive would be replaced by an ordinary folder on the Mac's own disk.
        let parts = folder.pathComponents
        if parts.count > 2, parts[1] == "Volumes", !FileManager.default.fileExists(atPath: "/Volumes/" + parts[2]) {
            throw MessageError("The recordings drive “\(parts[2])” isn't connected.")
        }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            throw MessageError("The recordings folder can't be used. Choose another one in Settings.")
        }
        let start = Date()
        var recording = Recording(startedAt: start, serviceName: occurrence?.name ?? "", details: draft, folderPath: folder.path, baseName: "")
        recording.plan = occurrence?.planned?.plan
        recording.baseName = freeName(for: recording)
        let mode = Recorder.Mode(rawValue: min(recentFailures.count, 2)) ?? .h264
        let recorder = Recorder(url: recording.url(.full), quality: settings.quality, resolution: settings.resolution, mode: mode)
        nextStatusLog = 0
        let cause = occurrence == nil ? "by hand" : "by schedule"
        let input = "source \(status.width)x\(status.height) at \(status.frameRate), layout \(settings.scene.mode.rawValue)"
        let output = "mode \(mode), \(settings.quality.rawValue), \(settings.resolution.rawValue)"
        log.write("recording", "Started \(recording.baseName) \(cause). \(input). \(output). Free: \(freeBytes ?? -1) bytes")
        self.recorder = recorder
        recorderStats = Recorder.Stats()
        recordingSince = hostSeconds()
        setMuted(false)
        soundWatch.reset()
        dropHistory = []
        recordingProblem = nil
        current = recording
        activeOccurrence = occurrence
        recordings.insert(recording, at: 0)
        pipeline.setRecorder(recorder)
    }

    func stopRecording() {
        // Pressing Stop while an interrupted recording is being continued means stop for good.
        continuesAfterFinish = false
        if let activeOccurrence { handled.insert(activeOccurrence.id) }
        finishRecording()
    }

    private func finishRecording() {
        guard let recorder, let recording = current, !isFinishing else { return }
        isFinishing = true
        pipeline.setRecorder(nil)
        Task {
            let hasFile = await recorder.finish()
            let measured = hasFile ? await Exporter.duration(recording.url(.full)) : nil
            let stats = recorder.stats
            log.write("recording", "Finished \(recording.baseName): \(measured ?? stats.duration) seconds, \(stats.droppedFrames) frames dropped, error: \(stats.error ?? "none")")
            // A failure right at the start can leave a file that holds nothing.
            if hasFile, measured != nil || stats.duration > 1 {
                update(recording.id) {
                    $0.duration = measured ?? stats.duration
                    $0.serviceName = self.current?.serviceName ?? $0.serviceName
                    $0.plan = self.current?.plan ?? $0.plan
                    $0.isUnfinished = false
                }
                do { try rename(recording.id, details: draft) } catch { errorMessage = error.localizedDescription }
                if !continuesAfterFinish { (draft, filled) = (SermonDetails(), SermonDetails()) }
            } else {
                recordings.removeAll { $0.id == recording.id }
                if stats.error == nil { errorMessage = "Nothing was recorded because no video arrived." }
            }
            let occurrence = activeOccurrence
            self.recorder = nil
            current = nil
            activeOccurrence = nil
            isFinishing = false
            nextBackupAttempt = 0
            // For changes to the times that waited for the recording to end.
            planningCenter.refresh()
            churchCommunityBuilder.refresh()
            if continuesAfterFinish { continueRecording(occurrence) }
        }
    }

    /// Saves what there is and carries on in a new file straight away, encoding more simply each time it fails.
    private func recordingFailed(_ error: String) {
        let host = hostSeconds()
        recentFailures = recentFailures.filter { host - $0 < 600 } + [host]
        log.write("recording", "FAILED after \(recorderStats.duration) seconds: \(error). Failure \(recentFailures.count) in ten minutes.")
        recordingProblem = HealthIssue(id: "recorder", severity: .critical, title: "The recording was interrupted", advice: error)
        // Several failures in a row won't be fixed by trying faster.
        let isHopeless = recentFailures.count > 5
        continuesAfterFinish = !isHopeless
        if isHopeless { nextStartAttempt = host + 30 }
        finishRecording()
    }

    private func continueRecording(_ occurrence: Occurrence?) {
        continuesAfterFinish = false
        let problem = recordingProblem, wasMuted = isMuted
        do {
            try startRecording(occurrence)
            setMuted(wasMuted)
            recordingProblem = HealthIssue(id: "recorder", severity: .critical, title: "The recording was interrupted, and continues in a new file",
                                           advice: "Nothing needs to be done now. Details: \(problem?.advice ?? "")")
        } catch {
            log.write("recording", "Couldn't continue: \(describeError(error))")
            recordingProblem = problem
        }
    }

    func finishBeforeQuitting() async {
        stopRecording()
        while isFinishing { try? await Task.sleep(for: .milliseconds(100)) }
        for id in inputs.keys { pipeline.removeInput(id) }
        if soundLink != nil { pipeline.removeInput(soundID) }
        stopHeadphones()
        remote.stop()
        log.write("app", "Closed")
        _ = log.contents() // waits until everything is written
    }

    // MARK: Schedule changes

    func setChange(_ kind: DateChange.Kind?, for occurrence: Occurrence) { schedule.setChange(kind, for: occurrence) }

    func setSkipped(_ skipped: Bool, _ occurrence: Occurrence) {
        guard skipped != occurrence.isSkipped else { return }
        setChange(skipped ? .skipped : nil, for: occurrence)
    }

    // MARK: Library

    private func update(_ id: UUID, _ change: (inout Recording) -> Void) {
        guard let index = recordings.firstIndex(where: { $0.id == id }) else { return }
        change(&recordings[index])
    }

    func isBusy(_ recording: Recording) -> Bool { jobs[recording.id] != nil || recording.isUnfinished }

    private func freeName(for recording: Recording) -> String {
        let base = FileNaming.baseName(date: recording.startedAt, serviceName: recording.serviceName, details: recording.details, calendar: calendar)
        return FileNaming.unique(base) { name in
            guard name != recording.baseName else { return false }
            var other = recording
            other.baseName = name
            return MediaKind.allCases.contains { FileManager.default.fileExists(atPath: other.url($0).path) }
                || recordings.contains { $0.id != recording.id && $0.folderPath == recording.folderPath && $0.baseName == name }
        }
    }

    /// Saves the details and renames the recording's files, and their backup copies, to match.
    func rename(_ id: UUID, details: SermonDetails) throws {
        guard var recording = recordings.first(where: { $0.id == id }), jobs[id] == nil else { throw MessageError("This recording is busy. Try again in a moment.") }
        recording.details = details
        let old = recording
        recording.baseName = freeName(for: recording)
        if recording.baseName != old.baseName {
            var moved: [MediaKind] = []
            do {
                for kind in MediaKind.allCases where old.files.contains(kind) {
                    try FileManager.default.moveItem(at: old.url(kind), to: recording.url(kind))
                    moved.append(kind)
                }
            } catch {
                for kind in moved { try? FileManager.default.moveItem(at: recording.url(kind), to: old.url(kind)) }
                throw MessageError("The files couldn't be renamed: \(error.localizedDescription)")
            }
            if let path = settings.backupPath {
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                for kind in old.backedUp {
                    let from = folder.appendingPathComponent(kind.fileName(base: old.baseName)), to = folder.appendingPathComponent(kind.fileName(base: recording.baseName))
                    // If the drive is away, the file is copied again under its new name.
                    if (try? FileManager.default.moveItem(at: from, to: to)) == nil { recording.backedUp.remove(kind) }
                }
            }
        }
        update(id) { $0 = recording }
    }

    func saveTrim(_ id: UUID, start: Double, end: Double) {
        run(id, "Saving the trimmed video…") { recording, progress in
            try await Exporter.trim(recording.url(.full), from: start, to: end, evensVolume: self.settings.evensVolume, destination: recording.url(.trimmed), progress: progress)
            self.update(id) { $0.files.insert(.trimmed); $0.backedUp.remove(.trimmed); $0.trimStart = start; $0.trimEnd = end }
            // Audio saved from an earlier trim would no longer match.
            if recording.files.contains(.audio) { try await self.exportAudio(id, progress) }
        }
    }

    func saveAudio(_ id: UUID) {
        run(id, "Saving the audio…") { _, progress in try await self.exportAudio(id, progress) }
    }

    private func exportAudio(_ id: UUID, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let recording = recordings.first(where: { $0.id == id }) else { return }
        try await Exporter.audio(recording.url(recording.files.contains(.trimmed) ? .trimmed : .full), evensVolume: settings.evensVolume,
                                 destination: recording.url(.audio), progress: progress)
        update(id) { $0.files.insert(.audio); $0.backedUp.remove(.audio) }
    }

    private func run(_ id: UUID, _ label: String, _ work: @escaping @MainActor (Recording, @escaping @Sendable (Double) -> Void) async throws -> Void) {
        guard let recording = recordings.first(where: { $0.id == id }), !isBusy(recording) else { return }
        jobs[id] = Job(label: label, progress: 0)
        Task {
            do {
                try await work(recording) { value in Task { @MainActor in if self.jobs[id] != nil { self.jobs[id]?.progress = value } } }
                log.write("export", "Done: \(label)")
            } catch {
                log.write("export", "FAILED: \(label) \(describeError(error))")
                errorMessage = error.localizedDescription
            }
            jobs[id] = nil
            nextBackupAttempt = 0
        }
    }

    func moveToTrash(_ ids: [UUID]) {
        for id in ids {
            guard let recording = recordings.first(where: { $0.id == id }), !isBusy(recording) else { continue }
            do {
                for kind in recording.files {
                    let url = recording.url(kind)
                    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                    update(id) { $0.files.remove(kind) }
                }
                recordings.removeAll { $0.id == id }
            } catch {
                errorMessage = "“\(recording.baseName)” couldn't be moved to the Trash: \(error.localizedDescription)"
                return
            }
        }
    }

    var oldRecordings: [Recording] {
        Cleanup.candidates(recordings, now: now, weeks: settings.cleanupWeeks, backupEnabled: settings.backupPath != nil).filter { !isBusy($0) }
    }

    func size(of recordings: [Recording]) -> Int64 {
        recordings.flatMap { r in r.files.map { r.url($0) } }.reduce(0) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    // MARK: Backup

    /// Copies one file at a time, and never while recording, so that the disk is free for the recording.
    private func backUpIfNeeded(_ host: Double) {
        guard let path = settings.backupPath, !isBackingUp, !isRecording, host >= nextBackupAttempt,
              let recording = recordings.first(where: { !$0.pendingBackup.isEmpty && jobs[$0.id] == nil }),
              let kind = recording.pendingBackup.first else { return }
        let source = recording.url(kind)
        guard FileManager.default.fileExists(atPath: source.path) else {
            // Someone moved or deleted it in Finder.
            update(recording.id) { $0.files.remove(kind) }
            if recording.files == [kind] { recordings.removeAll { $0.id == recording.id } }
            return
        }
        isBackingUp = true
        jobs[recording.id] = Job(label: "Copying to backup…", progress: -1)
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try Backup.copy(source, to: URL(fileURLWithPath: path, isDirectory: true)) }
            }.value
            switch result {
            case .success:
                if settings.backupPath == path { update(recording.id) { $0.backedUp.insert(kind) } }
                log.write("backup", "Copied \(source.lastPathComponent)")
                backupMessage = nil
            case .failure(let error):
                if backupMessage != error.localizedDescription { log.write("backup", "Waiting: \(describeError(error))") }
                backupMessage = error.localizedDescription
                nextBackupAttempt = hostSeconds() + 60
            }
            jobs[recording.id] = nil
            isBackingUp = false
        }
    }

    // MARK: Problems

    private func measureDisk() {
        var url = URL(fileURLWithPath: settings.folderPath)
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 { url.deleteLastPathComponent() }
        freeBytes = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage)
            .flatMap { $0 > 0 ? $0 : nil } // some external drives report zero here
            ?? (try? FileManager.default.attributesOfFileSystem(forPath: url.path)[.systemFreeSize] as? NSNumber)?.int64Value
    }

    private func checkHealth(_ host: Double) {
        let next = nextOccurrence.flatMap { $0.isSkipped ? nil : $0 }
        var input = HealthInput()
        input.isRecording = isRecording
        input.isStartingSoon = next.map { $0.start.timeIntervalSince(now) < 15 * 60 } ?? false
        let main = settings.scene.main.flatMap { connections[$0] }
        input.sourceChosen = main != nil
        input.sourceError = main?.error
        input.secondsWithoutVideo = host - (status.lastVideo ?? main?.since ?? host)
        if settings.sources.count > 1 { input.sourceName = settings.label(settings.scene.main) }
        for id in Set([settings.scene.visibleInset, settings.soundDevice == nil ? settings.audioSource : nil].compactMap { $0 }) where id != settings.scene.main {
            let hasVideo = sourceStates[id]?.hasVideo ?? false
            let waited = host - (connections[id]?.since ?? 0)
            if !hasVideo, waited > 3 { input.otherSourcesDown.append(settings.label(id)) }
        }
        input.soundDevice = settings.soundDevice?.name
        input.soundDeviceProblem = soundProblem
        if isRecording { input.secondsOfSilence = host - max(status.lastLoudAudio ?? 0, recordingSince, soundSince) }
        input.isMuted = isMuted
        input.sound = soundWatch.verdict
        input.freeBytes = freeBytes
        input.bytesPerHour = estimatedBytesPerHour
        if let end = recordingEnd { input.hoursNeeded = max(end.timeIntervalSince(now) / 3600, 0.25) }
        else if let next { input.hoursNeeded = next.end.timeIntervalSince(next.start) / 3600 }
        // Dropped frames in roughly the last 30 seconds.
        dropHistory.append(recorderStats.droppedFrames + pipeline.skippedFrames)
        if dropHistory.count > 60 { dropHistory.removeFirst() }
        input.recentDroppedFrames = max(0, (dropHistory.last ?? 0) - (dropHistory.first ?? 0))

        var found = Health.evaluate(input)
        if let recordingProblem { found.insert(recordingProblem, at: 0) }
        if let backupMessage { found.append(HealthIssue(id: "backup", severity: .warning, title: "Backup is waiting", advice: backupMessage)) }
        if settings.planningCenter.isConnected, let problem = planningCenter.warning(host) {
            found.append(HealthIssue(id: "planning-center", severity: .warning, title: "Planning Center isn't updating",
                                     advice: problem + " Services that are already in the schedule are still recorded."))
        }
        if settings.churchCommunityBuilder.isConnected, let problem = churchCommunityBuilder.warning(host) {
            found.append(HealthIssue(id: "church-community-builder", severity: .warning, title: "Church Community Builder isn't updating",
                                     advice: problem + " Services that are already in the schedule are still recorded."))
        }
        if found != issues {
            let old = Set(issues.map(\.title)), new = Set(found.map(\.title))
            for issue in found where !old.contains(issue.title) { log.write("warning", "\(issue.title): \(issue.advice)") }
            for title in old.subtracting(new) { log.write("warning", "Cleared: \(title)") }
            issues = found
        }

        let critical = found.filter { $0.severity == .critical && (isRecording || input.isStartingSoon || $0.id == "start" || $0.id == "recorder") }
        for issue in critical where !announced.contains(issue.id) { announce(issue) }
        announced = Set(critical.map(\.id))
    }

    func dismissProblem() { recordingProblem = nil }

    private func announce(_ issue: HealthIssue) {
        NSSound(named: "Sosumi")?.play()
        let content = UNMutableNotificationContent()
        content.title = issue.title
        content.body = issue.advice
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: issue.id, content: content, trigger: nil))
    }

    // MARK: Bitfocus Companion

    private func applyRemoteSettings() {
        if settings.remoteEnabled { remote.start(port: settings.remotePort, passcode: settings.remotePasscode) } else { remote.stop() }
    }

    private func perform(_ command: RemoteCommand) throws {
        func source(_ number: Int) throws -> UUID {
            guard settings.sources.indices.contains(number - 1) else { throw MessageError("There is no source \(number)") }
            return settings.sources[number - 1].id
        }
        switch command {
        case .hello, .ping: break // hello carries the passcode
        default: log.write("companion", "\(command)")
        }
        switch command {
        case .startRecording: if !isRecording { try startRecording() }
        case .stopRecording: stopRecording()
        case .toggleRecording: if isRecording { stopRecording() } else { try startRecording() }
        case .skipNext, .restoreNext, .toggleSkipNext:
            guard let next = nextOccurrence else { throw MessageError("Nothing is scheduled") }
            guard !next.isSpecial else { throw MessageError("Special services can only be changed in the app") }
            setSkipped(command == .toggleSkipNext ? !next.isSkipped : command == .skipNext, next)
        case .setDetails(let title, let speaker, let scripture):
            if let title { draft.title = title }
            if let speaker { draft.speaker = speaker }
            if let scripture { draft.scripture = scripture }
        case .setLayout(let mode):
            guard mode == .single || settings.sources.count > 1 else { throw MessageError("Add a second source in Settings first") }
            changeScene { $0.mode = mode }
        case .swapSources: changeScene { $0.swap() }
        case .setMainSource(let number):
            let id = try source(number)
            changeScene { $0.setMain(id) }
        case .setInsetSource(let number):
            let id = try source(number)
            changeScene { $0.setInset(id) }
        case .setCorner(let corner): changeScene { $0.corner = corner }
        case .setInsetSize(let size): changeScene { $0.size = size }
        case .setSoundLevel(let level): settings.soundLevel = level
        case .changeSoundLevel(let change): settings.soundLevel += change
        case .mute: setMuted(true)
        case .unmute: setMuted(false)
        case .toggleMute: setMuted(!isMuted)
        case .hello, .ping: break
        }
        publishRemoteState()
    }

    private func publishRemoteState() {
        let text: String
        if !settings.remoteEnabled { text = "Off" }
        else if let error = remote.errorText { text = error }
        else if let port = remote.port { text = remote.clientCount == 0 ? "Listening on port \(port)" : "Connected (\(remote.clientCount))" }
        else { text = "Starting…" }
        if text != remoteStatus { remoteStatus = text }
        guard settings.remoteEnabled else { return }

        var state = RemoteState()
        state.recording = isRecording && !isFinishing
        state.waitingForVideo = state.recording && !recorderStats.hasStarted
        state.elapsedSeconds = state.recording ? Int(elapsed) : 0
        if state.recording, let end = recordingEnd { state.remainingSeconds = max(0, Int(end.timeIntervalSince(now))) }
        state.serviceName = current?.serviceName ?? ""
        state.videoOK = hasVideo
        state.videoFormat = hasVideo ? formatText : ""
        (state.soundLevel, state.soundMuted) = (settings.soundLevel, isMuted)
        state.audioLevel = Int(max(status.left, status.right).rounded())
        state.audioOK = status.lastLoudAudio.map { hostSeconds() - $0 < Health.silenceSeconds } ?? false
        if let issue = issues.first {
            state.alertLevel = issue.severity == .critical ? "critical" : "warning"
            state.alertText = issue.title
        }
        if let next = nextOccurrence {
            state.nextName = next.name
            state.nextStart = Int(next.start.timeIntervalSince1970)
            state.nextSkipped = next.isSkipped
        }
        state.freeHours = hoursFree.map { ($0 * 10).rounded() / 10 }
        (state.title, state.speaker, state.scripture) = (draft.title, draft.speaker, draft.scripture)
        state.sources = settings.sources.enumerated().map { .init(name: $1.label($0), ok: sourceStates[$1.id]?.hasVideo ?? false) }
        func number(_ id: UUID?) -> Int { (settings.sources.firstIndex { $0.id == id } ?? -1) + 1 }
        let scene = settings.scene
        (state.layout, state.mainSource, state.insetSource) = (scene.mode, number(scene.main), number(scene.visibleInset))
        (state.insetCorner, state.insetSize) = (scene.corner, scene.size)
        remote.publish(state)
    }

    var formatText: String { Self.formatText(status) }

    private static func formatText(_ status: SourceInput.Status) -> String {
        guard status.height > 0 else { return "" }
        let name = status.height >= 2160 ? "4K" : "\(status.height)p"
        return "\(name) \(status.frameRate.formatted(.number.precision(.fractionLength(0...2))))"
    }

    // MARK: Troubleshooting log

    private func describe(_ settings: AppSettings) -> String {
        var shown = settings
        if !shown.remotePasscode.isEmpty { shown.remotePasscode = "(hidden)" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(shown)).map { String(decoding: $0, as: UTF8.self) } ?? "?"
    }

    /// A line of numbers every 15 seconds while recording, and every 5 minutes otherwise.
    private func logStatus(_ host: Double) {
        guard host >= nextStatusLog else { return }
        nextStatusLog = host + (isRecording ? 15 : 300)
        var parts: [String] = []
        if isRecording {
            parts.append("recording " + String(format: "%.1f", recorderStats.duration) + " s, dropped \(recorderStats.droppedFrames)")
        } else { parts.append("idle") }
        parts.append("skipped \(pipeline.skippedFrames), sound \(Int(status.left))/\(Int(status.right)) dB, free \((freeBytes ?? 0) / 1_000_000) MB")
        parts.append(SystemReport.load())
        for (index, config) in settings.sources.enumerated() {
            guard let input = inputs[config.id] else { continue }
            let s = input.peekStatus()
            var age = "never"
            if let last = s.lastVideo { age = String(format: "%.2f s ago", host - last) }
            parts.append("\(config.label(index)): \(s.videoFrames) frames, \(s.audioPackets) sound packets, \(s.clockRestarts) restarts, last frame \(age)")
        }
        if let soundInput, let link = soundLink {
            let s = soundInput.peekStatus()
            var age = "never"
            if let last = s.lastAudio { age = String(format: "%.2f s ago", host - last) }
            parts.append("\(link.device.name): \(s.audioPackets) sound packets, \(s.clockRestarts) restarts, last \(age)")
        }
        let text = parts.joined(separator: "; ")
        log.write("status", text)
    }

    /// Asks where to save one text file with everything needed to look into a problem.
    func saveLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SermonRecord Log \(Date().formatted(.iso8601.year().month().day())).txt"
        panel.message = "The log has no video, sound, passcode or logins for Planning Center or Church Community Builder. It does include service names, sermon titles, speaker names, file names and the names of your video sources and sound devices."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try writeReport(to: url) } catch { errorMessage = "The log couldn't be saved: \(error.localizedDescription)" }
    }

    func writeReport(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let scheduleText = (try? encoder.encode(schedule)).map { String(decoding: $0, as: UTF8.self) } ?? "?"
        var files: [String] = []
        for r in recordings.prefix(30) {
            let kinds = r.files.map(\.rawValue).sorted().joined(separator: " ")
            let copies = r.backedUp.map(\.rawValue).sorted().joined(separator: " ")
            files.append("\(r.baseName) | \(Int(r.duration)) s | \(size(of: [r])) bytes | files: \(kinds) | backed up: \(copies) | unfinished: \(r.isUnfinished)")
        }
        let sections: [(String, String)] = [
            ("SYSTEM", SystemReport.full(recordingsFolder: settings.folderPath)),
            ("SETTINGS", describe(settings)),
            ("SCHEDULE", scheduleText),
            ("RECORDINGS", files.isEmpty ? "None" : files.joined(separator: "\n")),
            ("CRASH REPORTS", SystemReport.crashReports()),
            ("LOG", log.contents()),
        ]
        let text = sections.map { "===== \($0.0) =====\n\($0.1)\n" }.joined(separator: "\n")
        try Data(EventLog.redact(text).utf8).write(to: url, options: .atomic)
    }
}
