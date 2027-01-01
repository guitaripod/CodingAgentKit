import Foundation
import Testing

@testable import PairingKit

@Suite("A computer calls a waiting phone")
struct PairingCallTests {
    private let named = PairingLink(host: "studio.tail1234.ts.net", port: 4098, agent: .claude, name: "Studio")!
    private let here = "100.101.102.103"

    private func read(_ link: PairingLink, from caller: String, resolving: [String: [String]] = [:]) -> PairingLink? {
        PairingCall.link(in: PairingCall.line(for: link)!, from: caller) { resolving[$0] ?? [] }
    }

    @Test("a name that leads back to the caller is kept")
    func keepsTheName() {
        #expect(read(named, from: here, resolving: [named.host: [here]]) == named)
    }

    @Test("a name that leads elsewhere, or nowhere, gives way to the caller's own address")
    func goesByTheCaller() {
        for resolving in [[:], [named.host: ["100.64.0.9"]]] {
            let link = read(named, from: here, resolving: resolving)
            #expect(link?.host == here)
            #expect(link?.port == 4098)
            #expect(link?.name == "Studio")
        }
    }

    @Test("the address is read however the socket writes it", arguments: [
        "100.101.102.103", "::ffff:100.101.102.103", "100.101.102.103%utun4",
    ])
    func readsTheSocketsAddress(_ caller: String) {
        #expect(read(named, from: caller)?.host == here)
    }

    @Test("an IPv6 caller is named by its tailnet address")
    func takesIPv6() {
        #expect(read(named, from: "fd7a:115c:a1e0::1234:5678%utun4")?.host == "fd7a:115c:a1e0::1234:5678")
    }

    @Test("nobody off the tailnet is heard", arguments: ["192.168.1.20", "10.0.0.4", "127.0.0.1", "fe80::1%en0", "", "studio"])
    func refusesOtherNetworks(_ caller: String) {
        #expect(read(named, from: caller, resolving: [named.host: [caller]]) == nil)
    }

    @Test("a password is neither sent nor taken")
    func refusesAKey() {
        let keyed = PairingLink(host: here, port: 4098, agent: .claude, key: "hunter2")!
        #expect(PairingCall.line(for: keyed) == nil)
        let line = Data((keyed.url.absoluteString + "\n").utf8)
        #expect(PairingCall.link(in: line, from: here) { _ in [] } == nil)
    }

    @Test("half a line, a long line and noise are nothing")
    func refusesNoise() {
        let whole = PairingCall.line(for: named)!
        #expect(!PairingCall.isWhole(whole.dropLast()))
        #expect(PairingCall.isWhole(whole))
        for noise in [whole.dropLast(), Data("GET / HTTP/1.1\r\n\r\n".utf8), Data([0xFF, 0xFE, 0x0A]), Data("\n".utf8)] {
            #expect(PairingCall.link(in: noise, from: here) { _ in [] } == nil)
        }
        let long = Data(repeating: 0x61, count: PairingCall.maxLength) + Data("\n".utf8)
        #expect(PairingCall.link(in: long, from: here) { _ in [] } == nil)
    }

    @Test("a line cut from a longer buffer reads the same")
    func readsASlice() {
        let padded = Data("xx".utf8) + PairingCall.line(for: named)!
        #expect(PairingCall.link(in: padded.dropFirst(2), from: here) { _ in [] }?.host == here)
    }

    @Test("an answer survives the wire, and anything else is none")
    func answers() {
        for answer in PairingCall.Answer.allCases { #expect(PairingCall.Answer(line: answer.line) == answer) }
        #expect(PairingCall.Answer(line: Data("HTTP/1.1 400 Bad Request".utf8)) == nil)
        #expect(PairingCall.Answer(line: Data()) == nil)
    }
}
