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
    /// The matching service in Planning Center, whichever of the two the times come from.
    public var planned: PlannedService?
    /// The matching event in Church Community Builder, in the same way.
    public var event: PlannedService?
    /// Where the times come from, if not from this app.
    public var timesFrom: PlanSource?
    var service: PlannedService? { timesFrom == .churchCommunityBuilder ? event : planned }
    /// Occurrences that this one takes the place of. If one of them was recorded, this one was too.
    public var replaces: Set<String> = []
    public func isHandled(in handled: Set<String>) -> Bool { handled.contains(id) || !handled.isDisjoint(with: replaces) }
    /// Whether this is the same service with somewhat different times, rather than one that follows it.
    func matches(_ start: Date, _ end: Date) -> Bool { overlap(start, end) >= min(self.end.timeIntervalSince(self.start), end.timeIntervalSince(start)) / 2 }
    func overlap(_ start: Date, _ end: Date) -> Double { min(self.end, end).timeIntervalSince(max(self.start, start)) }
    /// Stays the same when the times are edited, so a finished service is never recorded twice.
    public var id: String { "\(serviceID.uuidString)|\(day.text)" }
}

public struct Schedule: Codable, Equatable, Sendable {
    public var weekly: [WeeklyService]
    public var specials: [SpecialService]
    public var changes: [DateChange]
    /// From Planning Center and Church Community Builder.
    public var planned: [PlannedService]
    /// Whether to record at the times in Planning Center, or only use its sermon details.
    public var recordsPlanned: Bool
    /// The same for Church Community Builder.
    public var recordsEvents: Bool
    public init(weekly: [WeeklyService] = [], specials: [SpecialService] = [], changes: [DateChange] = [],
                planned: [PlannedService] = [], recordsPlanned: Bool = true, recordsEvents: Bool = true) {
        self.weekly = weekly; self.specials = specials; self.changes = changes; self.planned = planned; self.recordsPlanned = recordsPlanned; self.recordsEvents = recordsEvents
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weekly = try c.decode([WeeklyService].self, forKey: .weekly)
        specials = try c.decode([SpecialService].self, forKey: .specials)
        changes = try c.decode([DateChange].self, forKey: .changes)
        // Added in version 1.4. These come back by themselves, so a problem here must not lose the rest.
        planned = (try? c.decodeIfPresent([PlannedService].self, forKey: .planned)) ?? []
        recordsPlanned = (try? c.decodeIfPresent(Bool.self, forKey: .recordsPlanned)) ?? true
        recordsEvents = (try? c.decodeIfPresent(Bool.self, forKey: .recordsEvents)) ?? true
    }

