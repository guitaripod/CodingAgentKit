import Foundation

/// A server an agent had of its own before a bridge hosted it: `opencode serve`, or omp-bridge.
///
/// No app talks to one any more. It is asked three things, each for the move of its saved entry
/// onto the bridge of its machine: whether it still answers, which conversations it lists (the
/// bridge is seen to list the same ones before the entry is given up), and for a terminal to run
/// the bridge's installer in.
public protocol FormerServer: Sendable {
    func answers() async -> Bool
    /// The ids of its newest conversations, newest first, without the ones a subagent ran in.
    func newestChats(_ limit: Int) async throws -> [String]
    /// Its terminals, nil where it lends none.
    func terminals() async -> (any TerminalHost)?
}

/// A former server that speaks the bridge's own dialect, read through a client of it: omp-bridge
/// began as a copy of the bridge and answers its routes.
public struct DialectFormerServer: FormerServer {
    private let backend: any CodingAgentBackend

    public init(_ backend: any CodingAgentBackend) {
        self.backend = backend
    }

    public func answers() async -> Bool {
        (try? await backend.health())?.healthy == true
    }

    public func newestChats(_ limit: Int) async throws -> [String] {
        try await backend.listSessions().filter { !$0.isSubagent }
            .sorted { $0.updatedAt > $1.updatedAt }.prefix(limit).map(\.id)
    }

    public func terminals() async -> (any TerminalHost)? {
        guard backend.capabilities.supportsTerminals else { return nil }
        return backend as? any TerminalHostingBackend
    }
}
