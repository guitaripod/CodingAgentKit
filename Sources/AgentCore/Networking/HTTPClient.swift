import Foundation
import Logging

#if canImport(FoundationNetworking)
    import AsyncHTTPClient
    import FoundationNetworking
    import NIOCore
#endif

public struct HTTPClient: Sendable {
    private let session: URLSession
    private let pieceSession: URLSession
    #if !canImport(FoundationNetworking)
        private let streamSession: URLSession
        /// Transcript reads get a pool of their own with the longer total budget
        /// (``ConnectionPolicy/transcriptTimeout``): a single page of a long conversation is tens
        /// of megabytes, and the short resource deadline a health check is happy with ends one
        /// mid-body.
        private let largeSession: URLSession
    #endif
    private let logger: Logger
    /// Kept so the Linux challengeable path can honour the same deadline the session was built
    /// with — a scan asks for three seconds and must not inherit a stream client's minutes.
    private let policy: ConnectionPolicy

    public init(session: URLSession = .shared, logger: Logger = AgentLog.logger("http")) {
        self.session = session
        self.pieceSession = session
        self.policy = .default
        #if !canImport(FoundationNetworking)
            self.streamSession = Self.makeStreamSession()
            self.largeSession = session
        #endif
        self.logger = logger
    }

    public init(policy: ConnectionPolicy, logger: Logger = AgentLog.logger("http")) {
        self.session = SessionPool.session(for: policy)
        self.pieceSession = SessionPool.pieces
        self.policy = policy
        #if !canImport(FoundationNetworking)
            self.streamSession = Self.makeStreamSession()
            self.largeSession = SessionPool.largeSession(for: policy)
        #endif
        self.logger = logger
    }

    @discardableResult
    public func send(_ request: URLRequest) async throws -> Data {
        try await send(request, timeout: policy.requestTimeout)
    }

