import AgentCore
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

#if !canImport(Darwin)
    import NIOCore
    import NIOPosix
    import NIOSSL
    import NIOWebSocket
#endif

/// One message a pty's socket carried, in the opcode the server sent it under: the shell's output
/// arrives as text, and the frame that closes a replay is binary.
enum TerminalSocketFrame: Equatable {
    case text(Data)
    case binary(Data)

    var bytes: Data {
        switch self {
        case .text(let bytes), .binary(let bytes): return bytes
        }
    }
}

/// The socket a pty is read on.
///
/// A terminal is a byte stream, and the two Foundations disagree about whether a socket may carry
/// one. On Apple platforms `URLSessionWebSocketTask` does. On Linux it decodes every text frame as
/// UTF-8 and, when a frame is not — which a pty's output is free to be, and which a replay cut
/// between two bytes of a character produces — it fails the transfer from inside libcurl's
/// callback, and that failure calls back into the multi handle, so the process dies in
/// `MultiHandle.performAction` with `CURLM_RECURSIVE_API_CALL`. The Linux link therefore speaks the
/// protocol itself and hands the reader the frame's bytes untouched.
protocol TerminalSocket: Sendable {
    /// Connects and opens the upgrade, returning once the server has agreed to it.
    func start() async throws
    /// The next message the server sent, or a throw when the socket is gone.
    func receive() async throws -> TerminalSocketFrame
    /// Writes a frame the server reads as UTF-8.
    func sendText(_ text: String) async throws
    /// Whether the server answers a ping within fifteen seconds.
    func answered() async -> Bool
    /// Drops the socket without waiting for the server.
    func close()
}

enum TerminalSocketFactory {
    static func make(_ request: URLRequest) -> any TerminalSocket {
        #if canImport(Darwin)
            return FoundationTerminalSocket(request: request)
        #else
            return NIOTerminalSocket(request: request)
        #endif
    }
}

/// Whether a pong came back, written from the socket's thread and read from the pinger's.
final class SocketSignals: @unchecked Sendable {
    private let lock = NSLock()
    private var answered = false

    func reset() { lock.withLock { answered = false } }
    func heard() { lock.withLock { answered = true } }
    var isHeard: Bool { lock.withLock { answered } }
}

