import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

/// What to use from Church Community Builder. The church address and API user aren't kept here.
public struct ChurchCommunityBuilderOptions: Codable, Equatable, Sendable {
    /// Used as the title when the description has no line for it.
    public enum TitleFallback: String, Codable, Sendable { case none, name, description }

    public var isConnected = false
    /// Names of the events to use.
    public var events: [String] = []
    public var recordsEventTimes = true
    public var minutesEarly = 5
    public var minutesLate = 10
    public var fillsDetails = true
    public var titleFallback = TitleFallback.none
    /// Lists separated by commas.
    public var sermonLabels = "Sermon, Message, Title"
    public var scriptureLabels = "Scripture, Scripture Reading, Bible Reading"
    public var speakerLabels = "Speaker, Preacher, Teacher"

    public init() {}

    /// Anything missing keeps its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let found = try? c.decodeIfPresent(T.self, forKey: key) { value = found } }
        read(.isConnected, &isConnected); read(.events, &events); read(.recordsEventTimes, &recordsEventTimes)
        read(.minutesEarly, &minutesEarly); read(.minutesLate, &minutesLate); read(.fillsDetails, &fillsDetails); read(.titleFallback, &titleFallback)
        read(.sermonLabels, &sermonLabels); read(.scriptureLabels, &scriptureLabels); read(.speakerLabels, &speakerLabels)
    }

    /// Events are chosen by name, because a church may add each week's service as a new event.
    public func uses(_ name: String) -> Bool { events.contains { ChurchEvent.key($0) == ChurchEvent.key(name) } }
    public mutating func setUses(_ name: String, _ isUsed: Bool) {
        events.removeAll { ChurchEvent.key($0) == ChurchEvent.key(name) }
        if isUsed { events.append(name) }
    }
}

/// An event people can choose in Settings, however often it takes place.
public struct ChurchEvent: Hashable, Identifiable, Sendable {
    public var name: String
    /// The first time it takes place in the coming weeks.
    public var next: Date?
    public init(name: String, next: Date? = nil) { self.name = name; self.next = next }
    public var id: String { Self.key(name) }
    static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

public enum ChurchCommunityBuilderError: LocalizedError, PlanReaderError, Equatable {
    case badAddress, wrongAddress, unauthorized, forbidden, dailyLimit, tooManyRequests(retryAfter: Double), server(Int), failed(String), unreadable
    public var errorDescription: String? {
        switch self {
        case .badAddress: return "Enter your church address, such as yourchurch.ccbchurch.com."
        case .wrongAddress: return "Church Community Builder wasn't found at this address. Check the church address."
        case .unauthorized: return "Church Community Builder didn't accept the API username and password. This is an API user, not the login you use yourself."
        case .forbidden: return "The API user isn't allowed to read the calendar. In Church Community Builder, tick public_calendar_listing for that user, under Services."
        case .dailyLimit: return "Church Community Builder's limit of requests has been reached. SermonRecord will try again later."
        case .tooManyRequests: return "Church Community Builder is busy. SermonRecord will try again shortly."
        case .server(let code): return "Church Community Builder has a problem (error \(code)). SermonRecord will try again."
        case .failed(let text): return "Church Community Builder reported a problem: \(text)"
        case .unreadable: return "Church Community Builder sent something SermonRecord doesn't understand. Check the church address."
        }
    }
    public var needsAttention: Bool { [.badAddress, .wrongAddress, .unauthorized, .forbidden].contains(self) }
    public var retryDelay: Double {
        switch self {
        case .tooManyRequests(let seconds): return max(seconds, 60)
        case .dailyLimit: return 3600
        default: return 300
        }
    }
}

/// Reads the public calendar of Church Community Builder (Pushpay ChMS). It never changes anything there.
/// API reference: https://docs.pushpay.io/chms-v1
public struct ChurchCommunityBuilderClient: PlanReader {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let church: String?
    private let authorization: String
    private let calendar: Calendar
    private let send: Send

