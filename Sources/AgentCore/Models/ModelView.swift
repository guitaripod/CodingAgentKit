import Foundation

/// The file a client shows a 3D model from: Quick Look reads USDZ, a renderer of the client's own reads GLB.
public enum ModelFormat: String, Sendable, Codable, CaseIterable {
    case usdz
    case glb
}

/// A 3D model an agent made, as the server that holds it made it ready to be shown: Blender's own
/// picture of it, a copy a viewer can turn, and what is in it.
///
/// Everything here is in metres with Y up, the way USDZ and GLB have it, so a live view can open on
/// the very picture the still shows.
public struct ModelView: Sendable, Equatable {
    /// Where Blender's picture was taken from.
    public struct Camera: Sendable, Equatable, Codable {
        public let from: SIMD3<Double>
        public let at: SIMD3<Double>
        public let up: SIMD3<Double>
        /// How many degrees the picture sees from its bottom edge to its top.
        public let angle: Double

        public init(from: SIMD3<Double>, at: SIMD3<Double>, up: SIMD3<Double>, angle: Double) {
            self.from = from
            self.at = at
            self.up = up
            self.angle = angle
        }
    }

    /// What lights the still, so a live view of the model can be lit alike.
    public struct Light: Sendable, Equatable, Codable {
        public struct Lamp: Sendable, Equatable, Codable {
            public let place: SIMD3<Double>
            /// What it gives straight ahead at a metre's distance, red, green and blue.
            public let light: SIMD3<Double>
            /// The side of the square that shines as softly as it does.
            public let width: Double
            /// Which way it faces, for one that gives less to its sides.
            public let facing: SIMD3<Double>?
            /// The cosines of the angles from `facing` where its light ends and where it is whole.
            public let cone: SIMD2<Double>?
            public let isShadowing: Bool

            public init(
                place: SIMD3<Double>, light: SIMD3<Double>, width: Double, facing: SIMD3<Double>? = nil,
                cone: SIMD2<Double>? = nil, isShadowing: Bool = false
            ) {
                self.place = place
                self.light = light
                self.width = width
                self.facing = facing
                self.cone = cone
                self.isShadowing = isShadowing
            }
        }

        /// How light turns into colour on a screen, as Blender has it.
        public enum Film: String, Sendable, Codable, CaseIterable {
            case agx
            case filmic
            case standard
        }

        /// The lamps, the one whose shadows matter first.
        public let lamps: [Lamp]
        /// What comes from everywhere at once.
        public let room: SIMD3<Double>
        public let film: Film
        /// How many stops brighter it is developed.
        public let exposure: Double

        public init(lamps: [Lamp], room: SIMD3<Double>, film: Film = .agx, exposure: Double = 0) {
            self.lamps = lamps
            self.room = room
            self.film = film
            self.exposure = exposure
        }
    }

    /// The copy a viewer turns, as a stream any reader can open.
    public var model: MediaStream
    /// Blender's picture of it, four wide to three high, or nil from a machine without Blender.
    public let still: MediaStream?
    /// Whether the still has nothing behind the model, so whoever shows it brings the ground.
    public let isClear: Bool
    public let camera: Camera?
    public let light: Light?
    /// How wide, high and deep it is, and where its middle lies.
    public let size: SIMD3<Double>?
    public let middle: SIMD3<Double>?
    /// How many objects it is made of, and of how many triangles as its maker left it.
    public let parts: Int?
    public let triangles: Int?
    /// Whether it was cut down to what a phone turns smoothly.
    public let isThinned: Bool
    /// Whether every material came along as Blender shows it.
    public let isWhole: Bool
    /// How long its animation is in seconds, nil when it stands still.
    public let seconds: Double?
    /// How far into the animation the still was taken, in seconds.
    public let moment: Double?
    /// The colour behind the model in a still that is not clear, red, green and blue from 0 to 1.
    public let backdrop: SIMD3<Double>?
    /// Blender's name for each object, by the address it has in the USDZ (`root/Teapot_Lid`), where
    /// a name may hold no spaces.
    public let names: [String: String]

    public init(
        model: MediaStream, still: MediaStream? = nil, isClear: Bool = true, camera: Camera? = nil, light: Light? = nil,
        size: SIMD3<Double>? = nil, middle: SIMD3<Double>? = nil, parts: Int? = nil, triangles: Int? = nil,
        isThinned: Bool = false, isWhole: Bool = true, seconds: Double? = nil, moment: Double? = nil,
        backdrop: SIMD3<Double>? = nil, names: [String: String] = [:]
    ) {
        self.model = model
        self.still = still
        self.isClear = isClear
        self.camera = camera
        self.light = light
        self.size = size
        self.middle = middle
        self.parts = parts
        self.triangles = triangles
        self.isThinned = isThinned
        self.isWhole = isWhole
        self.seconds = seconds
        self.moment = moment
        self.backdrop = backdrop
        self.names = names
    }
}

/// Why a server that knows about models could not show one.
public enum ModelViewFailure: String, Error, Sendable, CaseIterable {
    /// The machine has no Blender, which every format but the viewer's own needs.
    case noBlender = "no-blender"
    /// The file holds nothing with a surface.
    case empty
    /// It took longer than a machine should be kept busy with one model.
    case tooSlow = "too-slow"
    /// Blender could not read it, or this kit does not know the reason the server gave.
    case unreadable
}

/// A server that can make a 3D model on its machine ready to be shown.
public protocol ModelViewingBackend: CodingAgentBackend {
    /// The model `file` names, ready to be drawn from `format`, or nil from a server that knows
    /// nothing of models. The first time a model is asked for its machine works on it for some
    /// seconds. `again` has one that failed before tried once more. Throws `ModelViewFailure` when
    /// the server says why it could not.
    func modelView(for file: FileReference, format: ModelFormat, again: Bool) async throws -> ModelView?
}
