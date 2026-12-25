import XCTest
import PixelOps
@testable import SermonCore

final class ScheduleTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
    // 2026-12-27 is a Sunday.
    lazy var service = WeeklyService(name: "Sunday", weekday: 1, start: TimeOfDay(9), end: TimeOfDay(10, 30))
    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ s: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }
    func decide(_ now: Date, _ s: Schedule, recording: Bool = false, active: Occurrence? = nil, handled: Set<String> = []) -> SchedulerAction {
        Scheduler.decide(now: now, schedule: s, isRecording: recording, active: active, handled: handled, calendar: cal)
    }

    func testStartsAndStops() {
        let s = Schedule(weekly: [service])
        XCTAssertEqual(decide(at(2026, 12, 27, 8, 59, 59), s), .none)
        guard case .start(let o) = decide(at(2026, 12, 27, 9), s) else { return XCTFail() }
        XCTAssertEqual(decide(at(2026, 12, 27, 10, 29, 59), s, recording: true, active: o), .none)
        XCTAssertEqual(decide(at(2026, 12, 27, 10, 30), s, recording: true, active: o), .stop)
        // App opened late: still records the rest. Stopped by hand: stays stopped.
        XCTAssertEqual(decide(at(2026, 12, 27, 9, 40), s), .start(o))
        XCTAssertEqual(decide(at(2026, 12, 27, 9, 40), s, handled: [o.id]), .none)
        XCTAssertEqual(decide(at(2026, 12, 28, 9, 40), s), .none)
    }

    func testAdoptsManualRecordingAndFollowsEdits() {
        var s = Schedule(weekly: [service])
        XCTAssertEqual(decide(at(2026, 12, 27, 8, 50), s, recording: true), .none)
        guard case .adopt(let o) = decide(at(2026, 12, 27, 9), s, recording: true) else { return XCTFail() }
        // A manual recording made after stopping the scheduled one is left alone.
        XCTAssertEqual(decide(at(2026, 12, 27, 9, 30), s, recording: true, handled: [o.id]), .none)
        s.setChange(.times(start: TimeOfDay(9), end: TimeOfDay(11)), for: o)
        XCTAssertEqual(decide(at(2026, 12, 27, 10, 45), s, recording: true, active: o), .none)
        XCTAssertEqual(decide(at(2026, 12, 27, 11), s, recording: true, active: o), .stop)
        // Deleting the service mid-recording keeps its original stop time.
        s = Schedule()
        XCTAssertEqual(decide(at(2026, 12, 27, 10, 29), s, recording: true, active: o), .none)
        XCTAssertEqual(decide(at(2026, 12, 27, 10, 30), s, recording: true, active: o), .stop)
    }

    func testBackToBackServices() {
        let second = WeeklyService(name: "Second", weekday: 1, start: TimeOfDay(10, 30), end: TimeOfDay(12))
        let s = Schedule(weekly: [service, second])
        guard case .start(let first) = decide(at(2026, 12, 27, 9), s) else { return XCTFail() }
        XCTAssertEqual(decide(at(2026, 12, 27, 10, 30), s, recording: true, active: first), .stop)
        guard case .start(let o) = decide(at(2026, 12, 27, 10, 30, 1), s, handled: [first.id]) else { return XCTFail() }
        XCTAssertEqual(o.name, "Second")
    }

    func testSkipOneDateOnly() {
        var s = Schedule(weekly: [service])
        let next = Scheduler.next(after: at(2026, 12, 25, 12), schedule: s, handled: [], calendar: cal)!
        XCTAssertEqual(next.start, at(2026, 12, 27, 9))
        s.setChange(.skipped, for: next)
        XCTAssertEqual(decide(at(2026, 12, 27, 9, 5), s), .none)
        XCTAssertEqual(Scheduler.next(after: at(2026, 12, 25, 12), schedule: s, handled: [], calendar: cal)!.start, at(2027, 1, 3, 9))
        let all = s.occurrences(from: at(2026, 12, 25, 0), to: at(2027, 1, 5, 0), calendar: cal, includeSkipped: true)
        XCTAssertEqual(all.map(\.isSkipped), [true, false])
        s.setChange(nil, for: next)
        XCTAssertTrue(s.changes.isEmpty)
    }

    func testSpecialServicePastMidnight() {
        let s = Schedule(specials: [SpecialService(name: "New Year", day: Day(2026, 12, 31), start: TimeOfDay(23), end: TimeOfDay(0, 30))])
        guard case .start(let o) = decide(at(2027, 1, 1, 0, 10), s) else { return XCTFail() }
        XCTAssertEqual(o.end, at(2027, 1, 1, 0, 30))
        XCTAssertEqual(decide(at(2027, 1, 1, 0, 30), s), .none)
    }

    func testDaylightSavingKeepsWallClock() {
        // Clocks change on 2027-03-14 in New York.
        let list = Schedule(weekly: [service]).occurrences(from: at(2027, 3, 6, 0), to: at(2027, 3, 22, 0), calendar: cal)
        XCTAssertEqual(list.map(\.start), [at(2027, 3, 7, 9), at(2027, 3, 14, 9), at(2027, 3, 21, 9)])
    }

    func testCodableAndOutdated() throws {
        var s = Schedule(weekly: [service], specials: [SpecialService(name: "Old", day: Day(2026, 1, 1), start: TimeOfDay(1), end: TimeOfDay(2))],
                         changes: [DateChange(serviceID: service.id, day: Day(2026, 12, 27), kind: .times(start: TimeOfDay(1), end: TimeOfDay(2)))])
        XCTAssertEqual(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(s)), s)
        s.removeOutdated(now: at(2026, 12, 28, 0), calendar: cal)
        XCTAssertEqual(s.specials.count, 0); XCTAssertEqual(s.changes.count, 1)
    }
}

