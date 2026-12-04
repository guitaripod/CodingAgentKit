import ArgumentParser
import CodingAgentKit
import Foundation

struct ConnectionOptions: ParsableArguments {
    @Option(name: .long, help: "The bridge's address. Default: BRIDGE_HOST, then http://127.0.0.1:4098.")
    var host: String?

    @Option(
        name: .long,
        help:
            "The bridge's password. Prefer the BRIDGE_PASSWORD or CODEAGENT_PASSWORD env var: a value passed here is visible to other processes via ps and saved in shell history."
    )
    var password: String?

    func makeBackend() throws -> any CodingAgentBackend {
        BridgeBackend(config: ServerConfig(baseURL: try resolvedURL(), credentials: credentials()))
    }

    func resolvedURL() throws -> URL {
        let string = host ?? ProcessInfo.processInfo.environment["BRIDGE_HOST"] ?? "http://127.0.0.1:4098"
        guard let url = URL(string: string) else {
            throw ValidationError("Invalid URL: \(string)")
        }
        return url
    }

    /// An explicit `--password` wins, then `BRIDGE_PASSWORD`, then `CODEAGENT_PASSWORD`. The
    /// env vars are preferred because argv is world-readable via ps and procfs and is recorded in
    /// shell history, whereas an env var is not.
    func credentials() -> BasicCredentials? {
        let environment = ProcessInfo.processInfo.environment
        return (password ?? environment["BRIDGE_PASSWORD"] ?? environment["CODEAGENT_PASSWORD"])
            .map { BasicCredentials(username: "claude", password: $0) }
    }
}
