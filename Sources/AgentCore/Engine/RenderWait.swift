import Foundation

/// How a wait on renders ended, from ``CodingAgentBackend/renderWaitRequest(for:port:)``.
public enum RenderWaitState: String, Sendable, Equatable {
    /// None of them is waiting or being made any more, whatever became of each.
    case ended
    /// The server's hold ran out with at least one still out; ask again.
    case running
    /// The renderer did not answer the server, so nobody can say.
    case unknown

    private struct Body: Decodable { let state: String }

    /// Reads an answer from the raw body a caller received, very possibly in a background session of
    /// another process, after the blank lines a holding server wrote to keep it open. A word a newer
    /// server says is `unknown`; a server without the route answers a status, which throws.
    public static func decode(status: Int, body: Data) throws -> RenderWaitState {
        guard (200..<300).contains(status) else {
            throw AgentError.http(status: status, body: String(data: body, encoding: .utf8) ?? "")
        }
        do {
            return RenderWaitState(rawValue: try JSONDecoder().decode(Body.self, from: body).state) ?? .unknown
        } catch {
            throw AgentError.decoding("render wait: \(error)")
        }
    }
}

extension CodingAgentBackend {
    public func renderWaitRequest(for ids: [String], port: Int) async throws -> TurnWaitRequest? { nil }
}
