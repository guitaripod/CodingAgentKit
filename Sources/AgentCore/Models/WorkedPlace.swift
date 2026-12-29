import Foundation

/// The project a conversation nobody pointed anywhere turned out to be about, as its server worked it
/// out from the files and commands of its tool calls.
public struct WorkedPlace: Sendable, Hashable, Codable {
    public var path: String
    public var name: String
    /// How many other projects it worked in nearly as much.
    public var others: Int?

    public init(path: String, name: String, others: Int? = nil) {
        self.path = path
        self.name = name
        self.others = others
    }
}

/// A backend whose server keeps the icons of the projects its conversations are in.
public protocol ProjectIconBackend: CodingAgentBackend {
    /// The PNG behind ``AgentSession/projectIcon``. An id names one picture for good, so an answer may
    /// be kept. Nil when the server has let the picture go or has no such route.
    func projectIcon(_ id: String) async throws -> Data?
}
