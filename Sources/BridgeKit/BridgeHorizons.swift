import AgentCore
import Foundation

private struct BRHorizonDraftRequest: Encodable {
    let text: String
    let directory: String?
    let timeZone: String
}

private struct BRHorizonTrialRequest: Encodable {
    let measure: HorizonMeasure
    let directory: String?
}

private struct BRHorizonWord: Encodable {
    let text: String
    let wake: Bool?
}

private struct BRHorizonAnswer: Encodable {
    let answer: String
}

extension BridgeBackend: MachineHorizons {
    public func machineHorizons() async throws -> [MachineHorizon]? {
        do {
            let data = try await http.send(builder.request(.get, "/horizons"))
            return try BridgeCoding.decoder.decode([BRLenient<MachineHorizon>].self, from: data).compactMap(\.value)
        } catch AgentError.http(let status, _) where status == 404 {
            return nil
        }
    }

    public func machineHorizon(_ id: String) async throws -> MachineHorizon {
        try await horizon(.get, id)
    }

    public func createHorizon(_ draft: HorizonDraft) async throws -> MachineHorizon {
        var draft = draft
        draft.timeZone = draft.timeZone ?? TimeZone.current.identifier
        let data = try await http.send(
            builder.request(.post, "/horizons", body: try BridgeCoding.encoder.encode(draft)))
        return try BridgeCoding.decoder.decode(MachineHorizon.self, from: data)
    }

    public func updateHorizon(_ id: String, _ change: HorizonChange) async throws -> MachineHorizon {
        try await horizon(.patch, id, body: try BridgeCoding.encoder.encode(change))
    }

    public func deleteHorizon(_ id: String) async throws {
        _ = try await http.send(builder.request(.delete, "/horizons/\(Self.horizonPath(id))"))
    }

    /// An agent reads the folder before it writes the draft, so the answer may take minutes.
    public func draftHorizon(_ text: String, directory: String?) async throws -> HorizonDraft {
        let body = try BridgeCoding.encoder.encode(
            BRHorizonDraftRequest(text: text, directory: directory, timeZone: TimeZone.current.identifier))
        let data = try await http.sendLarge(
            builder.request(.post, "/horizons/draft", body: body), timeout: ConnectionPolicy.transcriptTimeout)
        return try BridgeCoding.decoder.decode(HorizonDraft.self, from: data)
    }

    public func tryHorizonMeasure(_ measure: HorizonMeasure, directory: String?) async throws -> HorizonTrial {
        let body = try BridgeCoding.encoder.encode(BRHorizonTrialRequest(measure: measure, directory: directory))
        let data = try await http.sendLarge(
            builder.request(.post, "/horizons/measure", body: body), timeout: ConnectionPolicy.transcriptTimeout)
        return try BridgeCoding.decoder.decode(HorizonTrial.self, from: data)
    }

    public func horizonRounds(_ id: String) async throws -> [HorizonRound] {
        let data = try await http.send(builder.request(.get, "/horizons/\(Self.horizonPath(id))/rounds"))
        return try BridgeCoding.decoder.decode([BRLenient<HorizonRound>].self, from: data).compactMap(\.value)
    }

    public func horizonNotebook(_ id: String) async throws -> HorizonNotebook {
        let data = try await http.send(builder.request(.get, "/horizons/\(Self.horizonPath(id))/notebook"))
        return try BridgeCoding.decoder.decode(HorizonNotebook.self, from: data)
    }

    public func wakeHorizon(_ id: String) async throws -> MachineHorizon {
        try await horizon(.post, id, "/wake")
    }

    public func measureHorizon(_ id: String) async throws -> MachineHorizon {
        let data = try await http.sendLarge(
            builder.request(.post, "/horizons/\(Self.horizonPath(id))/measure"),
            timeout: ConnectionPolicy.transcriptTimeout)
        return try BridgeCoding.decoder.decode(MachineHorizon.self, from: data)
    }

    public func tellHorizon(_ id: String, _ text: String, wake: Bool) async throws -> MachineHorizon {
        try await horizon(
            .post, id, "/notes", body: try BridgeCoding.encoder.encode(BRHorizonWord(text: text, wake: wake ? true : nil)))
    }

    public func untellHorizon(_ id: String, note: String) async throws -> MachineHorizon {
        try await horizon(.delete, id, "/notes/\(Self.horizonPath(note))")
    }

    public func answerHorizon(_ id: String, ask: String, _ answer: String) async throws -> MachineHorizon {
        try await horizon(
            .post, id, "/asks/\(Self.horizonPath(ask))",
            body: try BridgeCoding.encoder.encode(BRHorizonAnswer(answer: answer)))
    }

    private func horizon(_ method: HTTPMethod, _ id: String, _ rest: String = "", body: Data? = nil) async throws
        -> MachineHorizon
    {
        let data = try await http.send(
            builder.request(method, "/horizons/\(Self.horizonPath(id))\(rest)", body: body))
        return try BridgeCoding.decoder.decode(MachineHorizon.self, from: data)
    }

    private static func horizonPath(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/")))
            ?? id
    }
}
