import CoreGraphics
import PolyCore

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

    /// Nodes that give what the material shows today, including its ordinary images.
    static func beginning(with material: MaterialResource) -> ShaderNodeGraph {
        var surface = ShaderNodeKind.principledOutput.fresh(at: [620, 40])
        surface.parameters["baseColor"] = .color(material.baseColorFactor)
        surface.parameters["metallic"] = .float(material.metallicFactor)
        surface.parameters["roughness"] = .float(material.roughnessFactor)
        var graph = ShaderNodeGraph(name: "\(material.name) Nodes", nodes: [surface])
        var y = 40.0
        func image(_ binding: TextureBinding?, _ name: String, data: Bool) -> ShaderNode? {
            guard var binding, binding.udimTiles?.isEmpty != false else { return nil }
            binding.uvLayerID = nil
            var node = ShaderNodeKind.imageTexture.fresh(at: [data ? 0 : 310, y])
            node.name = name
            node.texture = binding
            if data { node.parameters["colorSpace"] = .string("data") }
            graph.nodes.append(node)
            y += 270
            return node
        }
        func link(_ a: ShaderNode, _ output: String, _ b: ShaderNode, _ input: String) {
            graph.links.append(NodeLink(fromNodeID: a.id, fromSocket: output, toNodeID: b.id, toSocket: input))
        }
        if let color = image(material.baseColorTexture, "Color Image", data: false) { link(color, "Color", surface, "BaseColor") }
        if let finish = image(material.metallicRoughnessTexture, "Finish Image", data: true) {
            let split = ShaderNodeKind.separateColor.fresh(at: [310, finish.canvasPosition.y])
            graph.nodes.append(split)
            link(finish, "Color", split, "Color")
            link(split, "Green", surface, "Roughness")
            link(split, "Blue", surface, "Metallic")
        }
        if let bumps = image(material.normalTexture, "Bumps Image", data: true) {
            var map = ShaderNodeKind.normalMap.fresh(at: [310, bumps.canvasPosition.y])
            map.parameters["strength"] = .float(material.normalScale)
            graph.nodes.append(map)
            link(bumps, "Color", map, "Color")
            link(map, "Normal", surface, "Normal")
        }
        return graph
    }
}