#if canImport(Darwin)
    /// Foundation's own socket, which is sound on Apple platforms.
    private final class FoundationTerminalSocket: TerminalSocket, @unchecked Sendable {
        private let socket: URLSessionWebSocketTask
        private let signals = SocketSignals()

        init(request: URLRequest) {
            socket = URLSession.shared.webSocketTask(with: request)
        }

        func start() async throws {
            socket.resume()
        }

        func receive() async throws -> TerminalSocketFrame {
            switch try await socket.receive() {
            case .string(let text): return .text(Data(text.utf8))
            case .data(let data): return .binary(data)
            @unknown default: return .binary(Data())
            }
        }

        func sendText(_ text: String) async throws {
            try await socket.send(.string(text))
        }

        func answered() async -> Bool {
            signals.reset()
            socket.sendPing { error in if error == nil { self.signals.heard() } }
            try? await Task.sleep(for: .seconds(15))
            return signals.isHeard
        }

        func close() {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
#endif

#if !canImport(Darwin)
    /// The pty's socket spoken over swift-nio, in bytes.
    ///
    /// The handshake is the ordinary HTTP upgrade, written and read here so that the bytes which
    /// arrive behind the server's `101` — opencode sends the whole replay in the same breath — are
    /// handed to the frame decoder instead of being dropped with the HTTP one. What follows is a
    /// frame's payload given to the reader as the server wrote it, whatever it holds. A message the
    /// server fragments is put back together first, so a character cut between two frames arrives
    /// whole.
    final class NIOTerminalSocket: TerminalSocket, @unchecked Sendable {
        /// The largest frame the server may send: opencode replays a whole screen in one frame.
        static let frameLimit = 8 << 20

        private let request: URLRequest
        private let signals = SocketSignals()
        private let lock = NSLock()
        private var group: MultiThreadedEventLoopGroup?
        private var channel: Channel?
        private var inbox: TerminalInbox?
        private var opener: CheckedContinuation<Void, Error>?
        private var outcome: Result<Void, Error>?

        init(request: URLRequest) {
            self.request = request
        }

        func start() async throws {
            guard let url = request.url, let host = url.host, !host.isEmpty else {
                throw AgentError.invalidURL(request.url?.absoluteString ?? "")
            }
            let secure = url.scheme == "wss"
            let port = url.port ?? (secure ? 443 : 80)
            let tls: NIOSSLContext?
            if secure {
                tls = try NIOSSLContext(configuration: .clientDefault)
            } else {
                tls = nil
            }
            let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
            let inbox = TerminalInbox()
            let handshake = TerminalHandshake(
                url: url, host: host, headers: request.allHTTPHeaderFields ?? [:],
                inbox: inbox, signals: signals,
                settled: { [weak self] in self?.resolve($0) })
            let bootstrap = ClientBootstrap(group: group)
                .channelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
                .channelInitializer { channel in
                    guard let tls else {
                        return channel.pipeline.addHandler(handshake)
                    }
                    do {
                        return channel.pipeline.addHandler(
                            try NIOSSLClientHandler(context: tls, serverHostname: host)
                        ).flatMap { channel.pipeline.addHandler(handshake) }
                    } catch {
                        return channel.eventLoop.makeFailedFuture(error)
                    }
                }
            lock.withLock {
                self.group = group
                self.inbox = inbox
            }
            do {
                let channel = try await bootstrap.connect(host: host, port: port).get()
                channel.closeFuture.whenComplete { [weak self] _ in
                    self?.resolve(.failure(AgentError.connection("The terminal's socket closed.")))
                }
                lock.withLock { self.channel = channel }
            } catch {
                close()
                throw AgentError.connection("The terminal's socket could not be opened: \(error)")
            }
            try await opened()
        }

        func receive() async throws -> TerminalSocketFrame {
            guard let inbox = lock.withLock({ self.inbox }) else {
                throw AgentError.connection("The terminal is not connected.")
            }
            return try await inbox.next()
        }

        func sendText(_ text: String) async throws {
            guard let channel = lock.withLock({ self.channel }) else {
                throw AgentError.connection("The terminal is reconnecting.")
            }
            var buffer = channel.allocator.buffer(capacity: text.utf8.count)
            buffer.writeString(text)
            do {
                try await channel.writeAndFlush(
                    WebSocketFrame(fin: true, opcode: .text, maskKey: .random(), data: buffer)
                ).get()
            } catch {
                throw AgentError.connection("The terminal is reconnecting.")
            }
        }

        func answered() async -> Bool {
            guard let channel = lock.withLock({ self.channel }) else { return false }
            signals.reset()
            do {
                try await channel.writeAndFlush(
                    WebSocketFrame(
                        fin: true, opcode: .ping, maskKey: .random(),
                        data: channel.allocator.buffer(capacity: 0))
                ).get()
            } catch {
                return false
            }
            try? await Task.sleep(for: .seconds(15))
            return signals.isHeard
        }

        func close() {
            let (channel, group, inbox) = lock.withLock {
                () -> (Channel?, MultiThreadedEventLoopGroup?, TerminalInbox?) in
                let held = (self.channel, self.group, self.inbox)
                self.channel = nil
                self.group = nil
                self.inbox = nil
                return held
            }
            resolve(.failure(AgentError.connection("The terminal's socket closed.")))
            inbox?.finish(AgentError.connection("The terminal's socket closed."))
            channel?.close(promise: nil)
            if let group {
                Task.detached { try? await group.shutdownGracefully() }
            }
        }

        /// Waits for the server's agreement, whether it came before this call or after it.
        private func opened() async throws {
            let settled = lock.withLock { self.outcome }
            if let settled { return try settled.get() }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let settled = lock.withLock { () -> Result<Void, Error>? in
                    if let outcome = self.outcome { return outcome }
                    self.opener = continuation
                    return nil
                }
                guard let settled else { return }
                continuation.resume(with: settled)
            }
        }

        private func resolve(_ result: Result<Void, Error>) {
            let held = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard self.outcome == nil else { return nil }
                self.outcome = result
                let continuation = self.opener
                self.opener = nil
                return continuation
            }
            guard let held else { return }
            held.resume(with: result)
        }
    }

    /// The messages the server sent that the reader has not taken yet, filled from the socket's
    /// thread and emptied by the reader, one at a time.
    final class TerminalInbox: @unchecked Sendable {
        private let lock = NSLock()
        private var frames: [TerminalSocketFrame] = []
        private var waiter: CheckedContinuation<TerminalSocketFrame, Error>?
        private var failure: Error?
        private var finished = false

        func push(_ frame: TerminalSocketFrame) {
            let waiting = lock.withLock { () -> CheckedContinuation<TerminalSocketFrame, Error>? in
                guard !finished else { return nil }
                guard let waiter else {
                    frames.append(frame)
                    return nil
                }
                self.waiter = nil
                return waiter
            }
            waiting?.resume(returning: frame)
        }

        func finish(_ error: Error? = nil) {
            let (waiting, failure) = lock.withLock {
                () -> (CheckedContinuation<TerminalSocketFrame, Error>?, Error) in
                let failure = error ?? AgentError.connection("The terminal's socket closed.")
                guard !finished else { return (nil, failure) }
                finished = true
                self.failure = failure
                let waiter = self.waiter
                self.waiter = nil
                return (waiter, failure)
            }
            waiting?.resume(throwing: failure)
        }

        func next() async throws -> TerminalSocketFrame {
            if let taken = take() { return try taken.get() }
            return try await withCheckedThrowingContinuation { continuation in
                let taken = lock.withLock { () -> Result<TerminalSocketFrame, Error>? in
                    if let immediate = self.ready() { return immediate }
                    waiter = continuation
                    return nil
                }
                if let taken { continuation.resume(with: taken) }
            }
        }

        private func take() -> Result<TerminalSocketFrame, Error>? {
            lock.withLock { ready() }
        }

        private func ready() -> Result<TerminalSocketFrame, Error>? {
            if !frames.isEmpty { return .success(frames.removeFirst()) }
            if let failure { return .failure(failure) }
            if finished { return .failure(AgentError.connection("The terminal's socket closed.")) }
            return nil
        }
    }

    /// Writes the upgrade request once the channel is up, and turns the answer into a socket: the
    /// server's `101` is checked, the frame handlers take the pipeline's place, and whatever arrived
    /// behind the answer is read as frames.
    final class TerminalHandshake: ChannelInboundHandler, RemovableChannelHandler {
        typealias InboundIn = ByteBuffer
        typealias OutboundOut = ByteBuffer

        private static let headerEnd = Data("\r\n\r\n".utf8)

        private let request: ByteBuffer
        private let inbox: TerminalInbox
        private let signals: SocketSignals
        private let settled: @Sendable (Result<Void, Error>) -> Void
        private var answer = ByteBufferAllocator().buffer(capacity: 0)
        private var upgraded = false

        init(
            url: URL, host: String, headers: [String: String], inbox: TerminalInbox,
            signals: SocketSignals, settled: @escaping @Sendable (Result<Void, Error>) -> Void
        ) {
            self.request = Self.request(url: url, host: host, headers: headers)
            self.inbox = inbox
            self.signals = signals
            self.settled = settled
        }

        func channelActive(context: ChannelHandlerContext) {
            var request = self.request
            context.writeAndFlush(wrapOutboundOut(request), promise: nil)
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            guard !upgraded else {
                context.fireChannelRead(data)
                return
            }
            var bytes = unwrapInboundIn(data)
            answer.writeBuffer(&bytes)
            guard let end = Self.end(of: answer) else { return }
            let head = String(decoding: answer.readableBytesView.prefix(end), as: UTF8.self)
            guard let status = head.split(separator: "\r\n").first, status.contains(" 101") else {
                let refusal = head.split(separator: "\r\n").first.map(String.init) ?? "no answer"
                fail(context, AgentError.connection("The terminal's socket was refused: \(refusal)"))
                return
            }
            let remainder = answer.readableBytes - end
            let leftover =
                remainder > 0
                ? answer.getSlice(at: answer.readerIndex + end, length: remainder)
                : nil
            upgraded = true
            do {
                try context.pipeline.syncOperations.addHandlers([
                    WebSocketFrameEncoder(),
                    ByteToMessageHandler(
                        WebSocketFrameDecoder(maxFrameSize: NIOTerminalSocket.frameLimit)),
                    WebSocketProtocolErrorHandler(isServer: false),
                    NIOWebSocketFrameAggregator(
                        minNonFinalFragmentSize: 1, maxAccumulatedFrameCount: 512,
                        maxAccumulatedFrameSize: NIOTerminalSocket.frameLimit),
                    TerminalFrameHandler(inbox: inbox, signals: signals),
                ])
            } catch {
                fail(context, error)
                return
            }
            if let leftover { context.fireChannelRead(NIOAny(leftover)) }
            context.pipeline.syncOperations.removeHandler(self, promise: nil)
            settled(.success(()))
        }

        func channelInactive(context: ChannelHandlerContext) {
            inbox.finish()
            guard !upgraded else { return }
            settled(.failure(AgentError.connection("The terminal's socket closed.")))
        }

        func errorCaught(context: ChannelHandlerContext, error: Error) {
            fail(context, error)
        }

        private func fail(_ context: ChannelHandlerContext, _ error: Error) {
            inbox.finish(error)
            settled(.failure(error))
            context.close(promise: nil)
        }

        private static func end(of buffer: ByteBuffer) -> Int? {
            let marker = Array(headerEnd)
            var matched = 0
            var position = 0
            for byte in buffer.readableBytesView {
                if byte == marker[matched] {
                    matched += 1
                    if matched == marker.count { return position + 1 }
                } else {
                    matched = byte == marker[0] ? 1 : 0
                }
                position += 1
            }
            return nil
        }

        private static func request(url: URL, host: String, headers: [String: String]) -> ByteBuffer {
            var lines = ["GET \(target(of: url)) HTTP/1.1"]
            lines.append("Host: \(url.port.map { "\(host):\($0)" } ?? host)")
            lines.append("Upgrade: websocket")
            lines.append("Connection: Upgrade")
            lines.append("Sec-WebSocket-Key: \(WebSocketClientKey.make())")
            lines.append("Sec-WebSocket-Version: 13")
            for (name, value) in headers.sorted(by: { $0.key < $1.key })
            where !["host", "upgrade", "connection"].contains(name.lowercased()) {
                lines.append("\(name): \(value)")
            }
            var buffer = ByteBufferAllocator().buffer(capacity: 0)
            buffer.writeString(lines.joined(separator: "\r\n") + "\r\n\r\n")
            return buffer
        }

        private static func target(of url: URL) -> String {
            let path = url.path.isEmpty ? "/" : url.path
            return url.query.map { "\(path)?\($0)" } ?? path
        }
    }

    /// The sixteen random bytes RFC 6455 asks a client to name its socket with, in base64.
    enum WebSocketClientKey {
        static func make() -> String {
            let bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max) }
            return Data(bytes).base64EncodedString()
        }
    }

    /// Hands each message to the reader as bytes, and answers the server's pings.
    final class TerminalFrameHandler: ChannelInboundHandler, Sendable {

        typealias InboundIn = WebSocketFrame
        typealias OutboundOut = WebSocketFrame

        private let inbox: TerminalInbox
        private let signals: SocketSignals

        init(inbox: TerminalInbox, signals: SocketSignals) {
            self.inbox = inbox
            self.signals = signals
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let frame = unwrapInboundIn(data)
            switch frame.opcode {
            case .text:
                inbox.push(.text(Data(frame.unmaskedData.readableBytesView)))
            case .binary:
                inbox.push(.binary(Data(frame.unmaskedData.readableBytesView)))
            case .ping:
                context.writeAndFlush(
                    wrapOutboundOut(
                        WebSocketFrame(
                            fin: true, opcode: .pong, maskKey: .random(), data: frame.unmaskedData)),
                    promise: nil)
            case .pong:
                signals.heard()
            case .connectionClose:
                inbox.finish()
                context.close(promise: nil)
            default:
                break
            }
        }

        func errorCaught(context: ChannelHandlerContext, error: Error) {
            inbox.finish(error)
            context.close(promise: nil)
        }

        func channelInactive(context: ChannelHandlerContext) {
            inbox.finish()
        }
    }
#endif