    /// - Parameter account: from `account(address:username:)`.
    /// - Parameter timeZone: the API gives the church's local time without saying which time zone that is.
    public init(account: String, password: String, timeZone: TimeZone = .autoupdatingCurrent, send: @escaping Send) {
        let parts = account.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        church = Self.church(parts[0])
        authorization = "Basic " + Data("\(parts.count > 1 ? parts[1] : ""):\(password)".utf8).base64EncodedString()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
        self.send = send
    }

    /// The church and API user in one text, to keep with the password in the keychain.
    public static func account(address: String, username: String) -> String { "\(church(address) ?? "")|\(username)" }

    /// Accepts "yourchurch", "yourchurch.ccbchurch.com" or a pasted web address. The login is only ever sent to ccbchurch.com.
    static func church(_ address: String) -> String? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("https://") { text.removeFirst(8) }
        let host = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let name = host.hasSuffix(".ccbchurch.com") ? String(host.dropLast(14)) : String(host)
        guard !name.isEmpty, !name.hasPrefix("-"), name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { return nil }
        return name
    }

    // MARK: Requests

    public func choices() async throws -> [ChurchEvent] { try await choices(now: Date()) }

    func choices(now: Date) async throws -> [ChurchEvent] {
        var found: [String: ChurchEvent] = [:]
        for event in try await events(now) where event.end > now && found[ChurchEvent.key(event.name)] == nil {
            found[ChurchEvent.key(event.name)] = ChurchEvent(name: event.name, next: event.start)
        }
        return found.values.sorted { $0.id < $1.id }
    }

    /// The chosen events from yesterday until six weeks from now.
    public func services(_ options: ChurchCommunityBuilderOptions, now: Date) async throws -> PlanFetch {
        var seen: [String: Int] = [:]
        let services: [PlannedService] = try await events(now).filter { options.uses($0.name) }.map { event in
            // Stays the same when the time changes. An event can take place more than once a day.
            let key = "ccb|\(event.id)|\(event.date)"
            seen[key, default: 0] += 1
            var service = PlannedService(timeID: seen[key] == 1 ? key : "\(key)|\(seen[key]!)", planID: event.id, serviceTypeID: "", name: event.name,
                                         start: event.start, end: event.end, details: options.fillsDetails ? Self.details(event, options) : .init())
            service.calendar = .churchCommunityBuilder
            return service
        }
        return PlanFetch(services: PlanningCenterClient.pad(services, early: options.minutesEarly, late: options.minutesLate))
    }

    // MARK: Making sense of the calendar

    struct Event: Equatable {
        var id, date, name, description: String
        var start, end: Date
    }

    private func events(_ now: Date) async throws -> [Event] {
        let items = try await get("public_calendar_listing", ["date_start": day(now, -1), "date_end": day(now, 42)])
        return items.compactMap { item in
            let name = Self.plainText(item["event_name"] ?? "").replacingOccurrences(of: "\n", with: " ")
            let date = Self.plainText(item["date"] ?? "")
            guard !name.isEmpty, let start = time(date, item["start_time"]) else { return nil }
            var end = time(date, item["end_time"]) ?? start
            if end < start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end } // ends after midnight
            // An event without an end would otherwise never be recorded.
            if end <= start { end = start.addingTimeInterval(90 * 60) }
            let id = item["event_name.ccb_id"] ?? ""
            return Event(id: id.isEmpty ? ChurchEvent.key(name) : id, date: date, name: name, description: Self.plainText(item["event_description"] ?? ""), start: start, end: end)
        }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// Uses lines of the description such as "Speaker: Name".
    static func details(_ event: Event, _ options: ChurchCommunityBuilderOptions) -> SermonDetails {
        let lines = event.description.split(separator: "\n").map(String.init)
        func find(_ labels: String) -> String { PlanningCenterClient.find(PlanningCenterOptions.list(labels), in: lines.map { .init(title: $0) }) }
        var title = find(options.sermonLabels)
        if title.isEmpty {
            switch options.titleFallback {
            case .none: break
            case .name: title = event.name
            case .description: title = String((lines.first ?? "").prefix(100))
            }
        }
        return SermonDetails(title: title, speaker: find(options.speakerLabels), scripture: find(options.scriptureLabels))
    }

