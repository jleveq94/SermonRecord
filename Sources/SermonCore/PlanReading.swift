import Foundation

/// A service outside this app that knows when services take place.
public enum PlanSource: String, Codable, CaseIterable, Sendable {
    case planningCenter, churchCommunityBuilder
    public var name: String { self == .planningCenter ? "Planning Center" : "Church Community Builder" }
}

/// What was just read from one of them.
public struct PlanFetch: Sendable {
    public var services: [PlannedService]
    /// Plans whose sermon details weren't looked up, because they are too far ahead or it failed.
    public var plansWithoutDetails: Set<String> = []
    public var detailsError: Error?

    public init(services: [PlannedService], plansWithoutDetails: Set<String> = [], detailsError: Error? = nil) {
        self.services = services; self.plansWithoutDetails = plansWithoutDetails; self.detailsError = detailsError
    }
}

/// Reads service times. It never changes anything.
public protocol PlanReader: Sendable {
    associatedtype Options: Sendable
    associatedtype Choice: Sendable
    /// What people can choose from in Settings.
    func choices() async throws -> [Choice]
    func services(_ options: Options, now: Date) async throws -> PlanFetch
}

public protocol PlanReaderError: Error {
    /// Whether someone has to do something about it, rather than wait.
    var needsAttention: Bool { get }
    /// Seconds to wait before trying again.
    var retryDelay: Double { get }
}
