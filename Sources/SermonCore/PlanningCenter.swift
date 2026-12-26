import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One time of a plan in Planning Center Services, or an event in Church Community Builder, with extra minutes at both ends.
public struct PlannedService: Codable, Hashable, Identifiable, Sendable {
    /// Always the same for the same time there.
    public var id: UUID
    public var planID: String
    public var serviceTypeID: String
    public var name: String
    public var start: Date
    public var end: Date
    public var details: SermonDetails
    /// Where it comes from. Empty for Planning Center, as in version 1.4.
    var calendar: PlanSource?
    public var source: PlanSource { calendar ?? .planningCenter }

    public init(timeID: String, planID: String, serviceTypeID: String, name: String, start: Date, end: Date, details: SermonDetails = .init()) {
        id = Self.uuid(timeID)
        self.planID = planID; self.serviceTypeID = serviceTypeID; self.name = name; self.start = start; self.end = end; self.details = details
    }

    public var plan: PlanLink? { source == .planningCenter ? PlanLink(planID: planID, serviceTypeID: serviceTypeID) : nil }

    private static func uuid(_ text: String) -> UUID {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 // FNV-1a
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        let b = (0..<8).map { UInt8(truncatingIfNeeded: hash >> (56 - 8 * $0)) }
        return UUID(uuid: (0x50, 0x43, 0x4f, 0, 0, 0, 0x40, 0, b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]))
    }
}

/// Which plan a recording belongs to, so that its title can be looked up later.
public struct PlanLink: Codable, Hashable, Sendable {
    public var planID: String
    public var serviceTypeID: String
    public init(planID: String, serviceTypeID: String) { self.planID = planID; self.serviceTypeID = serviceTypeID }
}

public struct PlanningCenterServiceType: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// What to use from Planning Center. The token isn't kept here.
public struct PlanningCenterOptions: Codable, Equatable, Sendable {
    public enum TitleSource: String, Codable, Sendable { case plan, item }

    public var isConnected = false
    public var serviceTypes: [PlanningCenterServiceType] = []
    public var recordsPlannedTimes = true
    public var minutesEarly = 5
    public var minutesLate = 10
    public var fillsDetails = true
    public var titleSource = TitleSource.plan
    /// Lists separated by commas.
    public var sermonItems = "Sermon, Message"
    public var scriptureItems = "Scripture, Scripture Reading, Bible Reading"
    public var speakerPositions = "Speaker, Preacher, Teacher"

    public init() {}

    /// Anything missing keeps its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let found = try? c.decodeIfPresent(T.self, forKey: key) { value = found } }
        read(.isConnected, &isConnected); read(.serviceTypes, &serviceTypes); read(.recordsPlannedTimes, &recordsPlannedTimes)
        read(.minutesEarly, &minutesEarly); read(.minutesLate, &minutesLate); read(.fillsDetails, &fillsDetails); read(.titleSource, &titleSource)
        read(.sermonItems, &sermonItems); read(.scriptureItems, &scriptureItems); read(.speakerPositions, &speakerPositions)
    }

    static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }
}

public enum PlanningCenterError: LocalizedError, PlanReaderError, Equatable {
    case unauthorized, forbidden, notFound, tooManyRequests(retryAfter: Double), server(Int), unreadable
    public var errorDescription: String? {
        switch self {
        case .unauthorized: return "Planning Center didn't accept the Client ID and Secret. Check them, or make a new Personal Access Token."
        case .forbidden: return "The person who made the token isn't allowed to see this in Planning Center Services."
        case .notFound: return "A service type or plan is no longer in Planning Center. Check the service types in Settings."
        case .tooManyRequests: return "Planning Center is busy. SermonRecord will try again shortly."
        case .server(let code): return "Planning Center has a problem (error \(code)). SermonRecord will try again."
        case .unreadable: return "Planning Center sent something SermonRecord doesn't understand."
        }
    }
    public var needsAttention: Bool { [.unauthorized, .forbidden, .notFound].contains(self) }
    public var retryDelay: Double {
        if case .tooManyRequests(let seconds) = self { return max(seconds, 60) }
        return 300
    }
}

/// Reads plans from Planning Center Services. It never changes anything there.
/// API reference: https://api.planningcenteronline.com/docs
public struct PlanningCenterClient: PlanReader {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let base = URL(string: "https://api.planningcenteronline.com/services/v2/")!
    private let authorization: String
    private let send: Send

