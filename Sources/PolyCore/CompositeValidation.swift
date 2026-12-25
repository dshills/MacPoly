import Foundation
import simd

public struct CompositeSchedule: Sendable {
    /// Upstream nodes precede every node that reads their result.
    public let order: [CompositeNode]
    public let sources: [NodeID: [NodeID]]
}

private func validText(_ text: String, empty: Bool = false) -> Bool {
    (empty || !text.isEmpty) && text.utf8.count <= 255 && !text.utf8.contains(0)
}

public extension CompositeOperation {
    func validate() throws { try check() }
}

private extension CompositeOperation {
    func check(insideGroup: Bool = false) throws {
        func finite<V: SIMD>(_ values: V, limit: Float = 1e6) -> Bool where V.Scalar == Float {
            (0..<V.scalarCount).allSatisfy { abs(values[$0]) <= limit }
        }
        let valid: Bool
        switch self {
        case .input(let ref):
            valid = validText(ref.source) && validText(ref.layer, empty: true) && validText(ref.pass, empty: true)
                && (-10_000...10_000).contains(ref.frameOffset) && ![.straight, .display8].contains(ref.socket)
        case .solid(let c):
            valid = finite(c) && (0...1).contains(c.w)
        case .ellipse(let c, let r, let f, let v):
            valid = finite(c) && finite(r) && r.x > 0 && r.y > 0 && (0...1).contains(f) && finite(v)
        case .matte, .alpha, .mask, .invert, .over, .depthCombine, .unpremultiply, .premultiply, .toDisplay8, .fromDisplay8:
            valid = true
        case .crypto(let name):
            valid = validText(name)
        case .mix(let f), .despill(let f):
            valid = (0...1).contains(f)
        case .exposure(let e):
            valid = (-32...32).contains(e)
        case .grade(let gain, let offset, let saturation):
            valid = finite(gain) && finite(offset) && abs(saturation) <= 64
        case .straightGrade(let gain, let offset):
            valid = finite(gain) && finite(offset)
        case .key(let color, let tolerance, let softness):
            valid = finite(color) && (0...32).contains(tolerance) && (0...32).contains(softness)
        case .denoise(let radius, let strength, _):
            valid = (1...8).contains(radius) && (0...1).contains(strength)
        case .blur(let radius, _):
            valid = (0...256).contains(radius)
        case .glare(let radius, let threshold, let intensity):
            valid = (0...256).contains(radius) && (0...1e6).contains(threshold) && (0...256).contains(intensity)
        case .defocus(let focus, let aperture, let radius):
            valid = (0...1e6).contains(focus) && (0...256).contains(aperture) && (0...32).contains(radius)
        case .vectorBlur(let count, let shutter, let radius):
            valid = (1...128).contains(count) && (0...64).contains(shutter) && (0...256).contains(radius)
        case .transform(let offset, let angle, let scale, _):
            valid = finite(offset) && abs(angle) <= 1e6 && (0.0001...10000).contains(abs(scale))
        case .track(let origin, let velocity):
            valid = finite(origin) && finite(velocity)
        case .distortion(let radial):
            valid = abs(radial) <= 32
        case .group(let name, let operations):
            guard !insideGroup, validText(name), (1...32).contains(operations.count) else {
                throw CompositeError("Groups require a name and 1–32 effects, without nesting.")
            }
            for op in operations {
                guard op.ports.count == 1, op.ports[0].socket == .color, op.socket == .color else {
                    throw CompositeError("Each group effect must take and return one color.")
                }
                try op.check(insideGroup: true)
            }
            valid = true
        case .effect(let effect):
            try effect.validate(stored: false)
            valid = true
        case .legacyGrade(let pipeline):
            guard pipeline.nodes.count <= 128, (try? JSONEncoder().encode(pipeline)) != nil else {
                throw CompositeError("Malformed or oversized legacy grade.")
            }
            for node in pipeline.nodes {
                let bounded: Bool
                switch node.kind {
                case .exposureContrast(let ev, let c): bounded = abs(ev) <= 32 && abs(c) <= 256
                case .colorBalance(let lift, let gamma, let gain):
                    bounded = [lift, gamma, gain].allSatisfy { max(abs($0.x), abs($0.y), abs($0.z)) <= 256 }
                case .hueSaturation(let h, let s, let v): bounded = abs(h) <= 36000 && max(abs(s), abs(v)) <= 256
                case .glareBloom(let threshold, let intensity, _): bounded = max(abs(threshold), abs(intensity)) <= 256
                case .sharpen(let intensity): bounded = abs(intensity) <= 256
                case .vignette(let intensity, let softness): bounded = max(abs(intensity), abs(softness)) <= 256
                case .lensDistortion(let barrel, let dispersion): bounded = max(abs(barrel), abs(dispersion)) <= 256
                }
                if !bounded { throw CompositeError("Invalid legacy grade parameter.") }
                switch node.kind {
                case .glareBloom(_, _, let r) where !(0...512).contains(r):
                    throw CompositeError("Invalid legacy bloom radius.")
                default: break
                }
            }
            valid = true
        }
        if !valid { throw CompositeError("A compositor parameter is missing or outside its valid range.") }
    }
}

