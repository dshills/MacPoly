import Foundation
import simd

public struct CompositeError: Error, LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct CompositeCanvas: Codable, Sendable, Hashable {
    public var width, height: Int
    public var pixelAspect: Double
    public init(width: Int, height: Int, pixelAspect: Double = 1) {
        self.width = width
        self.height = height
        self.pixelAspect = pixelAspect
    }
}

public enum CompositeSocket: String, Codable, Sendable, Hashable {
    case color, straight, depth, mask, motion, id, crypto, display8, normal, albedo
}

/// Guide passes contain surface properties, independent of beauty alpha.
public enum CompositeGuidance: String, Codable, CaseIterable, Sendable, Hashable {
    case image, albedo, normal, both, suppressOutliers

    public var usesAlbedo: Bool { self == .albedo || self == .both || self == .suppressOutliers }
    public var usesNormal: Bool { self == .normal || self == .both || self == .suppressOutliers }
}

public enum CompositeEdge: String, Codable, Sendable, Hashable {
    case clamp, transparent
}

public enum CompositeFormat: String, Codable, Sendable, Hashable {
    case viewer, png, exr
}

public struct CompositeReference: Codable, Sendable, Hashable {
    public var source, layer, pass: String
    public var socket: CompositeSocket
    public var frameOffset: Int

    public init(_ source: String, layer: String = "ViewLayer", pass: String = "Combined",
                socket: CompositeSocket = .color, frameOffset: Int = 0) {
        self.source = source
        self.layer = layer
        self.pass = pass
        self.socket = socket
        self.frameOffset = frameOffset
    }
}

/// Socket labels are stable storage keys. Coordinates, translation, radius
/// and velocity use pixels, angles use radians, and velocity uses frame zero.
public enum CompositeOperation: Codable, Sendable, Hashable {
    case input(CompositeReference)
    case solid(SIMD4<Float>)
    case ellipse(center: SIMD2<Float>, radii: SIMD2<Float>, feather: Float, velocity: SIMD2<Float>)
    case alpha
    case matte(id: UInt32)
    case crypto(name: String)
    case mask
    case invert
    case over
    case depthCombine
    case mix(factor: Float)
    case exposure(stops: Float)
    case grade(gain: SIMD3<Float>, offset: SIMD3<Float>, saturation: Float)
    case key(color: SIMD3<Float>, tolerance: Float, softness: Float)
    case despill(strength: Float)
    case blur(radius: Int, edge: CompositeEdge)
    case glare(radius: Int, threshold: Float, intensity: Float)
    case defocus(focus: Float, aperture: Float, radius: Int)
    case vectorBlur(samples: Int, shutter: Float, radius: Int)
    case transform(translation: SIMD2<Float>, rotation: Float, scale: Float, edge: CompositeEdge)
    case track(origin: SIMD2<Float>, velocity: SIMD2<Float>)
    case distortion(radial: Float)
    case unpremultiply
    case premultiply
    case straightGrade(gain: SIMD3<Float>, offset: SIMD3<Float>)
    case group(name: String, operations: [CompositeOperation])
    case toDisplay8
    case legacyGrade(CompositorPipeline)
    case fromDisplay8
    case denoise(radius: Int, strength: Float, guidance: CompositeGuidance)
    /// Every operation added with the compositing canvas. See `CompositeEffects.swift`.
    case effect(CompositeEffect)

    public var ports: [(name: String, socket: CompositeSocket)] {
        switch self {
        case .input, .solid, .ellipse: []
        case .matte: [("ID", .id)]
        case .crypto: [("Crypto", .crypto)]
        case .mask: [("Image", .color), ("Mask", .mask)]
        case .invert: [("Mask", .mask)]
        case .over: [("Front", .color), ("Back", .color)]
        case .depthCombine: [("A", .color), ("DepthA", .depth), ("B", .color), ("DepthB", .depth)]
        case .mix: [("A", .color), ("B", .color)]
        case .defocus: [("Image", .color), ("Depth", .depth)]
        case .denoise(_, _, let guidance):
            switch guidance {
            case .image: [("Image", .color)]
            case .albedo: [("Image", .color), ("Albedo", .albedo)]
            case .normal: [("Image", .color), ("Normal", .normal)]
            case .both, .suppressOutliers: [("Image", .color), ("Albedo", .albedo), ("Normal", .normal)]
            }
        case .vectorBlur: [("Image", .color), ("Vector", .motion)]
        case .straightGrade, .premultiply: [("Image", .straight)]
        case .legacyGrade, .fromDisplay8: [("Image", .display8)]
        case .effect(let effect): effect.ports.map { ($0.name, $0.socket) }
        default: [("Image", .color)]
        }
    }