    public init(clientID: String, secret: String, send: @escaping Send) {
        authorization = "Basic " + Data("\(clientID):\(secret)".utf8).base64EncodedString()
        self.send = send
    }

    // MARK: Requests

    public func choices() async throws -> [PlanningCenterServiceType] { try await serviceTypes() }

    public func serviceTypes() async throws -> [PlanningCenterServiceType] {
        try await all("service_types", ["order": "sequence"]).data
            .filter { $0.attributes.archivedAt == nil && $0.attributes.deletedAt == nil }
            .map { PlanningCenterServiceType(id: $0.id, name: $0.attributes.name ?? "Service") }
    }

    /// The service times from yesterday until six weeks from now. Sermon details are looked up for the coming days only.
    public func services(_ options: PlanningCenterOptions, now: Date) async throws -> PlanFetch {
        let after = now.addingTimeInterval(-86_400), before = now.addingTimeInterval(42 * 86_400), detailsBefore = now.addingTimeInterval(8 * 86_400)
        var fetch = PlanFetch(services: [])
        for type in options.serviceTypes {
            let query = ["filter": "after", "after": Self.format(after), "order": "sort_date", "include": "plan_times"]
            let plans = try await all("service_types/\(type.id)/plans", query, maxPages: 2)
            for plan in plans.data {
                var times = plans.included.filter { $0.type == "PlanTime" && plan.isLinked(to: $0) }
                if times.isEmpty, let date = plan.attributes.sortDate.flatMap(Self.date), date > after, date < before {
                    times = try await all("service_types/\(type.id)/plans/\(plan.id)/plan_times").data
                }
                var services: [PlannedService] = times.compactMap { time in
                    let a = time.attributes
                    guard a.timeType == "service", let start = a.startsAt.flatMap(Self.date), start > after, start < before else { return nil }
                    // A time without an end would otherwise never be recorded.
                    let end = a.endsAt.flatMap(Self.date).flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(90 * 60)
                    let name = a.name?.trimmingCharacters(in: .whitespaces) ?? ""
                    return PlannedService(timeID: time.id, planID: plan.id, serviceTypeID: type.id, name: name.isEmpty ? type.name : name, start: start, end: end)
                }
                guard let first = services.map(\.start).min() else { continue }
                var details = SermonDetails(title: options.titleSource == .plan ? plan.attributes.title ?? "" : "")
                if options.fillsDetails, first < detailsBefore, fetch.detailsError == nil {
                    do { details = try await self.details(plan.id, type.id, title: plan.attributes.title, options) } catch {
                        fetch.detailsError = error
                        fetch.plansWithoutDetails.insert(plan.id)
                    }
                } else { fetch.plansWithoutDetails.insert(plan.id) }
                for index in services.indices { services[index].details = details }
                fetch.services += services
            }
        }
        fetch.services = Self.pad(fetch.services, early: options.minutesEarly, late: options.minutesLate)
        return fetch
    }

    /// The sermon details of one plan, such as that of a finished recording.
    public func details(of link: PlanLink, _ options: PlanningCenterOptions) async throws -> SermonDetails {
        let plan = try await get(Self.url("service_types/\(link.serviceTypeID)/plans/\(link.planID)"))
        return try await details(link.planID, link.serviceTypeID, title: plan.data.first?.attributes.title, options)
    }

    private func details(_ plan: String, _ type: String, title: String?, _ options: PlanningCenterOptions) async throws -> SermonDetails {
        let path = "service_types/\(type)/plans/\(plan)/"
        let items = try await all(path + "items").data.map(\.attributes)
        let people = try await all(path + "team_members", ["filter": "not_declined"]).data.map(\.attributes)
        let planTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let itemTitle = Self.find(PlanningCenterOptions.list(options.sermonItems), in: items)
        let titles = options.titleSource == .plan ? [planTitle, itemTitle] : [itemTitle, planTitle]
        return SermonDetails(title: titles.first { !$0.isEmpty } ?? "",
                             speaker: Self.speaker(PlanningCenterOptions.list(options.speakerPositions), in: people),
                             scripture: Self.find(PlanningCenterOptions.list(options.scriptureItems), in: items))
    }

    // MARK: Making sense of a plan

