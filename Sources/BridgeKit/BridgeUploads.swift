import AgentCore
import Foundation

extension BridgeBackend: UploadingBackend {
    public var uploadPlace: String { builder.config.baseURL.absoluteString }

    private struct Opening: Encodable {
        let name: String
        let mime: String
        let size: Int
    }

    public func openUpload(name: String, mime: String, size: Int) async throws -> UploadTicket {
        let body = try BridgeCoding.encoder.encode(Opening(name: name, mime: mime, size: size))
        return try BridgeCoding.decoder.decode(
            UploadTicket.self, from: await http.sendPiece(builder.request(.post, "/uploads", body: body)))
    }

    public func uploadTicket(_ id: String) async throws -> UploadTicket {
        try BridgeCoding.decoder.decode(
            UploadTicket.self, from: await http.sendPiece(builder.request(.get, "/uploads/\(id)")))
    }

    public func upload(_ bytes: Data, chunk: Int, of id: String) async throws {
        var request = try builder.request(.put, "/uploads/\(id)/\(chunk)")
        request.httpBody = bytes
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        _ = try await http.sendPiece(request)
    }

    public func dropUpload(_ id: String) async {
        guard let request = try? builder.request(.delete, "/uploads/\(id)") else { return }
        _ = try? await http.sendPiece(request)
    }

    /// Posts a message with its attachments: small ones inside it, and a file the desk carries by the
    /// name the server knows it under, once all of it is there. The server answers when it has read a
    /// video for the agent, so such a post is given longer. An upload the server no longer has, because
    /// a day went by or an earlier try of this message took it, is sent again once.
    func posting(
        _ attachments: [PromptAttachment], to path: String, body: ([BRSendAttachment]?) -> some Encodable
    ) async throws -> Data {
        let carried = attachments.compactMap(\.carriedID)
        let wired = try await wire(attachments)
        let request = try builder.request(
            .post, path, body: BridgeCoding.encoder.encode(body(wired.isEmpty ? nil : wired)))
        guard !carried.isEmpty else { return try await http.send(request) }
        do {
            return try await http.send(request, timeout: .seconds(100))
        } catch AgentError.http(410, _) {
            for id in carried { await UploadDesk.shared.forget(id, on: self) }
            let again = try await wire(attachments)
            return try await http.send(
                builder.request(.post, path, body: BridgeCoding.encoder.encode(body(again))), timeout: .seconds(100))
        }
    }

    private func wire(_ attachments: [PromptAttachment]) async throws -> [BRSendAttachment] {
        var wired: [BRSendAttachment] = []
        for attachment in attachments {
            if let id = attachment.carriedID {
                let landed = try await UploadDesk.shared.landed(id, on: self)
                wired.append(
                    BRSendAttachment(
                        mime: attachment.mime, filename: attachment.filename, upload: landed.upload,
                        words: landed.words))
            } else if let data = attachment.data, !data.isEmpty {
                wired.append(
                    BRSendAttachment(
                        mime: attachment.mime, filename: attachment.filename,
                        dataBase64: data.base64EncodedString()))
            }
        }
        return wired
    }
}