public extension CompositeGraph {
    func validate() throws { _ = try schedule() }

    func schedule() throws -> CompositeSchedule {
        let structure = try structure(complete: true)
        var names = Set<String>()
        for output in outputs {
            guard validText(output.name), !output.name.contains("/"), ![".", ".."].contains(output.name),
                  names.insert(output.name).inserted, structure.nodes[output.node]?.operation.socket == .color else {
                throw CompositeError("Each output needs a unique name and a connected color.")
            }
        }
        return CompositeSchedule(order: structure.order, sources: Dictionary(uniqueKeysWithValues: nodes.map { node in
            (node.id, node.operation.ports.compactMap { structure.incoming[node.id]?[$0.name] })
        }))
    }

    /// What storage and the document accept: like `validate`, but inputs may be open, sockets that convert may be
    /// connected, and an output may be empty or show something other than a color.
    func validateStructure() throws { _ = try checkedStructure() }

    static func shot(canvas: CompositeCanvas) -> Self {
        let a = CompositeNode(.input(.init("SceneA")), name: "Scene A")
        let b = CompositeNode(.input(.init("SceneB")), name: "Scene B")
        let zA = CompositeNode(.input(.init("SceneA", pass: "Depth", socket: .depth)), name: "Depth A")
        let zB = CompositeNode(.input(.init("SceneB", pass: "Depth", socket: .depth)), name: "Depth B")
        let plate = CompositeNode(.input(.init("Plate")), name: "Plate")
        let size = SIMD2<Float>(Float(canvas.width), Float(canvas.height))
        let ellipse = CompositeNode(.ellipse(center: size * 0.5, radii: size * 0.4,
                                             feather: 0.2, velocity: SIMD2(0.5, 0)), name: "Moving matte")
        let mask = CompositeNode(.mask, name: "Isolate A")
        let depth = CompositeNode(.depthCombine, name: "Depth combine")
        let blur = CompositeNode(.blur(radius: 2, edge: .clamp), name: "Soften foreground")
        let over = CompositeNode(.over, name: "Plate composite")
        return Self(canvas: canvas, nodes: [a, b, zA, zB, plate, ellipse, mask, depth, blur, over],
                    links: [a.link(to: mask), ellipse.link(to: mask, port: "Mask"),
                            mask.link(to: depth, port: "A"), zA.link(to: depth, port: "DepthA"),
                            b.link(to: depth, port: "B"), zB.link(to: depth, port: "DepthB"),
                            depth.link(to: blur), blur.link(to: over, port: "Front"), plate.link(to: over, port: "Back")],
                    outputs: [.init("Beauty", node: over.id, format: .exr),
                              .init("Preview", node: over.id, format: .png)])
    }
}

struct CompositeStructure {
    var nodes = [NodeID: CompositeNode]()
    var incoming = [NodeID: [String: NodeID]]()
    /// Upstream nodes precede every node that reads their result.
    var order = [CompositeNode]()
}