    /// Finds "Sermon: Title" or "Sermon - Title" in the order of service, or the description of an item called just "Sermon".
    static func find(_ names: [String], in items: [Attributes]) -> String {
        for item in items where item.itemType != "header" {
            let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var found = ""
            if names.contains(title.lowercased()) {
                found = (item.description ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            } else if let mark = [":", " - ", " – ", " — "].compactMap({ title.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }),
                      names.contains(title[..<mark.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()) {
                found = title[mark.upperBound...].trimmingCharacters(in: .whitespaces)
            }
            if !found.isEmpty { return found }
        }
        return ""
    }

    /// Everyone in the first of the positions that has someone in it.
    static func speaker(_ positions: [String], in people: [Attributes]) -> String {
        for position in positions {
            var names: [String] = []
            for person in people where person.teamPositionName?.trimmingCharacters(in: .whitespaces).lowercased() == position {
                guard !(person.status ?? "").hasPrefix("D"), let name = person.name, !name.isEmpty, !names.contains(name) else { continue }
                names.append(name)
            }
            if !names.isEmpty { return names.joined(separator: " and ") }
        }
        return ""
    }

    /// Adds the extra minutes. Where that would make two services overlap, the extra minutes give way.
    static func pad(_ services: [PlannedService], early: Int, late: Int) -> [PlannedService] {
        let planned = services.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        var result = planned
        for i in result.indices {
            result[i].start -= Double(early) * 60
            result[i].end += Double(late) * 60
            if i > 0, planned[i - 1].end <= planned[i].start, result[i - 1].end > result[i].start {
                let meet = max(planned[i - 1].end, result[i].start)
                (result[i - 1].end, result[i].start) = (meet, meet)
            }
        }
        return result
    }

    // MARK: JSON

    struct Attributes: Decodable {
        var title, name, description, itemType, teamPositionName, status, timeType: String?
        var startsAt, endsAt, sortDate, archivedAt, deletedAt: String?
    }

    private struct Resource: Decodable {
        struct Reference: Decodable { var id: String }
        struct Relationship: Decodable {
            var ids: [String] = []
            private enum Keys: String, CodingKey { case data }
            init(from decoder: Decoder) throws {
                guard let c = try? decoder.container(keyedBy: Keys.self) else { return }
                if let many = try? c.decode([Reference].self, forKey: .data) { ids = many.map(\.id) }
                else if let one = try? c.decode(Reference.self, forKey: .data) { ids = [one.id] }
            }
        }
        var type, id: String
        var attributes: Attributes
        var relationships: [String: Relationship]?

        func isLinked(to time: Resource) -> Bool {
            relationships?["plan_times"]?.ids.contains(time.id) == true || time.relationships?["plan"]?.ids == [id]
        }
    }

    private struct Document: Decodable {
        struct Links: Decodable { var next: String? }
        var data: [Resource]
        var included: [Resource]
        var next: String?
        private enum Keys: String, CodingKey { case data, included, links }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            // One thing or a list of them.
            if let one = try? c.decode(Resource.self, forKey: .data) { data = [one] } else { data = try c.decode([Resource].self, forKey: .data) }
            included = try c.decodeIfPresent([Resource].self, forKey: .included) ?? []
            next = (try? c.decode(Links.self, forKey: .links))?.next
        }
    }

    // MARK: HTTP

    private static func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return parts.url!
    }

    private func all(_ path: String, _ query: [String: String] = [:], maxPages: Int = 5) async throws -> Document {
        var document = try await get(Self.url(path, query.merging(["per_page": "100"]) { $1 }))
        for _ in 1..<maxPages {
            // Never send the token to another address.
            guard let next = document.next.flatMap(URL.init(string:)), next.scheme == "https", next.host == Self.base.host else { break }
            let page = try await get(next)
            document.data += page.data
            document.included += page.included
            document.next = page.next
        }
        return document
    }

    private func get(_ url: URL) async throws -> Document {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("SermonRecord", forHTTPHeaderField: "User-Agent")
        request.setValue("2018-11-01", forHTTPHeaderField: "X-PCO-API-Version")
        let (data, response) = try await send(request)
        switch response.statusCode {
        case 200..<300: break
        case 401: throw PlanningCenterError.unauthorized
        case 403: throw PlanningCenterError.forbidden
        case 404: throw PlanningCenterError.notFound
        case 429: throw PlanningCenterError.tooManyRequests(retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 20)
        default: throw PlanningCenterError.server(response.statusCode)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(Document.self, from: data) } catch { throw PlanningCenterError.unreadable }
    }

    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    private static func format(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