    /// Descriptions are web text. This keeps their lines and drops the rest of the markup.
    static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: #"<(br|/p|/div|/li|/h[1-6])\b[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"</?[a-zA-Z][^>]*>"#, with: "", options: .regularExpression)
        for (name, value) in [("nbsp", " "), ("quot", "\""), ("#39", "'"), ("#039", "'"), ("apos", "'"), ("rsquo", "’"), ("lsquo", "‘"), ("rdquo", "”"), ("ldquo", "“"),
                              ("ndash", "–"), ("mdash", "—"), ("lt", "<"), ("gt", ">"), ("amp", "&")] {
            text = text.replacingOccurrences(of: "&\(name);", with: value)
        }
        return text.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func time(_ date: String, _ time: String?) -> Date? {
        let d = date.split(separator: "-").compactMap { Int($0) }, t = (time ?? "").split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard d.count == 3, t.count >= 2 else { return nil }
        return calendar.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: t[0], minute: t[1], second: t.count > 2 ? t[2] : 0))
    }

    private func day(_ now: Date, _ offset: Int) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: offset, to: now) ?? now)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    // MARK: HTTP and XML

    private func get(_ service: String, _ query: [String: String]) async throws -> [[String: String]] {
        guard let church, var parts = URLComponents(string: "https://\(church).ccbchurch.com/api.php") else { throw ChurchCommunityBuilderError.badAddress }
        parts.queryItems = [URLQueryItem(name: "srv", value: service)] + query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("SermonRecord", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await send(request)
        switch response.statusCode {
        case 300..<400, 404: throw ChurchCommunityBuilderError.wrongAddress
        case 429: throw ChurchCommunityBuilderError.tooManyRequests(retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 60)
        default: break
        }
        do { return try Answer.read(data) } catch ChurchCommunityBuilderError.unreadable where !(200..<300).contains(response.statusCode) {
            throw response.statusCode == 401 ? ChurchCommunityBuilderError.unauthorized : .server(response.statusCode)
        }
    }

    /// Collects the items of an answer, or the error in it.
    private final class Answer: NSObject, XMLParserDelegate {
        private var items: [[String: String]] = []
        private var item: [String: String]?
        private var text = ""
        private var error: (number: Int, text: String)?
        private var hasResponse = false

        static func read(_ data: Data) throws -> [[String: String]] {
            // An "&" or a control character that isn't allowed in XML must not lose the whole calendar.
            let xml = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: #"^\s*<\?xml[^>]*\?>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"&(?!(amp|lt|gt|quot|apos|#[0-9]+|#x[0-9a-fA-F]+);)"#, with: "&amp;", options: .regularExpression)
                .replacingOccurrences(of: #"[\x00-\x08\x0B\x0C\x0E-\x1F]"#, with: "", options: .regularExpression)
            let answer = Answer(), parser = XMLParser(data: Data(xml.utf8))
            parser.delegate = answer
            guard parser.parse(), answer.hasResponse else { throw ChurchCommunityBuilderError.unreadable }
            guard let error = answer.error else { return answer.items }
            switch error.number {
            case 2, 3: throw ChurchCommunityBuilderError.unauthorized
            case 5: throw ChurchCommunityBuilderError.dailyLimit
            case 110, 111: throw ChurchCommunityBuilderError.forbidden
            default: throw ChurchCommunityBuilderError.failed(error.text.isEmpty ? "error \(error.number)" : error.text)
            }
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            text = ""
            switch name {
            case "response": hasResponse = true
            case "item": item = [:]
            case "error": if error == nil { error = (Int(attributes["number"] ?? "") ?? 0, "") }
            default: if item != nil, let id = attributes["ccb_id"] { item!["\(name).ccb_id"] = id }
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "item": if let item { items.append(item) }; item = nil
            case "error": if error?.text == "" { error!.text = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            default: if item != nil { item![name] = text }
            }
            text = ""
        }
    }
}
