import CoreGraphics
import Foundation
import PolyCore

/// The end of a wire on a card.
struct MaterialSocketID: Hashable {
    let node: NodeID
    let socket: String
    let output: Bool
}

extension [SIMD2<Double>] {
    /// Points keep their order, so one stops just short of its neighbors.
    func moving(_ i: Int, to point: SIMD2<Double>) -> [SIMD2<Double>] {
        var copy = self
        let low = i > 0 ? self[i - 1].x + 0.01 : 0, high = i + 1 < count ? self[i + 1].x - 0.01 : 1
        copy[i] = SIMD2(low <= high ? Swift.min(high, Swift.max(low, point.x)) : self[i].x, Swift.min(1, Swift.max(0, point.y)))
        return copy
    }

    /// The points with one more, and its place among them. Nil where there is no room for it.
    func adding(_ point: SIMD2<Double>) -> (points: [SIMD2<Double>], index: Int)? {
        guard count < ShaderColorCurves.limit, !contains(where: { abs($0.x - point.x) < 0.015 }) else { return nil }
        let at = filter { $0.x < point.x }.count
        var copy = self
        copy.insert(point, at: at)
        return (copy, at)
    }
}

extension ShaderNodeGraph {
    func node(_ id: NodeID) -> ShaderNode? { nodes.first { $0.id == id } }

    func linkedInputs(of id: NodeID) -> Set<String> { Set(links.lazy.filter { $0.toNodeID == id }.map(\.toSocket)) }
    func linkedOutputs(of id: NodeID) -> Set<String> { Set(links.lazy.filter { $0.fromNodeID == id }.map(\.fromSocket)) }

    /// Puts a wire on an input, which holds one at a time. Throws when the wire would close a loop.
    mutating func connect(_ from: MaterialSocketID, to: MaterialSocketID) throws {
        guard from.output, !to.output, from.node != to.node else { return }
        var next = self
        next.links.removeAll { $0.toNodeID == to.node && $0.toSocket == to.socket }
        next.links.append(NodeLink(fromNodeID: from.node, fromSocket: from.socket, toNodeID: to.node, toSocket: to.socket))
        if case .failure(let loop) = next.topologicalOrder() { throw loop }
        // The colors of a normal map are directions, so they must not be read as a picture.
        if let i = next.nodes.firstIndex(where: { $0.id == from.node }), next.nodes[i].kind == .imageTexture, next.node(to.node)?.kind == .normalMap {
            next.nodes[i].parameters["colorSpace"] = .string("data")
        }
        self = next
    }

    mutating func disconnect(_ input: MaterialSocketID) {
        links.removeAll { $0.toNodeID == input.node && $0.toSocket == input.socket }
    }

    mutating func remove(_ id: NodeID) {
        nodes.removeAll { $0.id == id }
        links.removeAll { $0.fromNodeID == id || $0.toNodeID == id }
    }

    /// Adds a copy beside the original that reads the same inputs.
    mutating func duplicate(_ id: NodeID, at position: SIMD2<Double>) -> NodeID? {
        guard let old = node(id), old.kind != .principledOutput else { return nil }
        let copy = ShaderNode(name: old.name, kind: old.kind, canvasPosition: position, parameters: old.parameters, texture: old.texture)
        nodes.append(copy)
        links += links.filter { $0.toNodeID == id }.map { NodeLink(fromNodeID: $0.fromNodeID, fromSocket: $0.fromSocket, toNodeID: copy.id, toSocket: $0.toSocket) }
        return copy.id
    }

    func frame(of node: ShaderNode, pictures: Bool) -> CGRect {
        let size = MaterialNodeLayout(node, linked: linkedInputs(of: node.id), picture: pictures).size
        return CGRect(origin: CGPoint(x: node.canvasPosition.x, y: node.canvasPosition.y), size: size)
    }

