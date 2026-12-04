import Foundation

public struct BasicCredentials: Sendable, Hashable {
    public var username: String
    public var password: String

    public init(username: String = "opencode", password: String) {
        self.username = username
        self.password = password
    }

    public var authorizationHeaderValue: String {
        let encoded = Data("\(username):\(password)".utf8).base64EncodedString()
        return "Basic \(encoded)"
    }
}

public struct ServerConfig: Sendable, Hashable {
    public var baseURL: URL
    public var credentials: BasicCredentials?
    public var policy: ConnectionPolicy
    /// What this one connection says the app can show (``ClientFeatures``), in place of what the
    /// app declared for the server. Nil, as nearly every connection leaves it, says what the app
    /// declared.
    public var features: [String]?

    public init(
        baseURL: URL,
        credentials: BasicCredentials? = nil,
        policy: ConnectionPolicy = .default,
        features: [String]? = nil
    ) {
        self.baseURL = baseURL
        self.credentials = credentials
        self.policy = policy
        self.features = features
    }
}