    /// Sends with a per-request deadline. Some routes answer only when minutes of server work
    /// have finished — opencode's summarize returns no bytes until the whole compaction turn is
    /// done — so the transport's idle budget must not be the one deciding their fate.
    @discardableResult
    public func send(_ request: URLRequest, timeout: Duration) async throws -> Data {
        let (data, http) = try await exchange(request, timeout: timeout)
        guard (200..<300).contains(http.statusCode) else {
            throw AgentError.http(
                status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    /// How long each attempt of ``sendUrgently(_:attempts:)`` is given.
    public static let urgentAttempts: [Duration] = [.seconds(2), .seconds(3), .seconds(5)]

    /// Sends a request a person is waiting on and that is safe to repeat, such as a stop.
    ///
    /// A pooled connection a phone's sleep or a change of network killed looks alive until its
    /// request times out, half a minute later. So the first attempt takes the pool's warm connection
    /// and is given up on early, and each one after it dials a connection of its own. An answer of
    /// any status ends it; only silence and a broken transport are tried again.
    @discardableResult
    public func sendUrgently(
        _ request: URLRequest, attempts: [Duration] = HTTPClient.urgentAttempts
    ) async throws -> Data {
        var failure: Error = AgentError.connection("No answer")
        for (index, patience) in attempts.enumerated() {
            try Task.checkCancellation()
            do {
                return try await attempt(request, within: patience, onAFreshConnection: index > 0)
            } catch let error as AgentError {
                guard case .connection = error else { throw error }
                failure = error
                guard index < attempts.count - 1 else { break }
                try await Task.sleep(for: Self.urgentPause)
            }
        }
        throw failure
    }

    private static let urgentPause: Duration = .milliseconds(150)

    /// One attempt, ended by its own clock as well as the transport's: a session that waits for
    /// connectivity, or for a free slot in its pool, does not count that wait against the request.
    private func attempt(
        _ request: URLRequest, within patience: Duration, onAFreshConnection fresh: Bool
    ) async throws -> Data {
        let own = fresh ? URLSession(configuration: urgentConfiguration(patience)) : nil
        defer { own?.finishTasksAndInvalidate() }
        let session = own ?? self.session
        return try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                let (data, http) = try await exchange(request, timeout: patience, over: session)
                guard (200..<300).contains(http.statusCode) else {
                    throw AgentError.http(
                        status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
                }
                return data
            }
            group.addTask {
                try await Task.sleep(for: patience)
                throw AgentError.transport(URLError(.timedOut))
            }
            defer { group.cancelAll() }
            return try await group.next() ?? Data()
        }
    }

    private func urgentConfiguration(_ patience: Duration) -> URLSessionConfiguration {
        let configuration = session.configuration
        configuration.timeoutIntervalForRequest = patience.timeInterval
        configuration.timeoutIntervalForResource = patience.timeInterval
        #if !canImport(FoundationNetworking)
            configuration.waitsForConnectivity = false
        #endif
        return configuration
    }

    /// A read whose answer may be tens of megabytes: a transcript with the pictures its tools read
    /// inside it. On Apple platforms the body is received into a file and read mapped, because a
    /// body gathered in memory by `URLSession` cost a phone more than five times its size while it
    /// arrived (362 MB for a 57 MB page on an iPhone XS) and a mapped file costs nothing until it
    /// is decoded. Elsewhere it is the same read as ``send(_:)``.
    public func sendLarge(_ request: URLRequest, timeout: Duration? = nil) async throws -> Data {
        let deadline = timeout ?? policy.requestTimeout
        #if canImport(FoundationNetworking)
            return try await send(request, timeout: deadline)
        #else
            let (data, http) = try await exchangeThroughFile(
                request, timeout: deadline, session: largeSession)
            guard (200..<300).contains(http.statusCode) else {
                throw AgentError.http(
                    status: http.statusCode, body: String(data: data.prefix(4096), encoding: .utf8) ?? "")
            }
            return data
        #endif
    }

    /// Sends one piece of a file on connections of its own, so a long upload takes none from the
    /// conversation, and fails as soon as the network is gone instead of waiting for it: whoever
    /// uploads tries again itself and says so meanwhile.
    @discardableResult
    public func sendPiece(_ request: URLRequest) async throws -> Data {
        let (data, http) = try await exchange(request, timeout: .seconds(45), over: pieceSession)
        guard (200..<300).contains(http.statusCode) else {
            throw AgentError.http(
                status: http.statusCode, body: String(data: data.prefix(4096), encoding: .utf8) ?? "")
        }
        return data
    }

    /// What a conditional read came back with: a body and the validator the server gave it, or
    /// the server's word that the copy already held is still the current one.
    public enum ConditionalReply: Sendable {
        case modified(Data, etag: String?)
        /// What changed since the copy whose validator went out, in the manipulation asked for.
        case difference(Data, etag: String?)
        case notModified
    }

    /// A read that carries the validator of the copy already held, so a server that has nothing
    /// new answers in a header instead of in the whole body again. A transcript is re-read on
    /// every open and every reconnect and is megabytes on a long conversation; most of those
    /// re-reads find it exactly as it was.
    ///
    /// A 304 counts only when a validator went out: a server that answers one to an unconditional
    /// request is reporting an error, and it is thrown as one.
    ///
    /// `manipulation` names a way the caller can put a difference together with the copy it holds
    /// (RFC 3229). It goes out in `A-IM` beside the validator, and a server that knows it answers
    /// `226` naming it back in `IM`; one that does not answers in full, as if nothing had been said.
    public func sendConditional(
        _ request: URLRequest, ifNoneMatch etag: String?, accepting manipulation: String? = nil
    ) async throws -> ConditionalReply {
        var conditional = request
        if let etag {
            conditional.setValue(etag, forHTTPHeaderField: "If-None-Match")
            if let manipulation { conditional.setValue(manipulation, forHTTPHeaderField: "A-IM") }
        }
        let (data, http) = try await exchange(conditional, timeout: policy.requestTimeout)
        if http.statusCode == 304, etag != nil { return .notModified }
        guard (200..<300).contains(http.statusCode) else {
            throw AgentError.http(
                status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        let served = http.value(forHTTPHeaderField: "ETag")
        if http.statusCode == 226, etag != nil, let manipulation,
            http.value(forHTTPHeaderField: "IM") == manipulation
        {
            return .difference(data, etag: served)
        }
        return .modified(data, etag: served)
    }

    /// What the server actually said, whatever that was. Every other method on this type turns a
    /// non-2xx status into a thrown error because callers only ever want the payload; a caller
    /// that wants to read the status itself — a feature probe telling a typed 404 apart from an
    /// unmatched route's 200, a result reader whose whole job is the code the server chose — needs
    /// the status untouched instead. Only a genuine transport failure throws.
    public struct RawResponse: Sendable {
        public let status: Int
        public let headers: [String: String]
        public let data: Data
    }

    public func sendRaw(_ request: URLRequest) async throws -> RawResponse {
        let (data, http) = try await exchange(request, timeout: policy.requestTimeout)
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            guard let name = key as? String else { continue }
            headers[name] = "\(value)"
        }
        return RawResponse(status: http.statusCode, headers: headers, data: data)
    }

    private func exchange(
        _ request: URLRequest, timeout: Duration, over chosen: URLSession? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let session = chosen ?? self.session
        logger.debug("→ \(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "?")")
        let data: Data
        let response: URLResponse
        let sentAt: Date
        let receivedAt: Date
        do {
            var req = request
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = timeout.timeInterval
            sentAt = Date()
            (data, response) = try await session.data(for: req)
            receivedAt = Date()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AgentError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw AgentError.connection("Non-HTTP response")
        }
        if let url = request.url,
            let header = http.value(forHTTPHeaderField: "Date"),
            let serverDate = ServerClockLedger.parseHTTPDate(header)
        {
            ServerClockLedger.shared.record(
                url: url, serverDate: serverDate, sentAt: sentAt, receivedAt: receivedAt)
        }
        logger.debug("← \(http.statusCode) \(request.url?.path ?? "")")
        return (data, http)
    }

    #if !canImport(FoundationNetworking)
        private func exchangeThroughFile(
            _ request: URLRequest, timeout: Duration, session: URLSession
        ) async throws -> (Data, HTTPURLResponse) {
            logger.debug("→ \(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "?") to a file")
            let file: URL
            let response: URLResponse
            let sentAt: Date
            let receivedAt: Date
            do {
                var req = request
                req.cachePolicy = .reloadIgnoringLocalCacheData
                req.timeoutInterval = timeout.timeInterval
                sentAt = Date()
                (file, response) = try await session.download(for: req)
                receivedAt = Date()
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {
                throw AgentError.transport(error)
            }
            defer { try? FileManager.default.removeItem(at: file) }
            guard let http = response as? HTTPURLResponse else {
                throw AgentError.connection("Non-HTTP response")
            }
            if let url = request.url,
                let header = http.value(forHTTPHeaderField: "Date"),
                let serverDate = ServerClockLedger.parseHTTPDate(header)
            {
                ServerClockLedger.shared.record(
                    url: url, serverDate: serverDate, sentAt: sentAt, receivedAt: receivedAt)
            }
            logger.debug("← \(http.statusCode) \(request.url?.path ?? "")")
            do {
                return (try Data(contentsOf: file, options: .alwaysMapped), http)
            } catch {
                throw AgentError.transport(error)
            }
        }
    #endif

    #if canImport(FoundationNetworking)
        /// A request whose answer may be a challenge — a probe against a server that has not been
        /// given a password yet, or one whose password is wrong.
        ///
        /// swift-corelibs-foundation's `URLSession` never returns from such a request. A 401
        /// carrying `WWW-Authenticate: Basic` puts its libcurl transport into an authentication
        /// handshake that no disposition escapes: with no delegate it hangs past both timeouts
        /// forever, `.performDefaultHandling` hangs the same way, and rejecting or cancelling the
        /// challenge answers `NSURLErrorCancelled` with no response at all — so the 401 the server
        /// really sent can never be read. Apple's Foundation simply returns it, which is why the
        /// same probe works on the phone and hangs on the desk.
        ///
        /// So on Linux this one path goes through AsyncHTTPClient, which is already here for
        /// streams and has no challenge machinery: it hands back whatever the server said, 401
        /// included, and a password-protected server can be recognised as exactly that.
        public func sendExpectingChallenge(_ request: URLRequest) async throws -> Data {
            logger.debug(
                "→ \(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "?") (challengeable)")
            let response: HTTPClientResponse
            do {
                response = try await Self.streamClient.execute(
                    try Self.makeChallengeRequest(from: request),
                    timeout: .nanoseconds(
                        Int64(policy.requestTimeout.timeInterval * 1_000_000_000)))
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as HTTPClientError where error == .cancelled {
                throw CancellationError()
            } catch {
                throw AgentError.transport(error)
            }
            let status = Int(response.status.code)
            logger.debug("← \(status) \(request.url?.path ?? "")")
            guard (200..<300).contains(status) else {
                throw AgentError.http(status: status, body: await Self.errorBody(response))
            }
            guard let buffer = try? await response.body.collect(upTo: 1 << 20) else { return Data() }
            return Data(buffer.readableBytesView)
        }

        private static func makeChallengeRequest(from request: URLRequest) throws
            -> HTTPClientRequest
        {
            guard let url = request.url?.absoluteString else {
                throw AgentError.connection("Request has no URL")
            }
            var made = HTTPClientRequest(url: url)
            made.method = .init(rawValue: request.httpMethod ?? "GET")
            for (name, value) in request.allHTTPHeaderFields ?? [:] {
                made.headers.replaceOrAdd(name: name, value: value)
            }
            if let body = request.httpBody { made.body = .bytes(body) }
            return made
        }

        /// SSE streams idle for long stretches between turns (tailscode-server sends
        /// no keepalives), so the stream transport needs generous timeouts — but a
        /// bounded inter-byte timeout is what detects half-open sockets (app
        /// suspension, dead VPN tunnels), so it can't be unlimited: a quiet
        /// stream reconnects every few minutes as the price of noticing death.
        /// Both platforms use a 300s inter-byte / 7-day total budget and surface
        /// every stream death to the consumer, whose reconnect logic repairs any
        /// gap; nothing reconnects silently underneath it.
        public func serverSentEvents(_ request: URLRequest) -> AsyncThrowingStream<SSEvent, Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        let streamRequest = try Self.makeStreamRequest(from: request)
                        let response = try await Self.streamClient.execute(
                            streamRequest, timeout: .hours(24 * 7))
                        guard (200..<300).contains(response.status.code) else {
                            throw AgentError.http(
                                status: Int(response.status.code),
                                body: await Self.errorBody(response))
                        }
                        var parser = SSEParser()
                        for try await buffer in response.body {
                            for byte in buffer.readableBytesView {
                                if let event = parser.consume(byte) {
                                    continuation.yield(event)
                                }
                            }
                        }
                        continuation.finish()
                    } catch is CancellationError {
                        continuation.finish()
                    } catch let error as HTTPClientError where error == .cancelled {
                        continuation.finish()
                    } catch let error as AgentError {
                        continuation.finish(throwing: error)
                    } catch {
                        continuation.finish(throwing: AgentError.transport(error))
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        /// A response body as it arrives, chunk by chunk, for streams that are not text: a
        /// picture sent as it changes cannot be read a byte at a time without spending a core on it.
        public func byteStream(_ request: URLRequest) -> AsyncThrowingStream<Data, Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        var streamRequest = try Self.makeStreamRequest(from: request)
                        streamRequest.headers.replaceOrAdd(name: "Accept", value: "*/*")
                        let response = try await Self.streamClient.execute(
                            streamRequest, timeout: .hours(24 * 7))
                        guard (200..<300).contains(response.status.code) else {
                            throw AgentError.http(
                                status: Int(response.status.code),
                                body: await Self.errorBody(response))
                        }
                        for try await buffer in response.body {
                            continuation.yield(Data(buffer.readableBytesView))
                        }
                        continuation.finish()
                    } catch is CancellationError {
                        continuation.finish()
                    } catch let error as HTTPClientError where error == .cancelled {
                        continuation.finish()
                    } catch let error as AgentError {
                        continuation.finish(throwing: error)
                    } catch {
                        continuation.finish(throwing: AgentError.transport(error))
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        private static let streamClient: AsyncHTTPClient.HTTPClient = {
            var configuration = AsyncHTTPClient.HTTPClient.Configuration()
            configuration.timeout = .init(connect: .seconds(15), read: .seconds(300))
            return AsyncHTTPClient.HTTPClient(
                eventLoopGroupProvider: .singleton, configuration: configuration)
        }()

        private static func makeStreamRequest(from request: URLRequest) throws -> HTTPClientRequest {
            guard let url = request.url?.absoluteString else {
                throw AgentError.connection("Stream request has no URL")
            }
            var streamRequest = HTTPClientRequest(url: url)
            streamRequest.method = .init(rawValue: request.httpMethod ?? "GET")
            for (name, value) in request.allHTTPHeaderFields ?? [:] {
                streamRequest.headers.replaceOrAdd(name: name, value: value)
            }
            streamRequest.headers.replaceOrAdd(name: "Accept", value: "text/event-stream")
            streamRequest.headers.replaceOrAdd(name: "Cache-Control", value: "no-cache")
            if let body = request.httpBody {
                streamRequest.body = .bytes(body)
            }
            return streamRequest
        }

        private static func errorBody(_ response: HTTPClientResponse) async -> String {
            guard let buffer = try? await response.body.collect(upTo: 65_536) else { return "" }
            return String(buffer: buffer)
        }
    #else
        /// Apple's Foundation returns a 401 as an ordinary response, so a challengeable request is
        /// just a request. Only Linux needs the other road.
        public func sendExpectingChallenge(_ request: URLRequest) async throws -> Data {
            try await send(request)
        }

        /// SSE streams idle for long stretches between turns (tailscode-server sends
        /// no keepalives), so the stream transport needs generous timeouts — but a
        /// bounded inter-byte timeout is what detects half-open sockets (app
        /// suspension, dead VPN tunnels), so it can't be unlimited: a quiet
        /// stream reconnects every few minutes as the price of noticing death.
        /// Both platforms use a 300s inter-byte / 7-day total budget and surface
        /// every stream death to the consumer, whose reconnect logic repairs any
        /// gap; nothing reconnects silently underneath it.
        public func serverSentEvents(_ request: URLRequest) -> AsyncThrowingStream<SSEvent, Error> {
            let session = streamSession
            return AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        var req = request
                        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                        req.cachePolicy = .reloadIgnoringLocalCacheData
                        req.timeoutInterval = 3600
                        let (bytes, response) = try await session.bytes(for: req)
                        guard let http = response as? HTTPURLResponse else {
                            throw AgentError.connection("Non-HTTP response")
                        }
                        guard (200..<300).contains(http.statusCode) else {
                            throw AgentError.http(
                                status: http.statusCode, body: await Self.errorBody(bytes))
                        }
                        var parser = SSEParser()
                        for try await byte in bytes {
                            if let event = parser.consume(byte) {
                                continuation.yield(event)
                            }
                        }
                        continuation.finish()
                    } catch is CancellationError {
                        continuation.finish()
                    } catch let error as URLError where error.code == .cancelled {
                        continuation.finish()
                    } catch let error as AgentError {
                        continuation.finish(throwing: error)
                    } catch {
                        continuation.finish(throwing: AgentError.transport(error))
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        /// A response body as it arrives, chunk by chunk, for streams that are not text: a
        /// picture sent as it changes cannot be read a byte at a time without spending a core on it.
        public func byteStream(_ request: URLRequest) -> AsyncThrowingStream<Data, Error> {
            AsyncThrowingStream { continuation in
                let delegate = ChunkDelegate(continuation: continuation)
                let session = URLSession(
                    configuration: Self.makeStreamConfiguration(), delegate: delegate, delegateQueue: nil)
                var req = request
                req.setValue("*/*", forHTTPHeaderField: "Accept")
                req.cachePolicy = .reloadIgnoringLocalCacheData
                req.timeoutInterval = 3600
                let task = session.dataTask(with: req)
                continuation.onTermination = { _ in
                    task.cancel()
                    session.invalidateAndCancel()
                }
                task.resume()
            }
        }

        private static func makeStreamConfiguration() -> URLSessionConfiguration {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 300
            configuration.timeoutIntervalForResource = 86_400 * 7
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.waitsForConnectivity = true
            return configuration
        }

        private final class ChunkDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
            private let continuation: AsyncThrowingStream<Data, Error>.Continuation
            private var status = 200
            private var errorBody = Data()

            init(continuation: AsyncThrowingStream<Data, Error>.Continuation) {
                self.continuation = continuation
            }

            func urlSession(
                _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
            ) {
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                completionHandler(.allow)
            }

            func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
                if (200..<300).contains(status) {
                    continuation.yield(data)
                } else if errorBody.count < 65_536 {
                    errorBody.append(data)
                }
            }

            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                if !(200..<300).contains(status) {
                    continuation.finish(
                        throwing: AgentError.http(
                            status: status, body: String(data: errorBody, encoding: .utf8) ?? ""))
                } else if let error = error as? URLError, error.code == .cancelled {
                    continuation.finish()
                } else if let error {
                    continuation.finish(throwing: AgentError.transport(error))
                } else {
                    continuation.finish()
                }
            }
        }

        private static func makeStreamSession() -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 300
            configuration.timeoutIntervalForResource = 86_400 * 7
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.waitsForConnectivity = true
            return URLSession(configuration: configuration)
        }

        private static func errorBody(_ bytes: URLSession.AsyncBytes) async -> String {
            var data = Data()
            do {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= 65_536 { break }
                }
            } catch {
                return String(data: data, encoding: .utf8) ?? ""
            }
            return String(data: data, encoding: .utf8) ?? ""
        }
    #endif
}

/// One session per set of deadlines for the whole process, because a session is a connection pool.
/// Backends are value types minted freely, one per chat, per health check, per quota read, and a
/// pool per mint paid a fresh TCP handshake for each of them, through a relay when the device is a
/// phone away from home, while the sessions before it stayed alive with sockets nobody would reuse.
/// Streams keep sessions of their own: they hold their connections for hours, and in a pool shared
/// with every short request they would take the slots the reads wait for.
enum SessionPool {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var sessions: [ConnectionPolicy: URLSession] = [:]
    #if !canImport(FoundationNetworking)
        nonisolated(unsafe) private static var largeSessions: [ConnectionPolicy: URLSession] = [:]
    #endif

