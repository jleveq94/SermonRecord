import Foundation
import Observation
import Security
import SermonCore
import SermonMedia

/// Keeps the Personal Access Token and reads Planning Center every few minutes, without ever holding up a recording.
@MainActor @Observable
final class PlanningCenterSync {
    private(set) var isBusy = false
    private(set) var problem: String?
    private(set) var lastSuccess: Date?
    /// Every service type there is to choose from.
    private(set) var available: [PlanningCenterServiceType] = []

    @ObservationIgnored private var client: PlanningCenterClient?
    @ObservationIgnored private var nextAttempt = 0.0
    @ObservationIgnored private var failingSince: Double?
    @ObservationIgnored private var needsAttention = false
    /// Raised by `forget`, so that an answer that is still on its way is ignored.
    @ObservationIgnored private var generation = 0

    /// Something worth telling volunteers, rather than a short loss of internet.
    func warning(_ host: Double) -> String? {
        guard let problem, needsAttention || failingSince.map({ host - $0 > 3600 }) == true else { return nil }
        return problem
    }

    func refresh(after seconds: Double = 0) { nextAttempt = hostSeconds() + seconds }

    func tick(_ options: PlanningCenterOptions, isServiceNear: Bool, log: EventLog, apply: @escaping @MainActor (PlanningCenterClient.Fetch) -> Void) {
        guard options.isConnected, !isBusy, hostSeconds() >= nextAttempt else { return }
        isBusy = true
        nextAttempt = hostSeconds() + (isServiceNear ? 300 : 900)
        let started = generation, planned = nextAttempt
        Task {
            var failure: Error?
            do {
                let client = try await savedClient()
                if available.isEmpty { available = try await client.serviceTypes() }
                let fetch = try await client.services(options, now: Date())
                if started == generation {
                    failure = fetch.detailsError
                    apply(fetch)
                    lastSuccess = Date()
                }
            } catch { failure = error }
            isBusy = false
            guard started == generation else { return }
            if let failure {
                let text = failure.localizedDescription
                if problem != text { log.write("planning center", "Problem: \(describeError(failure))") }
                problem = text
                failingSince = failingSince ?? hostSeconds()
                var wait = 60.0
                switch failure {
                case PlanningCenterError.tooManyRequests(let seconds): wait = max(seconds, 60)
                case is PlanningCenterError: wait = 300
                case is TokenStore.Failure: wait = .infinity // macOS would ask again each time
                default: break
                }
                switch failure {
                case PlanningCenterError.unauthorized, PlanningCenterError.forbidden, PlanningCenterError.notFound, is TokenStore.Failure: needsAttention = true
                default: needsAttention = false
                }
                // Unless something asked for a refresh in the meantime.
                if nextAttempt == planned { nextAttempt = hostSeconds() + wait }
            } else {
                if problem != nil { log.write("planning center", "Working again") }
                (problem, failingSince, needsAttention) = (nil, nil, false)
            }
        }
    }

    /// Checks a new token and saves it.
    func connect(clientID: String, secret: String) async throws -> [PlanningCenterServiceType] {
        let client = Self.makeClient(clientID, secret)
        let types = try await client.serviceTypes()
        try await Task.detached { try TokenStore.save(clientID: clientID, secret: secret) }.value
        forget()
        self.client = client
        available = types
        nextAttempt = 0
        return types
    }

    func disconnect() {
        forget()
        Task.detached { TokenStore.delete() }
    }

    func details(of plan: PlanLink, _ options: PlanningCenterOptions) async throws -> SermonDetails {
        try await savedClient().details(of: plan, options)
    }

    private func forget() {
        generation += 1
        client = nil
        available = []
        (problem, lastSuccess, failingSince, needsAttention) = (nil, nil, nil, false)
    }

    /// Used by scripts/smoke-test.mjs: a folder with answers to use in place of Planning Center. No token is read or sent.
    private static let testFolder = ProcessInfo.processInfo.environment["SERMONRECORD_PLANNING_CENTER_TEST"]

    private func savedClient() async throws -> PlanningCenterClient {
        if let client { return client }
        let started = generation
        // Away from the main thread, because macOS may stop to ask for permission.
        let token = Self.testFolder == nil ? try await Task.detached { try TokenStore.load() }.value : ("test", "test")
        let new = Self.makeClient(token.0, token.1)
        if started == generation { client = new }
        return new
    }

    private static func makeClient(_ clientID: String, _ secret: String) -> PlanningCenterClient {
        if let folder = testFolder {
            return PlanningCenterClient(clientID: clientID, secret: secret) { request in
                let name = request.url!.path.replacingOccurrences(of: "/services/v2/", with: "").replacingOccurrences(of: "/", with: "_") + ".json"
                let data = try? Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(name))
                return (data ?? Data(), HTTPURLResponse(url: request.url!, statusCode: data == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let session = URLSession(configuration: .ephemeral)
        return PlanningCenterClient(clientID: clientID, secret: secret) { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw PlanningCenterError.unreadable }
            return (data, response)
        }
    }
}

/// The token gives the same access as signing in, so it is kept in the Mac's keychain and nowhere else.
private enum TokenStore {
    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "org.sermonrecord.app.planning-center"]

    static func load() throws -> (String, String) {
        var query = item
        query[kSecReturnAttributes] = true
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let found = result as? [CFString: Any],
              let clientID = found[kSecAttrAccount] as? String, let data = found[kSecValueData] as? Data else {
            throw Failure(errorDescription: status == errSecItemNotFound
                ? "The Planning Center token is missing. Disconnect and connect again in Settings > Planning Center."
                : "macOS didn't let SermonRecord use the Planning Center token. Choose Check Now in Settings > Planning Center, then Always Allow.")
        }
        return (clientID, String(decoding: data, as: UTF8.self))
    }

    static func save(clientID: String, secret: String) throws {
        delete()
        var new = item
        new[kSecAttrAccount] = clientID
        new[kSecAttrLabel] = "SermonRecord: Planning Center"
        new[kSecValueData] = Data(secret.utf8)
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw Failure(errorDescription: "The token couldn't be saved in the Mac's keychain (error \(status)).")
        }
    }

    static func delete() { SecItemDelete(item as CFDictionary) }
}
