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
    case color, straight, depth, mask, motion, id, crypto, display8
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
        case .vectorBlur: [("Image", .color), ("Vector", .motion)]
        case .straightGrade, .premultiply: [("Image", .straight)]
        case .legacyGrade, .fromDisplay8: [("Image", .display8)]
        default: [("Image", .color)]
        }
    }

    public var socket: CompositeSocket {
        switch self {
        case .input(let reference): reference.socket
        case .alpha, .ellipse, .matte, .crypto, .invert: .mask
        case .straightGrade, .unpremultiply: .straight
        case .legacyGrade, .toDisplay8: .display8
        default: .color
        }
    }

    public var halo: Int {
        switch self {
        case .blur(let r, _), .glare(let r, _, _), .defocus(_, _, let r), .vectorBlur(_, _, let r): r
        default: 0
        }
    }

    public var requiresFullFrame: Bool {
        switch self {
        case .transform, .distortion, .track, .legacyGrade, .group: true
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
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
