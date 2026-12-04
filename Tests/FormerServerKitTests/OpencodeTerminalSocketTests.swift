#if !canImport(Darwin)
    import Foundation
    import FoundationNetworking
    import NIOCore
    import NIOEmbedded
    import NIOPosix
    import NIOWebSocket
    import Testing

    @testable import FormerServerKit

    /// The frames a pty's socket carries, on the link that speaks the protocol itself: a terminal
    /// is a byte stream, so a frame is handed over as the bytes the server wrote, whether or not
    /// they are text, and a message the server cut in two is put back together first.
    @Suite struct TerminalSocketBytesTests {
        private func socket(_ inbox: TerminalInbox) throws -> EmbeddedChannel {
            let channel = EmbeddedChannel(
                handlers: [
                    ByteToMessageHandler(WebSocketFrameDecoder(maxFrameSize: 8 << 20)),
                    NIOWebSocketFrameAggregator(
                        minNonFinalFragmentSize: 1, maxAccumulatedFrameCount: 512,
                        maxAccumulatedFrameSize: 8 << 20),
                    TerminalFrameHandler(inbox: inbox, signals: SocketSignals()),
                ])
            try channel.connect(to: SocketAddress(ipAddress: "127.0.0.1", port: 0))
            return channel
        }

        private func write(_ bytes: [UInt8], to channel: EmbeddedChannel) throws {
            var buffer = channel.allocator.buffer(capacity: bytes.count)
            buffer.writeBytes(bytes)
            try channel.writeInbound(buffer)
        }

        /// A pty's replay can end between two bytes of a character. Foundation's Linux socket fails
        /// the transfer on such a frame and then traps the process; this link hands the bytes over.
        @Test func aTextFrameThatIsNotUTF8ArrivesAsItsBytes() async throws {
            let inbox = TerminalInbox()
            let channel = try socket(inbox)
            try write([0x81, 0x04, 0xE2, 0x82, 0x41, 0x42], to: channel)
            #expect(try await inbox.next() == .text(Data([0xE2, 0x82, 0x41, 0x42])))
        }

        @Test func aMessageCutBetweenTwoFramesArrivesWhole() async throws {
            let inbox = TerminalInbox()
            let channel = try socket(inbox)
            try write([0x01, 0x02, 0xE2, 0x82], to: channel)
            try write([0x80, 0x02, 0xAC, 0x41], to: channel)
            #expect(try await inbox.next() == .text(Data([0xE2, 0x82, 0xAC, 0x41])))
        }

        /// A frame bigger than one read of the socket arrives whole: the decoder counts frames, not
        /// reads, so a character cut between two reads of the wire is still one character.
        @Test func aFrameLargerThanOneReadArrivesWhole() async throws {
            let inbox = TerminalInbox()
            let channel = try socket(inbox)
            let payload = Data(String(repeating: "€", count: 40_000).utf8)
            var frame = [UInt8(0x81)]
            let count = payload.count
            frame += [0x7F, UInt8((count >> 56) & 0xFF), UInt8((count >> 48) & 0xFF),
                      UInt8((count >> 40) & 0xFF), UInt8((count >> 32) & 0xFF),
                      UInt8((count >> 24) & 0xFF), UInt8((count >> 16) & 0xFF),
                      UInt8((count >> 8) & 0xFF), UInt8(count & 0xFF)]
            frame += Array(payload)
            for start in stride(from: 0, to: frame.count, by: 1000) {
                try write(Array(frame[start..<min(start + 1000, frame.count)]), to: channel)
            }
            #expect(try await inbox.next() == .text(payload))
        }

        @Test func theReplayEndsWithABinaryFrame() async throws {
            let inbox = TerminalInbox()
            let channel = try socket(inbox)
            let meta = Data([0]) + Data(#"{"cursor":262}"#.utf8)
            try write([0x82, UInt8(meta.count)] + Array(meta), to: channel)
            let frame = try await inbox.next()
            #expect(frame == .binary(meta))
            #expect(OpencodeTerminalReader.metaCursor(frame.bytes) == 262)
        }

        @Test func aPingIsAnsweredWithItsOwnPayload() async throws {
            let inbox = TerminalInbox()
            let channel = try socket(inbox)
            try write([0x89, 0x02, 0x68, 0x69], to: channel)
            let pong = try #require(try channel.readOutbound(as: WebSocketFrame.self))
            #expect(pong.opcode == .pong)
            #expect(Data(pong.data.readableBytesView) == Data("hi".utf8))
        }

        @Test func aClosedSocketTellsTheReader() async throws {
            let inbox = TerminalInbox()
            let channel = try socket(inbox)
            try write([0x88, 0x00], to: channel)
            await #expect(throws: (any Error).self) { try await inbox.next() }
        }
    }

    /// A socket opened on a server that answers the upgrade and then writes whatever it was given,
    /// in the same breath: opencode sends its replay behind the `101`, and a pty's bytes need not be
    /// text.
    @Suite struct TerminalSocketWireTests {
        @Test func aReplayThatIsNotTextIsStillRead() async throws {
            let meta = Data([0]) + Data(#"{"cursor":5}"#.utf8)
            let reply = Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n".utf8)
                + Data([0x81, 0x03, 0xE2, 0x82, 0x41])
                + Data([0x01, 0x02, 0xE2, 0x82])
                + Data([0x80, 0x01, 0xAC])
                + Data([0x82, UInt8(meta.count)]) + meta
            let server = try RawWebSocketServer(reply: reply)
            defer { server.close() }
            let request = URLRequest(url: try #require(URL(string: "ws://127.0.0.1:\(server.port)/api/pty/x/connect")))
            let socket = NIOTerminalSocket(request: request)
            defer { socket.close() }
            try await socket.start()
            #expect(try await socket.receive() == .text(Data([0xE2, 0x82, 0x41])))
            #expect(try await socket.receive() == .text(Data([0xE2, 0x82, 0xAC])))
            #expect(try await socket.receive() == .binary(meta))
        }

        @Test func aRefusalIsAnError() async throws {
            let server = try RawWebSocketServer(
                reply: Data("HTTP/1.1 404 Not Found\r\ncontent-length: 0\r\n\r\n".utf8))
            defer { server.close() }
            let request = URLRequest(url: try #require(URL(string: "ws://127.0.0.1:\(server.port)/api/pty/x/connect")))
            let socket = NIOTerminalSocket(request: request)
            defer { socket.close() }
            await #expect(throws: (any Error).self) { try await socket.start() }
        }
    }

    /// Answers the first request with `reply` and holds the socket open.
    private final class RawWebSocketServer {
        let port: Int
        private let group: MultiThreadedEventLoopGroup
        private let channel: Channel

        init(reply: Data) throws {
            let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
            let channel = try ServerBootstrap(group: group)
                .childChannelInitializer { channel in
                    channel.pipeline.addHandler(Replier(reply: reply))
                }
                .bind(host: "127.0.0.1", port: 0)
                .wait()
            self.group = group
            self.channel = channel
            port = channel.localAddress?.port ?? 0
        }

        func close() {
            channel.close(promise: nil)
            try? group.syncShutdownGracefully()
        }

        private final class Replier: ChannelInboundHandler {
            typealias InboundIn = ByteBuffer
            typealias OutboundOut = ByteBuffer

            private let reply: Data
            private var answered = false

            init(reply: Data) {
                self.reply = reply
            }

            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                guard !answered else { return }
                let request = unwrapInboundIn(data)
                guard request.readableBytesView.contains(where: { $0 == UInt8(ascii: "\n") }) else { return }
                answered = true
                var buffer = context.channel.allocator.buffer(capacity: reply.count)
                buffer.writeBytes(reply)
                context.writeAndFlush(wrapOutboundOut(buffer), promise: nil)
            }
        }
    }
#endif