final class TimingTests: XCTestCase {
    func testClockSurvivesDeviceRestart() {
        var c = SourceClock()
        XCTAssertEqual(c.hostTime(source: 5, now: 100), 100)
        XCTAssertEqual(c.hostTime(source: 6, now: 101.03), 101, accuracy: 1e-9)
        XCTAssertEqual(c.hostTime(source: 0, now: 110), 110)
        XCTAssertEqual(c.hostTime(source: 1, now: 111.02), 111, accuracy: 1e-9)
    }

    func testAudioStaysContinuous() {
        var t = AudioTimeline()
        XCTAssertEqual(t.plan(time: 0.01, frames: 1600), .init(silence: 480, skip: 0))
        t.advance(480 + 1600)
        let next = 2080.0 / 48000
        XCTAssertEqual(t.plan(time: next + 0.02, frames: 1600), .init(silence: 0, skip: 0))
        XCTAssertEqual(t.plan(time: next + 1, frames: 1600), .init(silence: 48000, skip: 0))
        t.advance(48000)
        XCTAssertEqual(t.plan(time: next, frames: 1600), .init(silence: 0, skip: 1600))
        XCTAssertEqual(AudioTimeline().plan(time: -0.01, frames: 1600), .init(silence: 0, skip: 480))
    }

    func testBitRatesAndSizes() {
        let q = QualityPreset.recommended
        let uhd = q.videoBitRate(width: 3840, height: 2160, fps: 30)
        XCTAssertGreaterThan(uhd, 14_000_000); XCTAssertLessThan(uhd, 18_000_000)
        XCTAssertGreaterThan(QualityPreset.maximum.videoBitRate(width: 3840, height: 2160, fps: 30), uhd)
        XCTAssertTrue(ResolutionLimit.source.outputSize(width: 3840, height: 2160) == (3840, 2160))
        XCTAssertTrue(ResolutionLimit.hd1080.outputSize(width: 3840, height: 2160) == (1920, 1080))
        XCTAssertTrue(ResolutionLimit.hd1080.outputSize(width: 1280, height: 720) == (1280, 720))
    }
}

final class LibraryTests: XCTestCase {
    let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    let date = Date(timeIntervalSince1970: 1_798_362_000) // 2026-12-27 09:00 UTC

