import AgentCore
import Foundation
import Synchronization

/// The shelf a mock server keeps its uploads on, with the network a test or a demo wants in front
/// of it.
public final class MockUploads: Sendable {
    private struct State {
        var bytes: [String: [Int: Data]] = [:]
        var tickets: [String: UploadTicket] = [:]
        var dropped: [String] = []
        var opened = 0
        var calls = 0
    }

    private let state = Mutex(State())
    private let chunk: Int
    private let pace: Duration
    private let fault: @Sendable (_ call: Int) -> (any Error)?
    /// The desk whose files this server is sent.
    public let desk: UploadDesk

    /// `fault` is asked before every request with its number, counting from one, and what it answers
    /// is thrown in place of an answer.
    public init(
        desk: UploadDesk = .shared, chunk: Int = 1 << 20, pace: Duration = .zero,
        fault: @escaping @Sendable (_ call: Int) -> (any Error)? = { _ in nil }
    ) {
        self.desk = desk
        self.chunk = chunk
        self.pace = pace
        self.fault = fault
    }

    /// The bytes of an upload put together, nil while any are missing.
    public func file(_ id: String) -> Data? {
        state.withLock { state in
            guard let ticket = state.tickets[id], ticket.missing.isEmpty else { return nil }
            return (state.bytes[id] ?? [:]).sorted { $0.key < $1.key }.reduce(into: Data()) { $0 += $1.value }
        }
    }

    public var opened: Int { state.withLock { $0.opened } }
    public var dropped: [String] { state.withLock { $0.dropped } }
    public var calls: Int { state.withLock { $0.calls } }

    /// Loses every upload, the way a server that was cleared would.
    public func clear() {
        state.withLock {
            $0.tickets = [:]
            $0.bytes = [:]
        }
    }

    private func answer() throws {
        let call = state.withLock { state in
            state.calls += 1
            return state.calls
        }
        if let error = fault(call) { throw error }
    }

    func open(size: Int) throws -> UploadTicket {
        try answer()
        return state.withLock { state in
            state.opened += 1
            let ticket = UploadTicket(
                id: "up\(state.opened)", size: size, chunk: chunk, missing: Array(0..<((size + chunk - 1) / chunk)))
            state.tickets[ticket.id] = ticket
            return ticket
        }
    }

    func ticket(_ id: String) throws -> UploadTicket {
        try answer()
        guard let ticket = state.withLock({ $0.tickets[id] }) else { throw AgentError.http(status: 410, body: "") }
        return ticket
    }

    func take(_ bytes: Data, chunk: Int, of id: String) async throws {
        try answer()
        try await Task.sleep(for: pace)
        try state.withLock { state in
            guard state.tickets[id] != nil else { throw AgentError.http(status: 410, body: "") }
            state.bytes[id, default: [:]][chunk] = bytes
            state.tickets[id]?.missing.removeAll { $0 == chunk }
        }
    }

    func drop(_ id: String) {
        state.withLock {
            $0.dropped.append(id)
            $0.tickets[id] = nil
            $0.bytes[id] = nil
        }
    }
}

extension MockBackend: UploadingBackend {
    public var uploadPlace: String { "mock:\(ObjectIdentifier(uploads ?? Self.none).hashValue)" }

    private static let none = MockUploads()

    private var shelf: MockUploads {
        get throws {
            guard let uploads else { throw AgentError.http(status: 404, body: "") }
            return uploads
        }
    }

    public func openUpload(name: String, mime: String, size: Int) async throws -> UploadTicket {
        try shelf.open(size: size)
    }

    public func uploadTicket(_ id: String) async throws -> UploadTicket { try shelf.ticket(id) }

    public func upload(_ bytes: Data, chunk: Int, of id: String) async throws {
        try await shelf.take(bytes, chunk: chunk, of: id)
    }

    public func dropUpload(_ id: String) async { uploads?.drop(id) }
}
