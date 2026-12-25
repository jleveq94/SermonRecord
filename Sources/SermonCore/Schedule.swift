import Foundation

/// A wall-clock time, stored as minutes after midnight.
public struct TimeOfDay: Codable, Hashable, Comparable, Sendable {
    public var minutes: Int
    public init(minutes: Int) { self.minutes = min(max(minutes, 0), 24 * 60 - 1) }
    public init(_ hour: Int, _ minute: Int = 0) { self.init(minutes: hour * 60 + minute) }
    public var hour: Int { minutes / 60 }
    public var minute: Int { minutes % 60 }
    public static func < (a: Self, b: Self) -> Bool { a.minutes < b.minutes }
}

/// A calendar day with no time zone attached.
public struct Day: Codable, Hashable, Comparable, Sendable {
    public var year, month, day: Int
    public init(_ year: Int, _ month: Int, _ day: Int) { (self.year, self.month, self.day) = (year, month, day) }
    public init(_ date: Date, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(c.year!, c.month!, c.day!)
    }
    public var text: String { String(format: "%04d-%02d-%02d", year, month, day) }
    public func date(at time: TimeOfDay, calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: time.hour, minute: time.minute))
    }
    public static func < (a: Self, b: Self) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
}

public struct WeeklyService: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// 1 = Sunday … 7 = Saturday, as in `Calendar`.
    public var weekday: Int
    public var start: TimeOfDay
    public var end: TimeOfDay
    public var isEnabled: Bool
    public init(id: UUID = UUID(), name: String, weekday: Int, start: TimeOfDay, end: TimeOfDay, isEnabled: Bool = true) {
        self.id = id; self.name = name; self.weekday = weekday; self.start = start; self.end = end; self.isEnabled = isEnabled
    }
}

/// A service on one date only, such as Christmas Eve.
public struct SpecialService: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var day: Day
    public var start: TimeOfDay
    public var end: TimeOfDay
    public init(id: UUID = UUID(), name: String, day: Day, start: TimeOfDay, end: TimeOfDay) {
        self.id = id; self.name = name; self.day = day; self.start = start; self.end = end
    }
}

/// Skips, or changes the times of, one date of a weekly service.
public struct DateChange: Codable, Hashable, Sendable {
    public enum Kind: Codable, Hashable, Sendable {
        case skipped
        case times(start: TimeOfDay, end: TimeOfDay)
    }
    public var serviceID: UUID
    public var day: Day
    public var kind: Kind
    public init(serviceID: UUID, day: Day, kind: Kind) { self.serviceID = serviceID; self.day = day; self.kind = kind }
}

/// One concrete recording window.
public struct Occurrence: Hashable, Identifiable, Sendable {
    public var serviceID: UUID
    public var day: Day
    public var name: String
    public var start: Date
    public var end: Date
    public var isSpecial: Bool
    public var isSkipped: Bool
    public var isChanged: Bool
    /// Stays the same when the times are edited, so a finished service is never recorded twice.
    public var id: String { "\(serviceID.uuidString)|\(day.text)" }
}

public struct Schedule: Codable, Equatable, Sendable {
    public var weekly: [WeeklyService]
    public var specials: [SpecialService]
    public var changes: [DateChange]
    public init(weekly: [WeeklyService] = [], specials: [SpecialService] = [], changes: [DateChange] = []) {
        self.weekly = weekly; self.specials = specials; self.changes = changes
    }

