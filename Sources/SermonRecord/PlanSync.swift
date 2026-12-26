import Foundation
import Observation
import Security
import SermonCore
import SermonMedia

/// Reads Planning Center or Church Community Builder every few minutes, without ever holding up a recording.
@MainActor @Observable
final class PlanSync<Reader: PlanReader> {
    /// Makes a reader from the two parts that are kept in the keychain.
    typealias Make = @MainActor (_ account: String, _ secret: String) -> Reader

    private(set) var isBusy = false
    private(set) var problem: String?
    private(set) var lastSuccess: Date?
    /// Everything there is to choose from in Settings.
    private(set) var available: [Reader.Choice] = []

    let source: PlanSource
    @ObservationIgnored private let make: Make
    @ObservationIgnored private let tokens: TokenStore
    /// For scripts/smoke-test.mjs, which has no login.
    @ObservationIgnored private let isTest: Bool
    @ObservationIgnored private var client: Reader?
    @ObservationIgnored private var reloadsChoices = false
    @ObservationIgnored private var nextAttempt = 0.0
    @ObservationIgnored private var failingSince: Double?
    @ObservationIgnored private var needsAttention = false
    /// Raised by `forget`, so that an answer that is still on its way is ignored.
    @ObservationIgnored private var generation = 0

    init(_ source: PlanSource, isTest: Bool, make: @escaping Make) {
        self.source = source; self.isTest = isTest; self.make = make
        tokens = TokenStore(source: source)
    }

    /// Something worth telling volunteers, rather than a short loss of internet.
    func warning(_ host: Double) -> String? {
        guard let problem, needsAttention || failingSince.map({ host - $0 > 3600 }) == true else { return nil }
        return problem
    }

    func refresh(after seconds: Double = 0) { nextAttempt = hostSeconds() + seconds }

    /// For someone who just added something there and wants to choose it here.
    func checkNow() {
        reloadsChoices = true
        refresh()
    }

    func tick(_ options: Reader.Options, isServiceNear: Bool, log: EventLog, apply: @escaping @MainActor (PlanFetch) -> Void) {
        guard !isBusy, hostSeconds() >= nextAttempt else { return }
        isBusy = true
        nextAttempt = hostSeconds() + (isServiceNear ? 300 : 900)
        let started = generation, planned = nextAttempt
        Task {
            var failure: Error?
            do {
                let client = try await savedClient()
                if available.isEmpty || reloadsChoices {
                    let choices = try await client.choices()
                    if started == generation { (available, reloadsChoices) = (choices, false) }
                }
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
                if problem != text { log.write(source.name.lowercased(), "Problem: \(describeError(failure))") }
                problem = text
                failingSince = failingSince ?? hostSeconds()
                let known = failure as? any PlanReaderError
                needsAttention = known?.needsAttention ?? false
                let wait = known?.retryDelay ?? 60
                // Unless something asked for a refresh in the meantime.
                if nextAttempt == planned { nextAttempt = hostSeconds() + wait }
            } else {
                if problem != nil { log.write(source.name.lowercased(), "Working again") }
                (problem, failingSince, needsAttention) = (nil, nil, false)
            }
        }
    }

    /// Checks a new token and saves it.
    func connect(account: String, secret: String) async throws -> [Reader.Choice] {
        let client = make(account, secret), tokens = tokens
        let choices = try await client.choices()
        try await Task.detached { try tokens.save(account: account, secret: secret) }.value
        forget()
        self.client = client
        available = choices
        nextAttempt = 0
        return choices
    }

    func disconnect() {
        forget()
        let tokens = tokens
        Task.detached { tokens.delete() }
    }

    private func forget() {
        generation += 1
        client = nil
        available = []
        (problem, lastSuccess, failingSince, needsAttention) = (nil, nil, nil, false)
    }

    func savedClient() async throws -> Reader {
        if let client { return client }
        let started = generation
        // Away from the main thread, because macOS may stop to ask for permission.
        let tokens = tokens
        let token = isTest ? ("test", "test") : try await Task.detached { try tokens.load() }.value
        let new = make(token.0, token.1)
        if started == generation { client = new }
        return new
    }
}

/// How the readers reach the internet.
@MainActor
enum PlanReaders {
    static func planningCenter() -> PlanSync<PlanningCenterClient> {
        let folder = testFolder("SERMONRECORD_PLANNING_CENTER_TEST")
        return PlanSync(.planningCenter, isTest: folder != nil) { clientID, secret in
            PlanningCenterClient(clientID: clientID, secret: secret, send: sender(folder) {
                $0.path.replacingOccurrences(of: "/services/v2/", with: "").replacingOccurrences(of: "/", with: "_") + ".json"
            })
        }
    }

    static func churchCommunityBuilder() -> PlanSync<ChurchCommunityBuilderClient> {
        let folder = testFolder("SERMONRECORD_CCB_TEST")
        return PlanSync(.churchCommunityBuilder, isTest: folder != nil) { account, password in
            ChurchCommunityBuilderClient(account: account, password: password, send: sender(folder) { _ in "calendar.xml" })
        }
    }

    /// Used by scripts/smoke-test.mjs: a folder with answers to use in place of the real service. No login is read or sent.
    private static func testFolder(_ variable: String) -> URL? {
        ProcessInfo.processInfo.environment[variable].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private static func sender(_ folder: URL?, file: @escaping @Sendable (URL) -> String) -> @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let folder {
            return { request in
                let data = try? Data(contentsOf: folder.appendingPathComponent(file(request.url!)))
                return (data ?? Data(), HTTPURLResponse(url: request.url!, statusCode: data == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, response)
        }
    }

    /// The login must not follow a redirect to another address.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

/// A login gives access to the church's data, so it is kept in the Mac's keychain and nowhere else.
private struct TokenStore: Sendable {
    struct Failure: LocalizedError, PlanReaderError {
        var errorDescription: String?
        var needsAttention: Bool { true }
        var retryDelay: Double { .infinity } // macOS would ask again each time
    }

    let source: PlanSource

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "org.sermonrecord.app." + (source == .planningCenter ? "planning-center" : "church-community-builder")]
    }

    func load() throws -> (String, String) {
        var query = item
        query[kSecReturnAttributes] = true
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let found = result as? [CFString: Any],
              let account = found[kSecAttrAccount] as? String, let data = found[kSecValueData] as? Data else {
            throw Failure(errorDescription: status == errSecItemNotFound
                ? "The saved login for \(source.name) is missing. Disconnect and connect again in Settings > \(source.name)."
                : "macOS didn't let SermonRecord use the saved login for \(source.name). Choose Check Now in Settings > \(source.name), then Always Allow.")
        }
        return (account, String(decoding: data, as: UTF8.self))
    }

    func save(account: String, secret: String) throws {
        delete()
        var new = item
        new[kSecAttrAccount] = account
        new[kSecAttrLabel] = "SermonRecord: \(source.name)"
        new[kSecValueData] = Data(secret.utf8)
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw Failure(errorDescription: "The login couldn't be saved in the Mac's keychain (error \(status)).")
        }
    }

    func delete() { SecItemDelete(item as CFDictionary) }
}
