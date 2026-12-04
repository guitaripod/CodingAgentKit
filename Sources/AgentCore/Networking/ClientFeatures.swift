import Foundation

/// What the app driving this kit can show, said to every server on every request
/// (`X-Client-Features`, comma-separated), so a server that writes for the reader can write for the
/// app in front of it: a bridge tells its agent that a bare path shows a picture only when the app
/// that started the conversation draws one. Declared once at launch; a server that does not read
/// the header is told nothing new.
public enum ClientFeatures {
    public static let header = "X-Client-Features"

    /// Names a client declares: features are added, never renamed.
    public static let mediaByPath = "media-by-path"
    /// The app shows the conversations a bridge's hosted agents hold themselves (every opencode
    /// or Oh My Pi chat on the machine, whoever started it), so the bridge lists them beside its
    /// own. An app that also lists those chats from the agent's own server does not declare it,
    /// or every chat would be shown twice.
    public static let agentSessions = "agent-sessions"
    /// The app draws a card for leave an agent asks for and answers it
    /// (``CodingAgentBackend/respond(to:decision:)``), so a bridge may hold a hosted agent's
    /// request for it. An app that draws none does not declare it, and the bridge gives the leave
    /// itself rather than leave a turn waiting on a card nobody sees.
    public static let permissions = "permissions"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var names: [String] = []

    public static func declare(_ features: [String]) {
        lock.withLock { names = features }
    }

    public static var declared: [String] {
        lock.withLock { names }
    }

    static var headerValue: String? {
        let names = declared
        return names.isEmpty ? nil : names.joined(separator: ",")
    }
}
