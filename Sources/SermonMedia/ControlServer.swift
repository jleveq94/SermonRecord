import Foundation
import Network
import SermonCore

/// Lets Bitfocus Companion control the app. Runs entirely on the main queue.
@MainActor
public final class ControlServer {
    private final class Client {
        let connection: NWConnection
        var buffer = LineBuffer()
        var isAuthorized = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    public private(set) var port: UInt16?
    public private(set) var errorText: String?
    public var clientCount: Int { clients.values.filter(\.isAuthorized).count }
    /// Carries out a command. Throw an error to have its text sent back to the client.
    public var onCommand: ((RemoteCommand) throws -> Void)?

    private static let maxClients = 16
    private var passcode = ""
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var lastState: RemoteState?

    public init() {}

    public func start(port: UInt16, passcode: String) {
        stop()
        self.passcode = passcode
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            guard let endpoint = NWEndpoint.Port(rawValue: port) else { throw NWError.posix(.EINVAL) }
            let listener = try NWListener(using: parameters, on: endpoint)
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    guard let self, let listener, listener === self.listener else { return }
                    switch state {
                    case .ready: self.port = listener.port?.rawValue; self.errorText = nil
                    case .failed: self.port = nil; self.errorText = "Port \(port) isn't available. Try another number."
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            errorText = "Port \(port) isn't available. Try another number."
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        clients.values.forEach { $0.connection.cancel() }
        clients = [:]
        port = nil
        errorText = nil
    }

    /// Sends the state to every client if it differs from the last one sent.
    public func publish(_ state: RemoteState) {
        guard state != lastState else { return }
        lastState = state
        let line = RemoteReply.line(state)
        for client in clients.values where client.isAuthorized { send(line, to: client) }
    }

    private func accept(_ connection: NWConnection) {
        guard clients.count < Self.maxClients else { return connection.cancel() }
        let client = Client(connection)
        let id = ObjectIdentifier(client)
        clients[id] = client
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.clients[id] = nil
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive(client)
    }

    private func receive(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data {
                    guard let lines = client.buffer.append(data) else { return client.connection.cancel() }
                    for line in lines { self.handle(line, from: client) }
                }
                if isComplete || error != nil { client.connection.cancel() } else { self.receive(client) }
            }
        }
    }

    private func handle(_ line: Data, from client: Client) {
        do {
            let command = try RemoteCommand.parse(line)
            if case .hello(let given) = command {
                guard passcode.isEmpty || given == passcode else {
                    return send(RemoteReply.error("bad_passcode", "Wrong passcode"), to: client, thenClose: true)
                }
                client.isAuthorized = true
                send(RemoteReply.hello, to: client)
                if let lastState { send(RemoteReply.line(lastState), to: client) }
                return
            }
            guard client.isAuthorized else {
                return send(RemoteReply.error("not_authorized", "Send hello first"), to: client, thenClose: true)
            }
            if command == .ping { return send(RemoteReply.pong, to: client) }
            try onCommand?(command)
        } catch {
            send(RemoteReply.error("rejected", error.localizedDescription), to: client, thenClose: !client.isAuthorized)
        }
    }

    private func send(_ data: Data, to client: Client, thenClose: Bool = false) {
        client.connection.send(content: data, completion: .contentProcessed { _ in
            if thenClose { client.connection.cancel() }
        })
    }
}