    func testNames() {
        XCTAssertEqual(FileNaming.baseName(date: date, serviceName: "Sunday", details: .init(), calendar: utc), "2026-12-27 - Sunday 09.00")
        XCTAssertEqual(FileNaming.baseName(date: date, serviceName: "Sunday", details: .init(title: " Hope/Joy? ", speaker: "Pat Lee", scripture: "John 3:16"), calendar: utc),
                       "2026-12-27 - Hope Joy - Pat Lee - John 3.16")
        let long = FileNaming.baseName(date: date, serviceName: "", details: .init(title: String(repeating: "é", count: 300), speaker: String(repeating: "漢", count: 300)), calendar: utc)
        XCTAssertLessThanOrEqual(long.utf8.count, 200)
        XCTAssertEqual(FileNaming.unique("a") { ["a", "a (2)"].contains($0) }, "a (3)")
    }

    func testCleanupWaitsForBackup() {
        var r = Recording(startedAt: date, serviceName: "", details: .init(), folderPath: "/x", baseName: "n")
        let later = date.addingTimeInterval(100 * 86_400)
        XCTAssertTrue(Cleanup.candidates([r], now: later, weeks: 12, backupEnabled: false).isEmpty) // unfinished
        r.isUnfinished = false
        XCTAssertEqual(Cleanup.candidates([r], now: later, weeks: 12, backupEnabled: false).count, 1)
        XCTAssertTrue(Cleanup.candidates([r], now: later, weeks: 12, backupEnabled: true).isEmpty)
        r.backedUp = [.full]
        XCTAssertEqual(Cleanup.candidates([r], now: later, weeks: 12, backupEnabled: true).count, 1)
        XCTAssertTrue(Cleanup.candidates([r], now: later, weeks: 0, backupEnabled: false).isEmpty)
        XCTAssertTrue(Cleanup.candidates([r], now: later, weeks: 26, backupEnabled: false).isEmpty)
    }

    func testBackupCopy() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dest = root.appendingPathComponent("dest")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("a.mov")
        try Data("one".utf8).write(to: file)
        XCTAssertThrowsError(try Backup.copy(file, to: dest)) { XCTAssertEqual($0 as? BackupError, .folderMissing) }
        XCTAssertFalse(fm.fileExists(atPath: dest.path))
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        try Backup.copy(file, to: dest)
        try Data("second".utf8).write(to: file)
        try Backup.copy(file, to: dest)
        XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent("a.mov")), Data("second".utf8))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dest.path), ["a.mov"])
    }
}

final class HealthTests: XCTestCase {
    func ids(_ change: (inout HealthInput) -> Void) -> [String] {
        var i = HealthInput(); i.freeBytes = 500_000_000_000; i.bytesPerHour = 7_000_000_000; change(&i)
        return Health.evaluate(i).map(\.id)
    }
    func testIssues() {
        XCTAssertEqual(ids { _ in }, [])
        XCTAssertEqual(ids { $0.secondsWithoutVideo = 5 }, ["video"])
        XCTAssertEqual(ids { $0.secondsOfSilence = 60 }, [])
        XCTAssertEqual(ids { $0.secondsOfSilence = 60; $0.isRecording = true }, ["audio"])
        XCTAssertEqual(ids { $0.freeBytes = 5_000_000_000 }, ["disk"])
        XCTAssertEqual(ids { $0.sourceChosen = false; $0.secondsWithoutVideo = 9 }, ["source"])
        XCTAssertEqual(ids { $0.isRecording = true; $0.recentDroppedFrames = 100 }, ["drops"])
    }
}

final class PixelTests: XCTestCase {
    func testDeinterlaceKeepsStillDetailAndRemovesCombing() {
        var still: [UInt8] = [100, 100, 105, 105, 110, 110, 115, 115]
        let before = still
        sr_deinterlace(&still, 2, 2, 4)
        XCTAssertEqual(still, before)
        var combed: [UInt8] = [20, 20, 200, 200, 20, 20, 200, 200]
        sr_deinterlace(&combed, 2, 2, 4)
        XCTAssertEqual(combed, [UInt8](repeating: 20, count: 8))
    }
    func testCopyRowsWithPadding() {
        var dst = [UInt8](repeating: 0, count: 6)
        sr_copy_rows(&dst, 3, [1, 2, 9, 9, 3, 4, 9, 9], 4, 2, 2)
        XCTAssertEqual(dst, [1, 2, 0, 3, 4, 0])
    }
}
