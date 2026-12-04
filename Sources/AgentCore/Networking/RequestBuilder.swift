import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
}

public struct RequestBuilder: Sendable {
    public let config: ServerConfig

    public init(config: ServerConfig) {
        self.config = config
    }

    public func url(path: String, query: [URLQueryItem] = []) throws -> URL {
        let fullURL = config.baseURL.appendingPathComponent(path)
        guard var components = URLComponents(
            url: fullURL, resolvingAgainstBaseURL: false)
        else {
            throw AgentError.invalidURL("\(config.baseURL)\(path)")
        }
        if !query.isEmpty {
            components.percentEncodedQueryItems =
                (components.percentEncodedQueryItems ?? []) + query.map(Self.strictlyEncoded)
        }
        guard let resolved = components.url else {
            throw AgentError.invalidURL("\(config.baseURL)\(path)")
        }
        return resolved
    }

    private static let unreservedQueryCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Percent-encodes a query item's name and value so that only RFC 3986
    /// unreserved characters stay literal. Foundation's default query encoding
    /// leaves `+` on the wire, which servers with form-decoding semantics
    /// (WHATWG `URLSearchParams`, `application/x-www-form-urlencoded` parsers)
    /// corrupt to a space; encoding it as `%2B` survives both interpretations.
    private static func strictlyEncoded(_ item: URLQueryItem) -> URLQueryItem {
        URLQueryItem(
            name: strictlyEncoded(item.name),
            value: item.value.map(strictlyEncoded))
    }

    private static func strictlyEncoded(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: unreservedQueryCharacters) ?? string
    }

    public func request(
        _ method: HTTPMethod,
        _ path: String,
        query: [URLQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil
    ) throws -> URLRequest {
        var request = URLRequest(url: try url(path: path, query: query))
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthorization(to: &request)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    public func eventStreamRequest(_ path: String, query: [URLQueryItem] = []) throws -> URLRequest
    {
        var request = URLRequest(url: try url(path: path, query: query))
        request.httpMethod = HTTPMethod.get.rawValue
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        applyAuthorization(to: &request)
        return request
    }

    private func applyAuthorization(to request: inout URLRequest) {
        let features = config.features ?? ClientFeatures.declared(to: config.baseURL)
        if let value = ClientFeatures.headerValue(features) {
            request.setValue(value, forHTTPHeaderField: ClientFeatures.header)
        }
        guard let credentials = config.credentials else { return }
        request.setValue(credentials.authorizationHeaderValue, forHTTPHeaderField: "Authorization")
    }
}
