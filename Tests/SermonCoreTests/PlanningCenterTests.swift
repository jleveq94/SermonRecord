import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SermonCore

final class PlanningCenterTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
    // 2026-12-27 is a Sunday.
    lazy var weekly = WeeklyService(name: "Sunday", weekday: 1, start: TimeOfDay(9), end: TimeOfDay(10, 30))
    func at(_ h: Int, _ min: Int = 0, day: Int = 27) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: min))! }
    func plan(_ id: String, _ start: Date, _ end: Date, title: String = "Hope") -> PlannedService {
        PlannedService(timeID: id, planID: "p" + id, serviceTypeID: "t", name: "Plan " + id, start: start, end: end, details: .init(title: title))
    }
    func day(_ s: Schedule, skipped: Bool = true) -> [Occurrence] { s.occurrences(from: at(0), to: at(23), calendar: cal, includeSkipped: skipped) }
    func decide(_ now: Date, _ s: Schedule, recording: Bool = false, active: Occurrence? = nil, handled: Set<String> = []) -> SchedulerAction {
        Scheduler.decide(now: now, schedule: s, isRecording: recording, active: active, handled: handled, calendar: cal)
    }

    // MARK: Schedule

    func testPlanReplacesWeeklyTimesOnThatDateOnly() {
        let s = Schedule(weekly: [weekly], planned: [plan("1", at(9, 15), at(10, 45))])
        XCTAssertEqual(day(s).map(\.name), ["Plan 1"])
        XCTAssertEqual(decide(at(9, 5), s), .none, "the weekly service gives way before the plan starts too")
        guard case .start(let o) = decide(at(9, 15), s) else { return XCTFail() }
        XCTAssertEqual(decide(at(10, 30), s, recording: true, active: o), .none)
        XCTAssertEqual(decide(at(10, 45), s, recording: true, active: o), .stop)
        let next = s.occurrences(from: at(0, day: 28), to: at(0, day: 28).addingTimeInterval(8 * 86_400), calendar: cal)
        XCTAssertEqual(next.map(\.name), ["Sunday"])
    }

    func testServiceMissingFromThePlanIsStillRecorded() {
        let second = WeeklyService(name: "Second", weekday: 1, start: TimeOfDay(10, 30), end: TimeOfDay(12))
        XCTAssertEqual(day(Schedule(weekly: [weekly, second], planned: [plan("1", at(8, 55), at(10, 40))])).map(\.name), ["Plan 1", "Second"])
    }

    func testChangesByHandWin() {
        var s = Schedule(weekly: [weekly])
        s.setChange(.skipped, for: day(s)[0])
        s.planned = [plan("1", at(9), at(10, 30))]
        XCTAssertTrue(day(s, skipped: false).isEmpty)
        let special = SpecialService(name: "Special", day: Day(2026, 12, 27), start: TimeOfDay(18), end: TimeOfDay(19))
        s = Schedule(specials: [special], planned: [plan("1", at(18, 10), at(19, 10))])
        XCTAssertEqual(day(s).map(\.name), ["Special"])
        XCTAssertEqual(day(s)[0].planned?.details.title, "Hope", "it still gets the sermon title")
    }

    func testShortServicesDontCancelLongOnes() {
        let prayer = SpecialService(name: "Prayer", day: Day(2026, 12, 27), start: TimeOfDay(8, 30), end: TimeOfDay(9))
        let s = Schedule(specials: [prayer], planned: [plan("1", at(8, 40), at(10, 30))])
        XCTAssertEqual(day(s).map(\.name), ["Prayer", "Plan 1"])
        guard case .start(let o) = decide(at(9), s, handled: [day(s)[0].id]) else { return XCTFail("the plan must still record after the prayer") }
        XCTAssertEqual(o.name, "Plan 1")
        // One weekly service around two planned ones gives way to both, but not to the first alone.
        let morning = WeeklyService(name: "Morning", weekday: 1, start: TimeOfDay(9), end: TimeOfDay(12))
        let first = plan("1", at(9), at(10, 15)), second = plan("2", at(10, 45), at(12))
        XCTAssertEqual(day(Schedule(weekly: [morning], planned: [first, second])).map(\.name), ["Plan 1", "Plan 2"])
        XCTAssertEqual(day(Schedule(weekly: [morning], planned: [first])).count, 2)
    }

    func testSkippingAndChangingAPlannedService() {
        var s = Schedule(weekly: [weekly], planned: [plan("1", at(9), at(10, 30))])
        s.setChange(.skipped, for: day(s)[0])
        XCTAssertTrue(day(s, skipped: false).isEmpty, "the weekly service must not come back")
        s.setChange(.times(start: TimeOfDay(9), end: TimeOfDay(11)), for: day(s)[0])
        XCTAssertEqual(day(s).map(\.end), [at(11)])
        s.setChange(nil, for: day(s)[0])
        XCTAssertEqual(day(s).map(\.end), [at(10, 30)])
    }

    func testDetailsOnlyKeepsWeeklyTimes() {
        let s = Schedule(weekly: [weekly], planned: [plan("1", at(9, 15), at(10, 45))], recordsPlanned: false)
        XCTAssertEqual(day(s).map(\.start), [at(9)])
        XCTAssertEqual(day(s)[0].planned?.details.title, "Hope")
    }

    func testNeverRecordsTheSameServiceTwice() {
        // Recorded and stopped by hand as a weekly service, before the plan was read.
        var s = Schedule(weekly: [weekly])
        let first = day(s)[0]
        s.updatePlanned(.init(services: [plan("1", at(9), at(11))]), now: at(10), isRecording: false)
        XCTAssertEqual(decide(at(10), s, handled: [first.id]), .none)
        // Recorded as planned, and then the plan disappears or Planning Center is disconnected.
        let planned = day(s)[0]
        s.updatePlanned(.init(services: []), now: at(10), isRecording: false)
        XCTAssertEqual(decide(at(10), s, handled: [planned.id]), .none)
        s.recordsPlanned = false
        XCTAssertEqual(decide(at(10), s, handled: [planned.id]), .none)
    }

    func testUpdatesWhileRecordingOnlyChangeDetails() {
        var s = Schedule(planned: [plan("1", at(9), at(10, 30))])
        s.updatePlanned(.init(services: [plan("1", at(9), at(9, 30), title: "Joy"), plan("2", at(9, 10), at(10))]), now: at(9, 40), isRecording: true)
        XCTAssertEqual(s.planned, [plan("1", at(9), at(10, 30), title: "Joy")])
        s.updatePlanned(.init(services: [plan("3", at(12), at(13), title: "")], plansWithoutDetails: ["p1"]), now: at(8), isRecording: false)
        XCTAssertEqual(s.planned.map(\.planID), ["p3"], "a service that hasn't begun goes away with its plan")
        s.planned[0].details.title = "Known"
        s.updatePlanned(.init(services: [plan("3", at(12), at(13), title: "")], plansWithoutDetails: ["p3"]), now: at(8), isRecording: false)
        XCTAssertEqual(s.planned[0].details.title, "Known", "details that couldn't be read again are kept")
    }

    func testScheduleFromAnOlderVersion() throws {
        let s = try JSONDecoder().decode(Schedule.self, from: Data(#"{"weekly":[],"specials":[],"changes":[]}"#.utf8))
        XCTAssertEqual(s, Schedule())
        let full = Schedule(weekly: [weekly], planned: [plan("1", at(9), at(10))], recordsPlanned: false)
        XCTAssertEqual(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(full)), full)
        XCTAssertEqual(try JSONDecoder().decode(PlanningCenterOptions.self, from: Data(#"{"minutesLate":3}"#.utf8)).minutesEarly, 5)
    }

    func testFillKeepsWhatPeopleTyped() {
        var draft = SermonDetails(speaker: "Typed"), filled = SermonDetails()
        draft.fill(from: .init(title: "A", speaker: "B", scripture: "C"), filled: &filled)
        XCTAssertEqual(draft, .init(title: "A", speaker: "Typed", scripture: "C"))
        draft.title = "" // cleared by hand
        draft.fill(from: .init(title: "A2", speaker: "B", scripture: "C2"), filled: &filled)
        XCTAssertEqual(draft, .init(title: "", speaker: "Typed", scripture: "C2"))
    }

    func testExtraMinutesGiveWay() {
        let list = PlanningCenterClient.pad([plan("2", at(10, 30), at(11, 30)), plan("1", at(9), at(10, 20))], early: 5, late: 10)
        XCTAssertEqual(list.map(\.start), [at(8, 55), at(10, 25)])
        XCTAssertEqual(list.map(\.end), [at(10, 25), at(11, 40)])
        let tight = PlanningCenterClient.pad([plan("1", at(9), at(10)), plan("2", at(10), at(11))], early: 5, late: 10)
        XCTAssertEqual(tight[0].end, at(10)); XCTAssertEqual(tight[1].start, at(10))
    }

    // MARK: Reading from Planning Center

    private final class Server: @unchecked Sendable {
        var replies: [String: String] = [:]
        var status: [String: Int] = [:]
        var requests: [URLRequest] = []
        func client() -> PlanningCenterClient {
            PlanningCenterClient(clientID: "id", secret: "secret") { [self] request in
                requests.append(request)
                let url = request.url!, key = url.path.replacingOccurrences(of: "/services/v2/", with: "") + (url.query?.contains("offset=") == true ? "+" : "")
                let code = status[key] ?? (replies[key] == nil ? 404 : 200)
                return (Data((replies[key] ?? "{}").utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Retry-After": "7"])!)
            }
        }
    }

    private func example() -> Server {
        let server = Server()
        server.replies["service_types"] = #"{"links":{"next":"https://api.planningcenteronline.com/services/v2/service_types?offset=1"},"data":[{"type":"ServiceType","id":"7","attributes":{"name":"Weekend","archived_at":null}}]}"#
        server.replies["service_types+"] = #"{"links":{"next":"https://example.com/services/v2/service_types?offset=2"},"data":[{"type":"ServiceType","id":"8","attributes":{"name":"Old","archived_at":"2020-01-01T00:00:00Z"}},{"type":"ServiceType","id":"9","attributes":{"name":"Youth"}}]}"#
        server.replies["service_types/7/plans"] = #"""
        {"data":[{"type":"Plan","id":"1","attributes":{"title":"Hope","sort_date":"2026-12-27T14:00:00Z"},"relationships":{"series":{"data":null},"plan_times":{"data":[{"type":"PlanTime","id":"10"},{"type":"PlanTime","id":"11"},{"type":"PlanTime","id":"12"}]}}},
                 {"type":"Plan","id":"2","attributes":{"title":null,"sort_date":"2027-01-10T14:00:00Z"},"relationships":{}}],
         "included":[{"type":"PlanTime","id":"10","attributes":{"name":"","time_type":"rehearsal","starts_at":"2026-12-27T12:00:00Z","ends_at":"2026-12-27T13:00:00Z"}},
                     {"type":"PlanTime","id":"11","attributes":{"name":null,"time_type":"service","starts_at":"2026-12-27T14:00:00Z","ends_at":"2026-12-27T15:15:00Z"}},
                     {"type":"PlanTime","id":"12","attributes":{"name":"Late","time_type":"service","starts_at":"2026-12-27T11:00:00-05:00","ends_at":null}}]}
        """#
        server.replies["service_types/7/plans/2/plan_times"] = #"{"data":[{"type":"PlanTime","id":"20","attributes":{"time_type":"service","starts_at":"2027-01-10T14:00:00Z","ends_at":"2027-01-10T15:00:00Z"}}]}"#
        server.replies["service_types/7/plans/1"] = #"{"data":{"type":"Plan","id":"1","attributes":{"title":"Hope"}}}"#
        server.replies["service_types/7/plans/1/items"] = #"""
        {"data":[{"type":"Item","id":"1","attributes":{"title":"Message","item_type":"header"}},
                 {"type":"Item","id":"2","attributes":{"title":"Scripture Reading: John 3:16","item_type":"item"}},
                 {"type":"Item","id":"3","attributes":{"title":"Message","item_type":"item","description":"\n A Living Hope \nNotes"}}]}
        """#
        server.replies["service_types/7/plans/1/team_members"] = #"""
        {"data":[{"type":"PlanPerson","id":"1","attributes":{"name":"Alex","team_position_name":"Camera","status":"C"}},
                 {"type":"PlanPerson","id":"2","attributes":{"name":"Sam","team_position_name":"Speaker","status":"D"}},
                 {"type":"PlanPerson","id":"3","attributes":{"name":"Pat Lee","team_position_name":"Preacher","status":"U"}}]}
        """#
        return server
    }

    private var options: PlanningCenterOptions {
        var o = PlanningCenterOptions()
        o.serviceTypes = [.init(id: "7", name: "Weekend")]
        return o
    }

    func testServiceTypes() async throws {
        let server = example()
        let types = try await server.client().serviceTypes()
        XCTAssertEqual(types.map(\.name), ["Weekend", "Youth"])
        XCTAssertEqual(server.requests.count, 2, "the token is never sent to another address")
        XCTAssertEqual(server.requests[0].value(forHTTPHeaderField: "Authorization"), "Basic aWQ6c2VjcmV0")
    }

    func testServices() async throws {
        let server = example()
        let fetch = try await server.client().services(options, now: at(12, day: 25))
        XCTAssertNil(fetch.detailsError)
        XCTAssertEqual(fetch.services.map(\.name), ["Weekend", "Late", "Weekend"])
        XCTAssertEqual(fetch.services[0].start, at(8, 55)); XCTAssertEqual(fetch.services[0].end, at(10, 25))
        XCTAssertEqual(fetch.services[1].start, at(10, 55)); XCTAssertEqual(fetch.services[1].end, at(12, 40))
        XCTAssertEqual(fetch.services[0].details, .init(title: "Hope", speaker: "Pat Lee", scripture: "John 3:16"))
        XCTAssertEqual(fetch.plansWithoutDetails, ["2"])
        var fromItem = options
        fromItem.titleSource = .item
        let details = try await server.client().details(of: .init(planID: "1", serviceTypeID: "7"), fromItem)
        XCTAssertEqual(details.title, "A Living Hope")
    }

    func testProblems() async throws {
        let server = example()
        server.status["service_types/7/plans/1/team_members"] = 403
        let fetch = try await server.client().services(options, now: at(12, day: 25))
        XCTAssertEqual(fetch.services.count, 3, "times still arrive when the details can't be read")
        XCTAssertEqual(fetch.detailsError as? PlanningCenterError, .forbidden)
        for (code, expected) in [(401, PlanningCenterError.unauthorized), (429, .tooManyRequests(retryAfter: 7)), (503, .server(503)), (200, .unreadable)] {
            server.status["service_types"] = code
            if code == 200 { server.replies["service_types"] = "<html>" }
            do { _ = try await server.client().serviceTypes(); XCTFail() } catch { XCTAssertEqual(error as? PlanningCenterError, expected) }
        }
    }
}
