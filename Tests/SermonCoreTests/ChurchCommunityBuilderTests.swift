import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SermonCore

final class ChurchCommunityBuilderTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
    // 2026-12-27 is a Sunday.
    lazy var weekly = WeeklyService(name: "Sunday", weekday: 1, start: TimeOfDay(9), end: TimeOfDay(10, 30))
    func at(_ h: Int, _ min: Int = 0, day: Int = 27) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: min))! }
    func plan(_ id: String, _ start: Date, _ end: Date, title: String = "Hope") -> PlannedService {
        PlannedService(timeID: id, planID: "p" + id, serviceTypeID: "t", name: "Plan " + id, start: start, end: end, details: .init(title: title))
    }
    func event(_ id: String, _ start: Date, _ end: Date, title: String = "Joy") -> PlannedService {
        var s = PlannedService(timeID: "ccb|" + id, planID: id, serviceTypeID: "", name: "Event " + id, start: start, end: end, details: .init(title: title))
        s.calendar = .churchCommunityBuilder
        return s
    }
    func day(_ s: Schedule, skipped: Bool = true) -> [Occurrence] { s.occurrences(from: at(0), to: at(23), calendar: cal, includeSkipped: skipped) }
    func decide(_ now: Date, _ s: Schedule, handled: Set<String> = []) -> SchedulerAction {
        Scheduler.decide(now: now, schedule: s, isRecording: false, active: nil, handled: handled, calendar: cal)
    }

    // MARK: Schedule

    func testOrderOfPrecedence() {
        let special = SpecialService(name: "Special", day: Day(2026, 12, 27), start: TimeOfDay(9), end: TimeOfDay(10, 30))
        let both = [plan("1", at(9), at(10, 30)), event("1", at(9, 5), at(10, 20))]
        XCTAssertEqual(day(Schedule(weekly: [weekly], planned: [both[1]])).map(\.name), ["Event 1"], "the event replaces the weekly times")
        let s = Schedule(weekly: [weekly], planned: both)
        XCTAssertEqual(day(s).map(\.name), ["Plan 1"], "Planning Center comes first")
        XCTAssertEqual(day(s)[0].event?.details.title, "Joy", "the event can still add details")
        XCTAssertEqual(day(Schedule(specials: [special], planned: both)).map(\.name), ["Special"])
        XCTAssertEqual(day(Schedule(weekly: [weekly], planned: both, recordsPlanned: false)).map(\.name), ["Event 1"])
        XCTAssertEqual(day(Schedule(weekly: [weekly], planned: both, recordsPlanned: false))[0].planned?.details.title, "Hope")
        XCTAssertEqual(day(Schedule(weekly: [weekly], planned: both, recordsPlanned: false, recordsEvents: false)).map(\.name), ["Sunday"])
        XCTAssertEqual(day(Schedule(planned: [both[0], event("2", at(11), at(12))])).map(\.name), ["Plan 1", "Event 2"])
    }

    func testSkippedEventStaysSkippedWhenAPlanAppears() {
        var s = Schedule(weekly: [weekly], planned: [event("1", at(9), at(10, 30))])
        s.setChange(.skipped, for: day(s)[0])
        XCTAssertTrue(day(s, skipped: false).isEmpty, "the weekly service must not come back")
        s.updatePlanned(.init(services: [plan("1", at(9), at(10, 30))]), now: at(8), isRecording: false)
        XCTAssertTrue(day(s, skipped: false).isEmpty)
    }

    func testNeverRecordsTheSameServiceTwice() {
        var s = Schedule(weekly: [weekly], planned: [event("1", at(9), at(11))])
        let recorded = day(s)[0].id
        s.updatePlanned(.init(services: [plan("1", at(9), at(11))]), now: at(10), isRecording: false)
        XCTAssertEqual(day(s).map(\.name), ["Plan 1"])
        XCTAssertEqual(decide(at(10), s, handled: [recorded]), .none, "recorded as an event before the plan was read")
        s.recordsPlanned = false
        XCTAssertEqual(decide(at(10), s, handled: [day(Schedule(planned: s.planned))[0].id]), .none, "recorded as a plan")
        s.updatePlanned(.init(services: []), from: .churchCommunityBuilder, now: at(10), isRecording: false)
        s.recordsEvents = false
        XCTAssertEqual(decide(at(10), s, handled: [recorded]), .none, "disconnected afterwards")
    }

    func testEachSourceOnlyUpdatesItsOwn() {
        var s = Schedule(planned: [plan("1", at(9), at(10)), event("1", at(12), at(13))])
        s.updatePlanned(.init(services: [event("2", at(14), at(15))]), from: .churchCommunityBuilder, now: at(8), isRecording: false)
        XCTAssertEqual(s.planned.map(\.name), ["Plan 1", "Event 2"])
        s.updatePlanned(.init(services: []), now: at(8), isRecording: false)
        XCTAssertEqual(s.planned.map(\.name), ["Event 2"])
        XCTAssertNil(s.planned[0].plan, "there is no plan to look up later")
    }

    func testSettingsAndSchedulesAreKept() throws {
        let s = Schedule(weekly: [weekly], planned: [event("1", at(9), at(10))], recordsEvents: false)
        XCTAssertEqual(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(s)), s)
        // As saved by version 1.4.
        let old = #"{"weekly":[],"specials":[],"changes":[],"recordsPlanned":true,"planned":[{"id":"50434F00-0000-4000-0000-000000000001","planID":"1","serviceTypeID":"7","name":"Weekend","start":0,"end":60,"details":{"title":"Hope","speaker":"","scripture":""}}]}"#
        let decoded = try JSONDecoder().decode(Schedule.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.planned.map(\.source), [.planningCenter])
        XCTAssertTrue(decoded.recordsEvents)
        XCTAssertEqual(try JSONDecoder().decode(ChurchCommunityBuilderOptions.self, from: Data(#"{"minutesLate":3}"#.utf8)).minutesEarly, 5)
    }

    // MARK: Reading the calendar

    private final class Server: @unchecked Sendable {
        var body = "", status = 200
        var requests: [URLRequest] = []
        func client(_ address: String = "https://GraceChurch.ccbchurch.com/goto") -> ChurchCommunityBuilderClient {
            .init(account: ChurchCommunityBuilderClient.account(address: address, username: "api|user"), password: "secret", timeZone: TimeZone(identifier: "America/New_York")!) { [self] request in
                requests.append(request)
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "90"])!)
            }
        }
        func items(_ items: String) { body = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<ccb_api><request/><response><service>public_calendar_listing</service><items count=\"1\">\(items)</items></response></ccb_api>" }
        func error(_ number: Int, _ text: String = "Text") { body = "<ccb_api><response><errors><error number=\"\(number)\" type=\"x\">\(text)</error></errors></response></ccb_api>" }
    }

    private func item(_ id: String, _ name: String, _ date: String, _ start: String, _ end: String, _ description: String = "") -> String {
        "<item><date>\(date)</date><event_name ccb_id=\"\(id)\">\(name)</event_name><event_description>\(description)</event_description><start_time>\(start)</start_time><end_time>\(end)</end_time><location>Hall</location><group_name ccb_id=\"3\">Staff</group_name></item>"
    }

    private func example() -> Server {
        let server = Server()
        server.items(item("5", "Prayer &amp; Praise", "2026-12-26", "22:00:00", "00:30:00")
            + item("7", "Worship Service", "2027-01-03", "09:00:00", "10:15:00", "Join us &nbsp; for coffee & cake")
            + item("7", "Worship Service", "2026-12-27", "11:00:00", "11:00:00")
            + item("7", "Worship Service", "2026-12-27", "09:00:00", "10:15:00", "&lt;p&gt;Everyone is welcome&lt;/p&gt;&lt;b&gt;Sermon:&lt;/b&gt; Hope &amp;amp; Joy&lt;br /&gt;Speaker - Pat Lee&lt;br&gt;Scripture: John 3:16"))
        return server
    }

    private var options: ChurchCommunityBuilderOptions {
        var o = ChurchCommunityBuilderOptions()
        o.events = [" worship service"]
        return o
    }

    func testServices() async throws {
        let server = example()
        let fetch = try await server.client().services(options, now: at(8))
        XCTAssertEqual(fetch.services.map(\.start), [at(8, 55), at(10, 55), at(8, 55).addingTimeInterval(7 * 86_400)])
        XCTAssertEqual(fetch.services.map(\.end), [at(10, 25), at(12, 40), at(10, 25).addingTimeInterval(7 * 86_400)])
        XCTAssertEqual(fetch.services[0].details, .init(title: "Hope & Joy", speaker: "Pat Lee", scripture: "John 3:16"))
        XCTAssertEqual(fetch.services[1].details, .init())
        XCTAssertEqual(Set(fetch.services.map(\.id)).count, 3)
        let url = try XCTUnwrap(server.requests[0].url)
        XCTAssertEqual(url.absoluteString, "https://gracechurch.ccbchurch.com/api.php?srv=public_calendar_listing&date_end=2027-02-07&date_start=2026-12-26")
        XCTAssertEqual(server.requests[0].value(forHTTPHeaderField: "Authorization"), "Basic " + Data("api|user:secret".utf8).base64EncodedString())
        // The same service at another time is still the same one.
        let ids = fetch.services.map(\.id)
        server.items(item("7", "Worship Service", "2026-12-27", "09:30:00", "10:45:00"))
        let moved = try await server.client().services(options, now: at(8))
        XCTAssertEqual(moved.services.map(\.id), [ids[0]])
    }

    func testTitles() async throws {
        var o = options
        o.titleFallback = .name
        var services = try await example().client().services(o, now: at(8)).services
        XCTAssertEqual(services.map(\.details.title), ["Hope & Joy", "Worship Service", "Worship Service"])
        o.titleFallback = .description
        services = try await example().client().services(o, now: at(8)).services
        XCTAssertEqual(services.map(\.details.title), ["Hope & Joy", "", "Join us for coffee & cake"])
        o.fillsDetails = false
        services = try await example().client().services(o, now: at(8)).services
        XCTAssertEqual(services[0].details, .init())
    }

    func testChoices() async throws {
        let choices = try await example().client().choices(now: at(0, 15))
        XCTAssertEqual(choices.map(\.name), ["Prayer & Praise", "Worship Service"])
        XCTAssertEqual(choices.map(\.next), [at(22, day: 26), at(9)], "one that ends after midnight is still on")
        var o = ChurchCommunityBuilderOptions()
        XCTAssertFalse(o.uses("Worship Service"))
        o.setUses("Worship Service", true); o.setUses("worship service ", true)
        XCTAssertEqual(o.events.count, 1)
        o.setUses("WORSHIP SERVICE", false)
        XCTAssertTrue(o.events.isEmpty)
    }

    func testAddresses() {
        for good in ["grace-church1", "Grace-Church1.ccbchurch.com", " https://grace-church1.ccbchurch.com/index.php?a=b "] {
            XCTAssertEqual(ChurchCommunityBuilderClient.church(good), "grace-church1")
        }
        for bad in ["", "-a", "example.com", "http://a.ccbchurch.com", "a.ccbchurch.com.example.com", "a@b", "a:b", "a?b", ".ccbchurch.com", "a b", "église"] {
            XCTAssertNil(ChurchCommunityBuilderClient.church(bad), bad)
        }
    }

    func testProblems() async throws {
        let server = Server()
        func problem(_ address: String = "grace") async -> ChurchCommunityBuilderError? {
            do { _ = try await server.client(address).choices(); return nil } catch { return error as? ChurchCommunityBuilderError }
        }
        for (number, expected) in [(2, ChurchCommunityBuilderError.unauthorized), (5, .dailyLimit), (110, .forbidden), (99, .failed("Text"))] {
            server.error(number)
            for status in [200, 401] { server.status = status; let found = await problem(); XCTAssertEqual(found, expected) }
        }
        server.body = "<html><p>Not found"
        for (status, expected) in [(200, ChurchCommunityBuilderError.unreadable), (302, .wrongAddress), (401, .unauthorized), (429, .tooManyRequests(retryAfter: 90)), (500, .server(500))] {
            server.status = status
            let found = await problem(); XCTAssertEqual(found, expected)
        }
        let count = server.requests.count
        let bad = await problem("example.com")
        XCTAssertEqual(bad, .badAddress)
        XCTAssertEqual(server.requests.count, count, "nothing is sent to another address")
        server.status = 200; server.items("")
        let none = try await server.client().choices()
        XCTAssertTrue(none.isEmpty)
    }
}