    /// The free place for a card of this size that is nearest to `point`.
    func freeSpot(near point: CGPoint, for size: CGSize, pictures: Bool) -> SIMD2<Double> {
        let taken = nodes.map { frame(of: $0, pictures: pictures).insetBy(dx: -18, dy: -18) }
        func isFree(_ p: CGPoint) -> Bool { !taken.contains { $0.intersects(CGRect(origin: p, size: size)) } }
        func distance(_ p: CGPoint) -> CGFloat { hypot(p.x - point.x, p.y - point.y) }
        var best = point
        search: if !isFree(point) {
            for ring in 1...60 {
                let reach = CGFloat(ring) * 32
                var free: [CGPoint] = []
                for offset in stride(from: -reach, through: reach, by: 32) {
                    for way in [CGSize(width: offset, height: reach), CGSize(width: offset, height: -reach),
                                CGSize(width: reach, height: offset), CGSize(width: -reach, height: offset)] {
                        let spot = CGPoint(x: point.x + way.width, y: point.y + way.height)
                        if isFree(spot) { free.append(spot) }
                    }
                }
                if let nearest = free.min(by: { distance($0) < distance($1) }) {
                    best = nearest
                    break search
                }
            }
        }
        return SIMD2(Double(best.x.rounded()), Double(best.y.rounded()))
    }

    func hasOverlaps(pictures: Bool) -> Bool {
        let frames = nodes.map { frame(of: $0, pictures: pictures) }
        return frames.indices.contains { i in frames[(i + 1)...].contains { $0.intersects(frames[i]) } }
    }

    /// Connects a new node where only one answer makes sense, and otherwise leaves it alone.
    mutating func connectObviously(_ id: NodeID) {
        guard let new = node(id) else { return }
        func isOpen(_ node: ShaderNode, _ socket: String) -> Bool { !linkedInputs(of: node.id).contains(socket) }
        func link(_ a: ShaderNode, _ output: String, _ b: ShaderNode, _ input: String) {
            try? connect(.init(node: a.id, socket: output, output: true), to: .init(node: b.id, socket: input, output: false))
        }
        let others = nodes.filter { $0.id != id }, surface = others.first { $0.kind == .principledOutput }
        let patterns: Set<ShaderNodeKind> = [.noiseTexture, .voronoiTexture, .waveTexture, .checkerTexture, .gradientTexture, .brickTexture, .magicTexture,
                                             .whiteNoiseTexture, .imageTexture]
        // Nodes that do nothing until this one input is connected.
        let hungry: [ShaderNodeKind: String] = [.colorRamp: "Fac", .bump: "Height", .normalMap: "Color", .colorCurves: "Color", .hueSaturation: "Color",
                                                .brightnessContrast: "Color", .gamma: "Color", .invertColor: "Color", .colorToValue: "Color",
                                                .separateColor: "Color", .mapRange: "Value", .clamp: "Value"]
        if patterns.contains(new.kind) {
            let waiting = others.filter { other in hungry[other.kind].map { isOpen(other, $0) } ?? false }
            if waiting.count == 1, let input = hungry[waiting[0].kind], let output = new.kind.mainOutput(for: waiting[0].kind.inputs.first { $0.name == input }?.type) {
                link(new, output.name, waiting[0], input)
            } else if waiting.isEmpty, let surface, isOpen(surface, "BaseColor"), let output = new.kind.mainOutput(for: .color) {
                link(new, output.name, surface, "BaseColor")
            }
        } else if let input = hungry[new.kind] {
            let loose = others.filter { patterns.contains($0.kind) && linkedOutputs(of: $0.id).isEmpty }
            if loose.count == 1, let output = loose[0].kind.mainOutput(for: new.kind.inputs.first { $0.name == input }?.type) { link(loose[0], output.name, new, input) }
            if let surface {
                if new.kind.category == .bumps, isOpen(surface, "Normal") { link(new, "Normal", surface, "Normal") }
                if new.kind == .colorRamp, isOpen(surface, "BaseColor") { link(new, "Color", surface, "BaseColor") }
            }
        } else if new.kind == .mapping {
            let waiting = others.filter { patterns.contains($0.kind) && isOpen($0, "Vector") }
            if waiting.count == 1 { link(new, "Vector", waiting[0], "Vector") }
        }
    }

