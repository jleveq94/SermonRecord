import AppKit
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

    static let shared = AppModel()

    // Saved
    var settings: AppSettings { didSet { settingsChanged(from: oldValue) } }
    var schedule: Schedule { didSet { storage.save(schedule, as: "schedule") } }
    private(set) var recordings: [Recording] { didSet { storage.save(recordings, as: "library") } }
    private var handled: Set<String> { didSet { storage.save(handled, as: "handled") } }

    // Live
    private(set) var status = CapturePipeline.Status()
    private(set) var hasVideo = false
    private(set) var issues: [HealthIssue] = []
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
    @ObservationIgnored private var sourceError: String?
    @ObservationIgnored private var isConnected = false
    @ObservationIgnored private var connectedAt = hostSeconds()
    @ObservationIgnored private var recordingSince = 0.0
    @ObservationIgnored private var nextConnectAttempt = 0.0
    @ObservationIgnored private var nextStartAttempt = 0.0
    @ObservationIgnored private var nextBackupAttempt = 0.0
    @ObservationIgnored private var isBackingUp = false
    @ObservationIgnored private var dropHistory: [Int] = []
    @ObservationIgnored private var announced: Set<String> = []
    @ObservationIgnored private var recordingProblem: HealthIssue?

    private init() {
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
        recoverUnfinished()
        schedule.removeOutdated(now: Date(), calendar: calendar)
        let recent = Day(Date().addingTimeInterval(-14 * 86_400), calendar: calendar).text
        handled = handled.filter { ($0.split(separator: "|").last ?? "") >= recent }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        remote.onCommand = { [weak self] in try self?.perform($0) }
        applyRemoteSettings()
        let timer = Timer(timeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { AppModel.shared.tick() } }
        RunLoop.main.add(timer, forMode: .common) // keeps running while a menu is open
        self.timer = timer
        tick()
    }

    private func recoverUnfinished() {
        for index in recordings.indices where recordings[index].isUnfinished {
            recordings[index].isUnfinished = false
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
        if settings.source != old.source || settings.deckLinkMode != old.deckLinkMode {
            pipeline.disconnect()
            isConnected = false
            sourceError = nil
            nextConnectAttempt = 0
        }
        if settings.backupPath != old.backupPath {
            backupMessage = nil
            nextBackupAttempt = 0
            for index in recordings.indices { recordings[index].backedUp = [] }
        }
        if (settings.remoteEnabled, settings.remotePort, settings.remotePasscode) != (old.remoteEnabled, old.remotePort, old.remotePasscode) {
            applyRemoteSettings()
        }
    }

    private func tick() {
        let host = hostSeconds()
        tickCount += 1
        connectIfNeeded(host)
        status = pipeline.readStatus()
        guard tickCount % 5 == 1 else { return }

        now = Date()
        let video = status.lastVideo.map { host - $0 < 3 } ?? false
        if video != hasVideo { hasVideo = video }
        if let recorder {
            recorder.tick(now: host)
            recorderStats = recorder.stats
            if let error = recorderStats.error, !isFinishing { recordingFailed(error) }
        }
        if tickCount % 20 == 1 { measureDisk() }
        checkHealth(host)
        runSchedule(host)
        if let free = freeBytes, free < Health.criticalFreeBytes, isRecording, !isFinishing {
            // Stop while there is still room to close the file properly.
            stopRecording()
            errorMessage = "Recording stopped because the disk is full. What was recorded so far is saved."
        }
        backUpIfNeeded(host)
        publishRemoteState()
    }

    // MARK: Video source

    private func connectIfNeeded(_ host: Double) {
        guard !isConnected, host >= nextConnectAttempt else { return }
        nextConnectAttempt = host + 5
        let source: CaptureSource
        switch settings.source {
        case .none: return
        case .deckLink(let name): source = DeckLinkSource(deviceName: name, mode: settings.deckLinkMode)
        case .ndi(let name): source = NDISource(sourceName: name)
        case .testPattern: source = TestPatternSource()
        }
        do {
            try pipeline.connect(source)
            isConnected = true
            sourceError = nil
            connectedAt = host
        } catch {
            sourceError = error.localizedDescription
        }
    }

    // MARK: Recording

    var nextOccurrence: Occurrence? {
        schedule.occurrences(from: now, to: now.addingTimeInterval(60 * 86_400), calendar: calendar, includeSkipped: true)
            .first { $0.start > now && !handled.contains($0.id) }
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
        case .stop: stopRecording()
        case .start(let occurrence):
            guard host >= nextStartAttempt else { return }
            do { try startRecording(occurrence) } catch {
                nextStartAttempt = host + 10
                recordingProblem = HealthIssue(id: "start", severity: .critical, title: "The scheduled recording couldn't start", advice: error.localizedDescription)
            }
        }
    }

    func startRecording(_ occurrence: Occurrence? = nil) throws {
        guard !isRecording, !isFinishing else { throw MessageError("Already recording") }
        guard settings.source != .none else { throw MessageError("Choose a video source in Settings first.") }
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
        recording.baseName = freeName(for: recording)
        let recorder = Recorder(url: recording.url(.full), quality: settings.quality, resolution: settings.resolution)
        self.recorder = recorder
        recorderStats = Recorder.Stats()
        recordingSince = hostSeconds()
        dropHistory = []
        recordingProblem = nil
        current = recording
        activeOccurrence = occurrence
        recordings.insert(recording, at: 0)
        pipeline.setRecorder(recorder)
    }

    func stopRecording() {
        guard let recorder, let recording = current, !isFinishing else { return }
        if let activeOccurrence { handled.insert(activeOccurrence.id) }
        isFinishing = true
        pipeline.setRecorder(nil)
        Task {
            let hasFile = await recorder.finish()
            let measured = hasFile ? await Exporter.duration(recording.url(.full)) : nil
            if hasFile {
                update(recording.id) {
                    $0.duration = measured ?? recorder.stats.duration
                    $0.serviceName = self.current?.serviceName ?? $0.serviceName
                    $0.isUnfinished = false
                }
                let details = draft
                do { try rename(recording.id, details: details) } catch { errorMessage = error.localizedDescription }
                draft = SermonDetails()
            } else {
                recordings.removeAll { $0.id == recording.id }
                if recorder.stats.error == nil { errorMessage = "Nothing was recorded because no video arrived." }
            }
            self.recorder = nil
            current = nil
            activeOccurrence = nil
            isFinishing = false
            nextBackupAttempt = 0
        }
    }

    /// Saves what there is. If the schedule still wants a recording, a new file starts a few seconds later.
    private func recordingFailed(_ error: String) {
        let service = activeOccurrence
        stopRecording()
        if let service { handled.remove(service.id) }
        nextStartAttempt = hostSeconds() + 10
        recordingProblem = HealthIssue(id: "recorder", severity: .critical, title: "The recording was interrupted", advice: error)
    }

    func finishBeforeQuitting() async {
        stopRecording()
        while isFinishing { try? await Task.sleep(for: .milliseconds(100)) }
        pipeline.disconnect()
        remote.stop()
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
            try await Exporter.trim(recording.url(.full), from: start, to: end, destination: recording.url(.trimmed), progress: progress)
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
        try await Exporter.audio(recording.url(recording.files.contains(.trimmed) ? .trimmed : .full), destination: recording.url(.audio), progress: progress)
        update(id) { $0.files.insert(.audio); $0.backedUp.remove(.audio) }
    }

    private func run(_ id: UUID, _ label: String, _ work: @escaping @MainActor (Recording, @escaping @Sendable (Double) -> Void) async throws -> Void) {
        guard let recording = recordings.first(where: { $0.id == id }), !isBusy(recording) else { return }
        jobs[id] = Job(label: label, progress: 0)
        Task {
            do {
                try await work(recording) { value in Task { @MainActor in if self.jobs[id] != nil { self.jobs[id]?.progress = value } } }
            } catch { errorMessage = error.localizedDescription }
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
                backupMessage = nil
            case .failure(let error):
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
        input.sourceChosen = settings.source != .none
        input.sourceError = sourceError
        input.secondsWithoutVideo = host - (status.lastVideo ?? connectedAt)
        if isRecording { input.secondsOfSilence = host - max(status.lastLoudAudio ?? 0, recordingSince) }
        input.freeBytes = freeBytes
        input.bytesPerHour = estimatedBytesPerHour
        if let end = recordingEnd { input.hoursNeeded = max(end.timeIntervalSince(now) / 3600, 0.25) }
        else if let next { input.hoursNeeded = next.end.timeIntervalSince(next.start) / 3600 }
        // Dropped frames in roughly the last 30 seconds.
        dropHistory.append(recorderStats.droppedFrames)
        if dropHistory.count > 60 { dropHistory.removeFirst() }
        input.recentDroppedFrames = (dropHistory.last ?? 0) - (dropHistory.first ?? 0)

        var found = Health.evaluate(input)
        if let recordingProblem { found.insert(recordingProblem, at: 0) }
        if let backupMessage { found.append(HealthIssue(id: "backup", severity: .warning, title: "Backup is waiting", advice: backupMessage)) }
        if found != issues { issues = found }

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
        remote.publish(state)
    }

    var formatText: String {
        guard status.height > 0 else { return "" }
        let name = status.height >= 2160 ? "4K" : "\(status.height)p"
        return "\(name) \(status.frameRate.formatted(.number.precision(.fractionLength(0...2))))"
    }
}