    /// Windows that overlap the given range, in start order.
    ///
    /// When the same service is in more than one place, it appears once. Special services and dates that someone changed
    /// or skipped by hand win over Planning Center, then come Church Community Builder and the usual weekly times.
    public func occurrences(from: Date, to: Date, calendar: Calendar, includeSkipped: Bool = false) -> [Occurrence] {
        var result: [Occurrence] = []
        var fromPlans: [Occurrence] = []
        func add(_ id: UUID, _ name: String, _ day: Day, _ start: TimeOfDay, _ end: TimeOfDay,
                 special: Bool, skipped: Bool, changed: Bool) {
            guard start != end, let s = day.date(at: start, calendar: calendar),
                  var e = day.date(at: end, calendar: calendar) else { return }
            if end < start { // runs past midnight
                guard let next = calendar.date(byAdding: .day, value: 1, to: e) else { return }
                e = next
            }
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
        for p in planned where p.start < p.end {
            var o = Occurrence(serviceID: p.id, day: Day(p.start, calendar: calendar), name: p.name, start: p.start, end: p.end,
                               isSpecial: false, isSkipped: false, isChanged: false, timesFrom: p.source)
            if p.source == .planningCenter { o.planned = p } else { o.event = p }
            switch changes.last(where: { $0.serviceID == p.id && $0.day == o.day })?.kind {
            case .skipped: (o.isSkipped, o.isChanged) = (true, true)
            case .times(let start, let end):
                guard start != end, let s = o.day.date(at: start, calendar: calendar), var e = o.day.date(at: end, calendar: calendar) else { break }
                if end < start { e = calendar.date(byAdding: .day, value: 1, to: e) ?? e }
                (o.start, o.end, o.isChanged) = (s, e, true)
            case nil: break
            }
            fromPlans.append(o)
        }
        combine(&result, with: fromPlans)
        // Only now, because a service in the range can give way to one that starts just after it.
        result.removeAll { $0.end <= from || $0.start >= to || ($0.isSkipped && !includeSkipped) }
        return result.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private func combine(_ result: inout [Occurrence], with plans: [Occurrence]) {
        guard !plans.isEmpty else { return }
        // A service gives way only when at least half of it is covered, so that a short one can't cancel a long one.
        func isCovered(_ o: Occurrence, by others: [Occurrence]) -> Bool {
            others.reduce(0) { $0 + max(0, o.overlap($1.start, $1.end)) } >= o.end.timeIntervalSince(o.start) / 2
        }
        func best(_ o: Occurrence, from source: PlanSource) -> PlannedService? {
            plans.filter { $0.timesFrom == source && o.matches($0.start, $0.end) }.max { o.overlap($0.start, $0.end) < o.overlap($1.start, $1.end) }?.service
        }
        let byHand = result.filter { $0.isSpecial || $0.isChanged }
        let events = recordsEvents ? plans.filter { $0.timesFrom == .churchCommunityBuilder } : []
        var kept = recordsPlanned ? plans.filter { $0.timesFrom == .planningCenter && !isCovered($0, by: byHand + events.filter(\.isChanged)) } : []
        let stronger = byHand + kept
        kept += events.filter { !isCovered($0, by: stronger) }
        let keptIDs = Set(kept.map(\.id)), dropped = plans.filter { !keptIDs.contains($0.id) }

        let replaced = result.filter { !$0.isSpecial && !$0.isChanged && isCovered($0, by: kept) }
        let ids = Set(replaced.map(\.id))
        result.removeAll { ids.contains($0.id) }
        for i in result.indices {
            result[i].replaces = Set(dropped.filter { result[i].matches($0.start, $0.end) }.map(\.id))
            result[i].planned = best(result[i], from: .planningCenter)
            result[i].event = best(result[i], from: .churchCommunityBuilder)
        }
        for i in kept.indices {
            let others = replaced + dropped.filter { $0.timesFrom != kept[i].timesFrom }
            kept[i].replaces = Set(others.filter { kept[i].matches($0.start, $0.end) }.map(\.id))
            if kept[i].timesFrom == .planningCenter { kept[i].event = best(kept[i], from: .churchCommunityBuilder) }
            else { kept[i].planned = best(kept[i], from: .planningCenter) }
        }
        result += kept
    }

    /// Takes over what was just read from Planning Center or Church Community Builder.
    ///
    /// While something records, only sermon details change, so that a recording never stops early or starts twice.
    /// A service that has begun stays even if its plan is gone, or its weekly service would start recording instead.
    public mutating func updatePlanned(_ fetch: PlanFetch, from source: PlanSource = .planningCenter, now: Date, isRecording: Bool) {
        let old = Dictionary(planned.filter { $0.source == source }.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        var new = Dictionary(fetch.services.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for (id, service) in new {
            if fetch.plansWithoutDetails.contains(service.planID), let known = old[id], known.details != SermonDetails() { new[id]!.details = known.details }
        }
        if isRecording {
            for i in planned.indices { if let details = new[planned[i].id]?.details { planned[i].details = details } }
        } else {
            for (id, service) in old where new[id] == nil && service.start <= now { new[id] = service }
            let sorted = (planned.filter { $0.source != source } + new.values).sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
            if sorted != planned { planned = sorted }
        }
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
        planned.removeAll { $0.end < limit }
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
                return open.first { !$0.isHandled(in: handled) }.map(SchedulerAction.adopt) ?? .none
            }
            return now >= currentEnd(of: active, schedule: schedule, calendar: calendar) ? .stop : .none
        }
        // Not worth starting a file for the last few seconds of a window.
        return open.first { !$0.isHandled(in: handled) && $0.end.timeIntervalSince(now) > 15 }.map(SchedulerAction.start) ?? .none
    }

    /// The stop time of a running service, following edits made while it records.
    public static func currentEnd(of active: Occurrence, schedule: Schedule, calendar: Calendar) -> Date {
        schedule.occurrences(from: active.start.addingTimeInterval(-86_400), to: active.end.addingTimeInterval(86_400), calendar: calendar)
            .first { $0.id == active.id }?.end ?? active.end
    }

    public static func next(after now: Date, schedule: Schedule, handled: Set<String>, calendar: Calendar) -> Occurrence? {
        schedule.occurrences(from: now, to: now.addingTimeInterval(60 * 86_400), calendar: calendar)
            .first { $0.start > now && !$0.isHandled(in: handled) }
    }
}