    /// Lines the cards up in columns from the first pattern to the surface.
    mutating func tidy(pictures: Bool) {
        var depth: [NodeID: Int] = [:]
        guard case .success(let order) = topologicalOrder() else { return }
        for id in order.reversed() { depth[id] = links.filter { $0.fromNodeID == id }.compactMap { depth[$0.toNodeID] }.max().map { $0 + 1 } ?? 0 }
        if let surface = nodes.first(where: { $0.kind == .principledOutput }) {
            // Loose nodes wait on the left of the surface, not below it.
            for node in nodes where node.id != surface.id && linkedOutputs(of: node.id).isEmpty { depth[node.id] = max(1, depth[node.id] ?? 1) }
        }
        var middle: [NodeID: CGFloat] = [:]
        for column in 0...(depth.values.max() ?? 0) {
            func wish(_ node: ShaderNode) -> CGFloat {
                let near = links.filter { $0.fromNodeID == node.id }.compactMap { middle[$0.toNodeID] }
                return near.isEmpty ? CGFloat(node.canvasPosition.y) : near.reduce(0, +) / CGFloat(near.count)
            }
            let cards = nodes.indices.filter { depth[nodes[$0].id] == column }
                .sorted { (wish(nodes[$0]), nodes[$0].canvasPosition.y) < (wish(nodes[$1]), nodes[$1].canvasPosition.y) }
            let heights = cards.map { frame(of: nodes[$0], pictures: pictures).height }
            var y = -(heights.reduce(0, +) + 28 * CGFloat(max(0, cards.count - 1))) / 2
            for (i, height) in zip(cards, heights) {
                nodes[i].canvasPosition = SIMD2(Double(-column) * 312, Double(y.rounded()))
                middle[nodes[i].id] = y + height / 2
                y += height + 28
            }
        }
    }