extension CompositeGraph {
    /// Checks sizes, identities, links and cycles. `complete` asks for every input and for equal sockets.
    func structure(complete: Bool) throws -> CompositeStructure {
        guard formatVersion == 1, (1...16384).contains(canvas.width), (1...16384).contains(canvas.height),
              (0.01...100).contains(canvas.pixelAspect), (1...512).contains(nodes.count),
              links.count <= 2048, (1...32).contains(outputs.count) else {
            throw CompositeError("Unsupported graph version, canvas or graph size.")
        }
        var lookup = [NodeID: CompositeNode]()
        for node in nodes {
            guard lookup[node.id] == nil, node.portVersion == 1, validText(node.name, empty: true) else {
                throw CompositeError("Duplicate node ID, invalid name or unsupported port version.")
            }
            try node.operation.validate()
            lookup[node.id] = node
        }
        var incoming = [NodeID: [String: NodeID]](), outgoing = [NodeID: [NodeID]]()
        var linkIDs = Set<UUID>()
        for link in links {
            guard linkIDs.insert(link.id).inserted, link.fromSocket == "Result",
                  let from = lookup[link.fromNodeID], let to = lookup[link.toNodeID],
                  to.operation.ports.contains(where: {
                      $0.name == link.toSocket && (complete ? $0.socket == from.operation.socket : from.operation.socket.connects(to: $0.socket))
                  }),
                  incoming[to.id]?[link.toSocket] == nil else {
                throw CompositeError("Unknown, duplicated or incompatible link to \(link.toSocket).")
            }
            incoming[to.id, default: [:]][link.toSocket] = from.id
            outgoing[from.id, default: []].append(to.id)
        }
        var counts = [NodeID: Int](), order = [CompositeNode]()
        for node in nodes {
            let count = incoming[node.id]?.count ?? 0
            guard !complete || count == node.operation.ports.count else {
                throw CompositeError("Missing input on \(node.name.isEmpty ? node.id.uuidString : node.name).")
            }
            counts[node.id] = count
            if count == 0 { order.append(node) }
        }
        var index = 0
        while index < order.count {
            for downstream in outgoing[order[index].id] ?? [] {
                counts[downstream]! -= 1
                if counts[downstream] == 0 { order.append(lookup[downstream]!) }
            }
            index += 1
        }
        guard order.count == nodes.count else { throw CompositeError("The compositor contains a cycle.") }
        return CompositeStructure(nodes: lookup, incoming: incoming, order: order)
    }

    func checkedStructure() throws -> CompositeStructure {
        let result = try structure(complete: false)
        for node in nodes {
            if case .effect(let effect) = node.operation { try effect.validate(stored: true) }
        }
        var names = Set<String>()
        for output in outputs {
            guard validText(output.name), !output.name.contains("/"), ![".", ".."].contains(output.name), names.insert(output.name).inserted,
                  let node = result.nodes[output.node], node.operation.socket.connects(to: .color) else {
                throw CompositeError("Each output needs a name of its own and a picture or mask.")
            }
        }
        if let muted, !muted.allSatisfy({ result.nodes[$0] != nil }) {
            throw CompositeError("A muted operation is not part of the graph.")
        }
        if let layout, !layout.allSatisfy({ id, at in result.nodes[id] != nil && abs(at.x) <= 1e6 && abs(at.y) <= 1e6 }) {
            throw CompositeError("The canvas places an operation that is not part of the graph, or too far away.")
        }
        if let sources, sources.count > 64 || !sources.keys.allSatisfy({ validText($0) }) {
            throw CompositeError("A graph can name up to 64 sources, each with a name of 1 to 255 bytes.")
        }
        if isActive == true || sources != nil, renderSourceCount > Self.maximumRenderSources {
            throw CompositeError("This graph needs \(renderSourceCount) renders for each frame. The limit is \(Self.maximumRenderSources). Use the same source more than once instead.")
        }
        return result
    }
}