    /// Windows that overlap the given range, in start order.
    public func occurrences(from: Date, to: Date, calendar: Calendar, includeSkipped: Bool = false) -> [Occurrence] {
        var result: [Occurrence] = []
        func add(_ id: UUID, _ name: String, _ day: Day, _ start: TimeOfDay, _ end: TimeOfDay,
                 special: Bool, skipped: Bool, changed: Bool) {
            guard start != end, let s = day.date(at: start, calendar: calendar),
                  var e = day.date(at: end, calendar: calendar) else { return }
            if end < start { // runs past midnight
                guard let next = calendar.date(byAdding: .day, value: 1, to: e) else { return }
                e = next
            }
            guard e > from, s < to, includeSkipped || !skipped else { return }
            result.append(Occurrence(serviceID: id, day: day, name: name, start: s, end: e,
                                     isSpecial: special, isSkipped: skipped, isChanged: changed))
        }
        // Begin a day early to catch a service that started before midnight. Step from noon to avoid DST edges.
        var cursor = calendar.date(byAdding: .hour, value: 12, to: calendar.startOfDay(for: from))!
        cursor = calendar.date(byAdding: .day, value: -1, to: cursor)!
        let last = calendar.date(byAdding: .day, value: 1, to: to)!
        while cursor < last {
            let day = Day(cursor, calendar: calendar)
            let weekday = calendar.component(.weekday, from: cursor)
            for service in weekly where service.isEnabled && service.weekday == weekday {
                switch changes.last(where: { $0.serviceID == service.id && $0.day == day })?.kind {
                case .skipped:
                    add(service.id, service.name, day, service.start, service.end, special: false, skipped: true, changed: true)
                case .times(let s, let e):
                    add(service.id, service.name, day, s, e, special: false, skipped: false, changed: true)
                case nil:
                    add(service.id, service.name, day, service.start, service.end, special: false, skipped: false, changed: false)
                }
            }
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor)!
        }
        for s in specials {
            add(s.id, s.name, s.day, s.start, s.end, special: true, skipped: false, changed: false)
        }
        return result.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    public mutating func setChange(_ kind: DateChange.Kind?, for occurrence: Occurrence) {
        changes.removeAll { $0.serviceID == occurrence.serviceID && $0.day == occurrence.day }
        if let kind { changes.append(DateChange(serviceID: occurrence.serviceID, day: occurrence.day, kind: kind)) }
    }

    /// Drops special services and one-date changes that are well in the past.
    public mutating func removeOutdated(now: Date, calendar: Calendar) {
        guard let limit = calendar.date(byAdding: .day, value: -7, to: now) else { return }
        let day = Day(limit, calendar: calendar)
        specials.removeAll { $0.day < day }
        changes.removeAll { $0.day < day }
    }
}

public enum SchedulerAction: Equatable, Sendable {
    case none
    case start(Occurrence)
    /// A volunteer already pressed Record before the service began: let the schedule stop that recording.
    case adopt(Occurrence)
    case stop
}

public enum Scheduler {
    /// Decides what should happen right now.
    /// - Parameters:
    ///   - isRecording: whether anything is recording.
    ///   - active: the scheduled service the current recording belongs to, if any.
    ///   - handled: IDs of services that finished or that someone stopped by hand.
    public static func decide(now: Date, schedule: Schedule, isRecording: Bool, active: Occurrence?,
                              handled: Set<String>, calendar: Calendar) -> SchedulerAction {
        let open = schedule.occurrences(from: now, to: now.addingTimeInterval(1), calendar: calendar)
            .filter { $0.start <= now && now < $0.end }
        if isRecording {
            guard let active else {
                return open.first { !handled.contains($0.id) }.map(SchedulerAction.adopt) ?? .none
            }
            return now >= currentEnd(of: active, schedule: schedule, calendar: calendar) ? .stop : .none
        }
        // Not worth starting a file for the last few seconds of a window.
        return open.first { !handled.contains($0.id) && $0.end.timeIntervalSince(now) > 15 }.map(SchedulerAction.start) ?? .none
    }

    /// The stop time of a running service, following edits made while it records.
    public static func currentEnd(of active: Occurrence, schedule: Schedule, calendar: Calendar) -> Date {
        schedule.occurrences(from: active.start.addingTimeInterval(-86_400), to: active.end.addingTimeInterval(86_400), calendar: calendar)
            .first { $0.id == active.id }?.end ?? active.end
    }

    public static func next(after now: Date, schedule: Schedule, handled: Set<String>, calendar: Calendar) -> Occurrence? {
        schedule.occurrences(from: now, to: now.addingTimeInterval(60 * 86_400), calendar: calendar)
            .first { $0.start > now && !handled.contains($0.id) }
    }
}