    /// Nodes that give what the material shows today, including its ordinary images, tints and transparency.
    static func beginning(with material: MaterialResource, images: [ImageID: PolyCore.ImageResource] = [:]) -> ShaderNodeGraph {
        let tint = material.baseColorFactor, fades = !material.alphaMode.isOpaque
        var surface = ShaderNodeKind.principledOutput.fresh()
        surface.parameters["baseColor"] = .color(tint)
        surface.parameters["metallic"] = .float(material.metallicFactor)
        surface.parameters["roughness"] = .float(material.roughnessFactor)
        if fades { surface.parameters["alpha"] = .float(tint.w) }
        var graph = ShaderNodeGraph(name: "\(material.name) Nodes", nodes: [surface])
        func add(_ kind: ShaderNodeKind, _ name: String? = nil, _ values: [String: NodeValue] = [:]) -> ShaderNode {
            var node = kind.fresh(at: [0, Double(graph.nodes.count)])
            if let name { node.name = name }
            node.parameters.merge(values) { $1 }
            graph.nodes.append(node)
            return node
        }
        func image(_ binding: TextureBinding?, _ name: String, data: Bool) -> ShaderNode? {
            guard var binding, binding.udimTiles?.isEmpty != false else { return nil }
            binding.uvLayerID = nil
            let node = add(.imageTexture, name, data ? ["colorSpace": .string("data")] : [:])
            graph.nodes[graph.nodes.count - 1].texture = binding
            return node
        }
        func link(_ a: ShaderNode, _ output: String, _ b: ShaderNode, _ input: String) {
            graph.links.append(NodeLink(fromNodeID: a.id, fromSocket: output, toNodeID: b.id, toSocket: input))
        }
        /// Connects a value and keeps the factor that scales it.
        func scaled(_ from: ShaderNode, _ output: String, by factor: Double, _ name: String, to input: String) {
            guard factor != 1 else { return link(from, output, surface, input) }
            let times = add(.math, name, ["operation": .string("multiply"), "valueB": .float(factor)])
            link(from, output, times, "ValueA")
            link(times, "Value", surface, input)
        }
        if let color = image(material.baseColorTexture, "Color Image", data: false) {
            if tint.x == 1, tint.y == 1, tint.z == 1 { link(color, "Color", surface, "BaseColor") } else {
                let mix = add(.mixColor, "Tint", ["mode": .string("multiply"), "fac": .float(1), "colorB": .color([tint.x, tint.y, tint.z, 1])])
                link(color, "Color", mix, "ColorA")
                link(mix, "Color", surface, "BaseColor")
            }
            if fades { scaled(color, "Alpha", by: tint.w, "Opacity", to: "Alpha") }
        }
        if let finish = image(material.metallicRoughnessTexture, "Finish Image", data: true) {
            let split = add(.separateColor)
            link(finish, "Color", split, "Color")
            scaled(split, "Green", by: material.roughnessFactor, "Roughness", to: "Roughness")
            scaled(split, "Blue", by: material.metallicFactor, "Metallic", to: "Metallic")
        }
        if let bumps = image(material.normalTexture, "Bumps Image", data: true) {
            let map = add(.normalMap, nil, ["strength": .float(material.normalScale)])
            link(bumps, "Color", map, "Color")
            link(map, "Normal", surface, "Normal")
        }
        // Large pictures keep their detail, up to a size that is still quick to make.
        let widest = graph.nodes.compactMap { $0.texture.flatMap { images[$0.imageID] } }.map { max($0.width, $0.height) }.max() ?? 0
        if widest > 1024 { graph.maps = ShaderNodeMaps(resolution: 2048) }
        graph.tidy(pictures: true)
        return graph
    }

    /// What `beginning` cannot take over, in words for the artist.
    static func leftOut(of material: MaterialResource, images: [ImageID: PolyCore.ImageResource] = [:]) -> [String] {
        let used = [("color", material.baseColorTexture), ("finish", material.metallicRoughnessTexture), ("bumps", material.normalTexture)]
            .compactMap { name, binding in binding.map { (name, $0) } }
        func list(_ names: [String]) -> String { names.formatted(.list(type: .and)) }
        let tiled = used.filter { $0.1.udimTiles?.isEmpty == false }.map(\.0)
        let moved = used.filter { $0.1.udimTiles?.isEmpty != false && $0.1.uvLayerID != nil }.map(\.0)
        let large = used.contains { max(images[$0.1.imageID]?.width ?? 0, images[$0.1.imageID]?.height ?? 0) > 2048 }
        var notes: [String] = []
        if !tiled.isEmpty { notes.append("The \(list(tiled)) of this material came from UDIM tiles, which nodes cannot read, so the look changed. Undo brings it back.") }
        if !moved.isEmpty { notes.append("The \(list(moved)) used a UV map of its own. Nodes read the main UV map, so the picture may lie differently. Undo brings it back.") }
        if large { notes.append("A picture was made smaller, to 2048 pixels. Choose a larger image size to keep all its detail.") }
        return notes
    }
}

/// Finding a node in the menu without the mouse.
extension [ShaderNodeKind] {
    /// What Return adds while no row was picked with the arrow keys.
    func best(for text: String) -> ShaderNodeKind? {
        let word = text.lowercased().trimmingCharacters(in: .whitespaces)
        return word.isEmpty ? nil : first { $0.title.lowercased().hasPrefix(word) } ?? first
    }

    func step(from row: ShaderNodeKind?, by step: Int) -> ShaderNodeKind? {
        guard let row, let at = firstIndex(of: row) else { return step > 0 ? first : last }
        return self[Swift.min(count - 1, Swift.max(0, at + step))]
    }
}