    public var socket: CompositeSocket {
        switch self {
        case .input(let reference): reference.socket
        case .alpha, .ellipse, .matte, .crypto, .invert: .mask
        case .straightGrade, .unpremultiply: .straight
        case .legacyGrade, .toDisplay8: .display8
        case .effect(let effect): effect.kind.output
        default: .color
        }
    }

    public var halo: Int {
        switch self {
        case .blur(let r, _), .glare(let r, _, _), .defocus(_, _, let r), .vectorBlur(_, _, let r),
             .denoise(let r, _, _): r
        case .effect(let effect): effect.halo
        default: 0
        }
    }

    public var requiresDenoiseReader: Bool {
        switch self {
        case .denoise: true
        case .input(let reference): reference.socket == .normal || reference.socket == .albedo
        case .group(_, let operations): operations.contains { $0.requiresDenoiseReader }
        default: false
        }
    }

    public var requiresFullFrame: Bool {
        switch self {
        case .transform, .distortion, .track, .legacyGrade, .group: true
        case .effect(let effect): effect.requiresFullFrame
        default: false
        }
    }
}

public struct CompositeNode: Identifiable, Codable, Hashable, Sendable {
    public let id: NodeID
    public var name: String
    public var operation: CompositeOperation
    public var portVersion: Int

    public init(_ operation: CompositeOperation, name: String = "", id: NodeID = NodeID()) {
        self.id = id
        self.name = name
        self.operation = operation
        self.portVersion = 1
    }

    public func link(to node: CompositeNode, port: String = "Image") -> NodeLink {
        NodeLink(fromNodeID: id, fromSocket: "Result", toNodeID: node.id, toSocket: port)
    }
}

public struct CompositeOutput: Codable, Hashable, Sendable {
    public var name: String
    public var node: NodeID
    public var format: CompositeFormat
    public init(_ name: String, node: NodeID, format: CompositeFormat = .viewer) {
        self.name = name
        self.node = node
        self.format = format
    }
}

public struct CompositeGraph: Codable, Hashable, Sendable {
    public var formatVersion = 1
    public var canvas: CompositeCanvas
    public var nodes: [CompositeNode]
    public var links: [NodeLink]
    public var outputs: [CompositeOutput]

    // The compositing canvas. All of these are left out of files that do not use them.
    /// "Use in renders". Nil and false leave every render as it is.
    public var isActive: Bool?
    /// Places of cards on the canvas. Kept outside the nodes, whose bytes are the key of the result cache.
    public var layout: [NodeID: SIMD2<Double>]?
    /// Nodes that let their picture through unchanged.
    public var muted: Set<NodeID>?
    /// What the source names of input nodes and masks stand for.
    public var sources: [String: CompositeSource]?
    /// How the finished picture turns into screen colors. Nil decides by what the graph reads, see `displayTone`.
    public var tone: CompositeTone?

