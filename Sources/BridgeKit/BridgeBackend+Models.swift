import AgentCore
import Foundation

/// A bridge makes a model ready with the Blender on its own machine (`POST /files/model`) and
/// answers with tickets for what it made. The address's revision goes along, so a model an agent has
/// since made again is shown as it stood when it was spoken of.
extension BridgeBackend: ModelViewingBackend {
    public func modelView(for file: FileReference, format: ModelFormat, again: Bool) async throws -> ModelView? {
        guard let path = ServerFile.path(of: file) ?? file.path else { return nil }
        let body = try BridgeCoding.encoder.encode(
            BRModelRequest(path: path, rev: ServerFile.revision(of: file), format: format.rawValue, again: again ? true : nil))
        let data: Data
        do {
            data = try await http.send(builder.request(.post, "/files/model", body: body), timeout: .seconds(300))
        } catch AgentError.http(let status, let body) {
            if Self.predatesTickets(status, body) { return nil }
            guard status == 422 else { throw AgentError.http(status: status, body: body) }
            let said = try? BridgeCoding.decoder.decode(BRModelRefusal.self, from: Data(body.utf8))
            throw said?.reason.flatMap(ModelViewFailure.init(rawValue:)) ?? .unreadable
        }
        let answer = try BridgeCoding.decoder.decode(BRModelView.self, from: data)
        guard let model = try stream(answer.model) else { return nil }
        return ModelView(
            model: model, still: try answer.still.flatMap(stream), isClear: answer.clear ?? true,
            camera: answer.camera?.camera, light: answer.light?.light, size: answer.size.flatMap(SIMD3.init(measures:)),
            middle: answer.middle.flatMap(SIMD3.init(measures:)), parts: answer.parts, triangles: answer.triangles,
            isThinned: answer.thinned ?? false, isWhole: answer.whole ?? true,
            seconds: answer.seconds.flatMap { $0 > 0 ? $0 : nil }, moment: answer.moment,
            backdrop: answer.backdrop.flatMap(SIMD3.init(measures:)), names: answer.names ?? [:])
    }

    private func stream(_ ticket: BRFileTicket) throws -> MediaStream? {
        guard let components = URLComponents(string: ticket.url), components.path.hasPrefix("/") else { return nil }
        let url = try builder.url(path: components.path, query: components.queryItems ?? [])
        return MediaStream(url: url, mime: ticket.mime, size: ticket.size)
    }
}

struct BRModelRequest: Encodable {
    let path: String
    let rev: String?
    let format: String
    let again: Bool?
}

struct BRModelRefusal: Decodable {
    let reason: String?
}

struct BRModelView: Decodable {
    struct Camera: Decodable {
        let from: [Double]
        let at: [Double]
        let up: [Double]
        let angle: Double

        var camera: ModelView.Camera? {
            guard let from = SIMD3(measures: from), let at = SIMD3(measures: at), let up = SIMD3(measures: up),
                angle.isFinite, angle > 0, angle < 179
            else { return nil }
            return ModelView.Camera(from: from, at: at, up: up, angle: angle)
        }
    }

    struct Light: Decodable {
        struct Lamp: Decodable {
            let at: [Double]
            let light: [Double]
            let width: Double
            let facing: [Double]?
            let cone: [Double]?
            let shadow: Bool?

            var lamp: ModelView.Light.Lamp? {
                guard let place = SIMD3(measures: at), let light = SIMD3(measures: light), width.isFinite, width >= 0
                else { return nil }
                let ends = cone.flatMap { $0.count == 2 && $0.allSatisfy(\.isFinite) ? SIMD2($0[0], $0[1]) : nil }
                return ModelView.Light.Lamp(
                    place: place, light: light, width: width, facing: facing.flatMap(SIMD3.init(measures:)), cone: ends,
                    isShadowing: shadow ?? false)
            }
        }

        let lamps: [Lamp]?
        let room: [Double]?
        let film: String?
        let exposure: Double?

        var light: ModelView.Light? {
            guard let room = room.flatMap(SIMD3.init(measures:)) else { return nil }
            let exposure = exposure.flatMap { $0.isFinite && abs($0) < 32 ? $0 : nil }
            return ModelView.Light(
                lamps: (lamps ?? []).compactMap(\.lamp), room: room,
                film: film.flatMap(ModelView.Light.Film.init(rawValue:)) ?? .agx, exposure: exposure ?? 0)
        }
    }

    let model: BRFileTicket
    let still: BRFileTicket?
    let clear: Bool?
    let camera: Camera?
    let light: Light?
    let size: [Double]?
    let middle: [Double]?
    let parts: Int?
    let triangles: Int?
    let thinned: Bool?
    let whole: Bool?
    let seconds: Double?
    let moment: Double?
    let backdrop: [Double]?
    let names: [String: String]?
}

extension SIMD3 where Scalar == Double {
    /// Three numbers a server sent, or nil when it did not send three that can be drawn with.
    init?(measures: [Double]) {
        guard measures.count == 3, measures.allSatisfy(\.isFinite) else { return nil }
        self.init(measures[0], measures[1], measures[2])
    }
}