    /// Connections for the pieces of a file, apart from everything else.
    static let pieces: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 600
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    static func session(for policy: ConnectionPolicy) -> URLSession {
        lock.withLock {
            if let existing = sessions[policy] { return existing }
            let made = URLSession(configuration: configuration(for: policy))
            sessions[policy] = made
            return made
        }
    }

    #if !canImport(FoundationNetworking)
        /// The pool transcript reads share: the same deadlines as every other read, except that
        /// the whole body may take ``ConnectionPolicy/transcriptTimeout`` to arrive.
        static func largeSession(for policy: ConnectionPolicy) -> URLSession {
            lock.withLock {
                if let existing = largeSessions[policy] { return existing }
                let made = URLSession(configuration: largeConfiguration(for: policy))
                largeSessions[policy] = made
                return made
            }
        }

        private static func largeConfiguration(
            for policy: ConnectionPolicy
        ) -> URLSessionConfiguration {
            let configuration = configuration(for: policy)
            configuration.timeoutIntervalForResource =
                ConnectionPolicy.transcriptTimeout.timeInterval
            return configuration
        }
    #endif

    /// Eight connections to a host rather than four, because the four used to be per backend and
    /// are now shared by every backend reaching that host: a chat opening fires five reads at once
    /// while the list, the quotas and the health check are still asking theirs.
    private static func configuration(for policy: ConnectionPolicy) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = policy.requestTimeout.timeInterval
        configuration.timeoutIntervalForResource = policy.resourceTimeout.timeInterval
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        #if !canImport(FoundationNetworking)
            configuration.waitsForConnectivity = true
        #endif
        return configuration
    }
}