    private enum CodingKeys: String, CodingKey {
        case formatVersion, canvas, nodes, links, outputs, isActive, layout, muted, sources, tone
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        canvas = try c.decode(CompositeCanvas.self, forKey: .canvas)
        nodes = try c.decode([CompositeNode].self, forKey: .nodes)
        links = try c.decode([NodeLink].self, forKey: .links)
        outputs = try c.decode([CompositeOutput].self, forKey: .outputs)
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive)
        layout = try c.decodeIfPresent([NodeID: SIMD2<Double>].self, forKey: .layout)
        muted = try c.decodeIfPresent([NodeID].self, forKey: .muted).map(Set.init)
        sources = try c.decodeIfPresent([String: CompositeSource].self, forKey: .sources)
        tone = try c.decodeIfPresent(CompositeTone.self, forKey: .tone)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(canvas, forKey: .canvas)
        try c.encode(nodes, forKey: .nodes)
        try c.encode(links, forKey: .links)
        try c.encode(outputs, forKey: .outputs)
        try c.encodeIfPresent(isActive, forKey: .isActive)
        try c.encodeIfPresent(layout, forKey: .layout)
        try c.encodeIfPresent(muted?.sorted(), forKey: .muted)
        try c.encodeIfPresent(sources, forKey: .sources)
        try c.encodeIfPresent(tone, forKey: .tone)
    }

    public init(canvas: CompositeCanvas, nodes: [CompositeNode], links: [NodeLink], outputs: [CompositeOutput]) {
        self.canvas = canvas
        self.nodes = nodes
        self.links = links
        self.outputs = outputs
    }

    public var inputs: [CompositeReference] {
        nodes.compactMap { if case .input(let ref) = $0.operation { ref } else { nil } }
    }

    public static func legacy(_ pipeline: CompositorPipeline, canvas: CompositeCanvas, source: String = "Image") -> Self {
        let source = CompositeNode(.input(.init(source)))
        let encode = CompositeNode(.toDisplay8), grade = CompositeNode(.legacyGrade(pipeline))
        let decode = CompositeNode(.fromDisplay8)
        return Self(canvas: canvas, nodes: [source, encode, grade, decode],
                    links: [source.link(to: encode), encode.link(to: grade), grade.link(to: decode)],
                    outputs: [.init("Result", node: decode.id, format: .png)])
    }

    public func encoded() throws -> Data {
        try validateStructure()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

public extension CompositeGraph {
    static func denoising(canvas: CompositeCanvas, source: String = "Render",
                          guidance: CompositeGuidance = .image) -> Self {
        let image = CompositeNode(.input(.init(source)), name: "Combined")
        let filter = CompositeNode(.denoise(radius: 2, strength: 1, guidance: guidance), name: "Denoise")
        var result = Self(canvas: canvas, nodes: [image, filter], links: [image.link(to: filter)],
                          outputs: [.init("Beauty", node: filter.id, format: .exr),
                                    .init("Preview", node: filter.id, format: .png)])
        result.attachGuides(to: filter, source: .init(source))
        return result
    }

    /// Change the port set and its links atomically. Reuse compatible readers,
    /// including frame offsets. A shared reader remains connected elsewhere.
    mutating func setDenoiseGuidance(_ guidance: CompositeGuidance, on id: NodeID,
                                     source: CompositeReference) throws {
        guard let index = nodes.firstIndex(where: { $0.id == id }),
              case .denoise(let radius, let strength, _) = nodes[index].operation else {
            throw CompositeError("Select a Denoise operation.")
        }
        var draft = self
        let previous = Set(links.filter { $0.toNodeID == id && $0.toSocket != "Image" }.map(\.fromNodeID))
        draft.links.removeAll { $0.toNodeID == id && $0.toSocket != "Image" }
        draft.nodes[index].operation = .denoise(radius: radius, strength: strength, guidance: guidance)
        draft.attachGuides(to: draft.nodes[index], source: source)
        let retained = Set(draft.links.map(\.fromNodeID))
        draft.nodes.removeAll { previous.contains($0.id) && !retained.contains($0.id) }
        try draft.validate()
        self = draft
    }

    private mutating func attachGuides(to filter: CompositeNode, source: CompositeReference) {
        for port in filter.operation.ports.dropFirst() {
            let ref = CompositeReference(source.source, layer: source.layer, pass: port.name, socket: port.socket,
                                         frameOffset: source.frameOffset)
            let node = nodes.first(where: { $0.operation == .input(ref) })
                ?? CompositeNode(.input(ref), name: "\(source.source) · \(port.name)")
            if !nodes.contains(where: { $0.id == node.id }) { nodes.append(node) }
            links.append(node.link(to: filter, port: port.name))
        }
    }
}
