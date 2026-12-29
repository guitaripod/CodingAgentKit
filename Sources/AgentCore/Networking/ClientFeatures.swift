import Foundation

/// What the app driving this kit can show, said to every server on every request
/// (`X-Client-Features`, comma-separated), so a server that writes for the reader can write for the
/// app in front of it: a bridge tells its agent that a bare path shows a picture only when the app
/// that started the conversation draws one. Declared once at launch, with what only some servers
/// are told declared beside it (``declare(_:to:)``); a server that does not read the header is
/// told nothing new.
public enum ClientFeatures {
    public static let header = "X-Client-Features"

    /// Names a client declares: features are added, never renamed.
    public static let mediaByPath = "media-by-path"
    /// The app shows a 3D model whose path a reply names, as something to turn and look at.
    public static let modelsByPath = "models-by-path"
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
    nonisolated(unsafe) private static var perServer: [String: [String]] = [:]

    public static func declare(_ features: [String]) {
        lock.withLock { names = features }
    }

    public static var declared: [String] {
        lock.withLock { names }
    }

    /// Declares features to the servers at these addresses and to no other, beside what every
    /// server is told. This replaces what was declared per server before, so a server left out
    /// is told only the app's own features again. A feature can be right for one server and
    /// wrong for the next: a bridge is asked for its hosted agents' chats only where the app
    /// does not also list them from the agent's own server on that machine.
    public static func declare(_ features: [String], to servers: [URL]) {
        let table = Dictionary(
            servers.map { (address($0), features) }, uniquingKeysWith: { first, _ in first })
        lock.withLock { perServer = table }
    }

    /// What the server at `url` is told: the app's features, then the ones declared to it alone.
    public static func declared(to url: URL) -> [String] {
        let key = address(url)
        return lock.withLock {
            guard let extra = perServer[key] else { return names }
            return names + extra.filter { !names.contains($0) }
        }
    }

    static func headerValue(_ features: [String]) -> String? {
        features.isEmpty ? nil : features.joined(separator: ",")
    }

    /// One server as its host and port, however its address was written.
    private static func address(_ url: URL) -> String {
        var host = (url.host ?? "").lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        let port = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
        return "\(host):\(port)"
    }
}
