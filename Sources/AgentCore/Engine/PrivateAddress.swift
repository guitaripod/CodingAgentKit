import Foundation

/// Which addresses are the person's own: this machine, or a private network they already trust. What
/// reads a conversation is only ever asked at one of these.
public enum PrivateAddress {
    /// A base address fit to be asked, its trailing slashes gone, or nil for one on the internet, one
    /// with credentials or a query in it, and a typo.
    public static func base(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: trimmed), let scheme = parts.scheme?.lowercased(),
            scheme == "http" || scheme == "https", let host = parts.host?.lowercased(), !host.isEmpty,
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            holds(host: host)
        else { return nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.url
    }

    public static func holds(host: String) -> Bool {
        let bare = bare(host)
        if isLoopback(host: bare) || bare.hasSuffix(".local") || bare.hasSuffix(".ts.net") || isMachineName(bare) {
            return true
        }
        if bare.contains(":") { return bare.hasPrefix("fe80:") || bare.hasPrefix("fc") || bare.hasPrefix("fd") }
        guard let octets = octets(bare) else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (192, 168), (169, 254), (172, 16...31), (100, 64...127): return true
        default: return false
        }
    }

    /// Whether an address means whatever machine reads it, so one written down on another machine leads
    /// somewhere its writer did not mean.
    public static func isLoopback(host: String) -> Bool {
        let bare = bare(host)
        return bare == "localhost" || bare.hasSuffix(".localhost") || bare == "::1" || octets(bare)?[0] == 127
    }

    private static func bare(_ host: String) -> String {
        host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }

    private static func octets(_ host: String) -> [Int]? {
        let fields = host.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { Int($0) }
        guard fields.count == 4, numbers.count == 4, numbers.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return numbers
    }

    /// A name without a dot is only ever answered on the person's own network.
    private static func isMachineName(_ host: String) -> Bool {
        !host.isEmpty && !host.contains(".") && !host.contains(":") && Int(host) == nil
            && host.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
    }
}

/// Text with what looks like a secret taken out, because commands and answers carry them.
public enum SecretFilter {
    private static let words = ["token", "key", "secret", "pass", "auth", "bearer", "credential", "cookie", "session"]

    private static let patterns: [(expression: NSRegularExpression, template: String)] = {
        let named = words.joined(separator: "|")
        return [
            ("(?i)(://[^/\\s:@]+:)[^@\\s/]+(@)", "$1…$2"),
            ("(?i)(authorization:\\s*)(bearer\\s+|basic\\s+|token\\s+)?[^\\s'\"]+", "$1$2…"),
            ("(?i)(\\b[A-Za-z0-9_]*(?:\(named))[A-Za-z0-9_]*=)(\"[^\"]*\"|'[^']*'|[^\\s]+)", "$1…"),
            ("(?i)(--?[A-Za-z-]*(?:\(named))[A-Za-z-]*[=\\s]+)(\"[^\"]*\"|'[^']*'|[^\\s-][^\\s]*)", "$1…"),
            ("\\b(?![A-Za-z_-]+\\.[a-z]{1,8}\\b)[A-Za-z0-9+/_=-]{28,}\\b", "…"),
        ].compactMap { pattern, template in
            (try? NSRegularExpression(pattern: pattern)).map { ($0, template) }
        }
    }()

    /// Values after `NAME=` where the name reads as a secret, header values, `--token x` style flags,
    /// passwords in an address and any long unbroken run of letters and digits, save a file's name.
    public static func clean(_ text: String) -> String {
        patterns.reduce(text) { text, pattern in
            pattern.expression.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: pattern.template)
        }
    }
}
