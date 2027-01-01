import Foundation

/// A computer introducing itself to a phone that is waiting for one.
///
/// A phone cannot list the devices on its tailnet, so the computer goes to the phone. While Tailscode's setup screen is
/// open it listens on `port`; a server that was just installed sends each phone of the person's own one line, its
/// pairing link, and the phone answers in one word before both hang up. The link only fills the setup screen, as a
/// scanned one does: nothing is saved until the person presses Connect.
///
/// Anything on the tailnet can reach that port, so a caller is believed about itself and nobody else. The address it
/// called from decides where the link leads, and a link with a password in it is refused, because a server that calls a
/// phone lets the phone in by its Tailscale account.
public enum PairingCall {
    /// The port the phone listens on.
    public static let port = 4180
    /// The longest line a phone reads before it hangs up.
    public static let maxLength = 2048

    /// What the phone answers.
    public enum Answer: String, Sendable, CaseIterable {
        /// The computer is on the phone's screen.
        case taken
        /// The phone is showing something else, so the computer may call again.
        case busy

        public var line: Data { Data((rawValue + "\n").utf8) }

        public init?(line: Data) {
            let text = String(decoding: line.prefix(16), as: UTF8.self)
            self.init(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// The line a computer sends, or nil for a link that carries a password.
    public static func line(for link: PairingLink) -> Data? {
        guard link.key == nil else { return nil }
        return Data((link.url.absoluteString + "\n").utf8)
    }

    /// Whether what has arrived so far is a whole line.
    public static func isWhole(_ received: Data) -> Bool { received.contains(0x0A) }

    /// The computer that called, or nil when the line is no such link or the call did not come over a tailnet.
    ///
    /// - Parameters:
    ///   - caller: the address the call came from, as the socket names it.
    ///   - addresses: what a host name resolves to on this device. The link keeps its name only when that leads back to
    ///     the caller, and goes by the caller's address otherwise, which also serves a phone whose MagicDNS is off.
    public static func link(in received: Data, from caller: String, addresses: (String) -> [String]) -> PairingLink? {
        guard received.count <= maxLength, let end = received.firstIndex(of: 0x0A),
            let text = String(data: received[..<end], encoding: .utf8),
            let link = PairingLink(string: text), link.key == nil,
            let caller = address(caller), PairingLink.isTailnetAddress(caller)
        else { return nil }
        let leadsBack = link.host == caller || addresses(link.host).contains { address($0) == caller }
        guard !leadsBack else { return link }
        return PairingLink(host: caller, port: link.port, agent: link.agent, name: link.name)
    }

    /// An address as a link would hold it: without the interface a socket names it with (`%utun4`) and without the
    /// IPv6 wrapping of an IPv4 caller.
    static func address(_ raw: String) -> String? {
        let bare = raw.lowercased().split(separator: "%").first.map(String.init) ?? ""
        let mapped = "::ffff:"
        if bare.hasPrefix(mapped), bare.contains(".") { return PairingHost.normalized(String(bare.dropFirst(mapped.count))) }
        return PairingHost.normalized(bare)
    }
}
