import Foundation
import simd

/// Groups that come with MacPoly. Each has the same identity everywhere, so using one twice shares it.
public enum GeometryReadyGroup: String, CaseIterable, Sendable, Identifiable {
    case fence, roof
    /// Made to be drawn with. See DrawnGroups.swift.
    case rope, vine
    case woodFence = "wooden fence"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fence: "Fence"
        case .roof: "Gable Roof"
        case .rope: "Rope"
        case .vine: "Vine"
        case .woodFence: "Wooden Fence"
        }
    }

    public var summary: String {
        switch self {
        case .fence: "Sets posts and two rails along a path."
        case .roof: "Puts a roof with two slopes on an object and starts at its size."
        case .rope: "Twists three strands along a path."
        case .vine: "Grows a stem with folded leaves along a path. The leaves turn away from the wall."
        case .woodFence: "Sets upright posts along a path, with two boards from post to post."
        }
    }

    /// The last part but one of every fixed identity. 3 belongs to the window of the building.
    var mark: UInt8 {
        switch self {
        case .fence: 1
        case .roof: 2
        case .rope: 4
        case .vine: 5
        case .woodFence: 6
        }
    }

    public var groupID: NodeGroupID { .init(rawValue: UUID(uuid: (0x4D, 0x50, 0x47, 0x52, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 1, mark))) }

    public func group() throws -> GeometryNodeGroup {
        if let drawn = DrawnGroups.make(self) { return drawn }
        var graph = self == .fence ? GeometryStarter.fence.graph(path: .line) : roof()
        // The path stays outside, so that the group takes any curve.
        let inside = graph.nodes.filter { $0.kind != .groupOutput && $0.name != "Path" }.map(\.id)
        try graph.makeGroup(of: Set(inside), name: title, as: NodeID(rawValue: groupID.rawValue))
        let made = graph.groups[0]
        // New identities for the ends and links would make two copies of the same group look different.
        var ends: [NodeID: NodeID] = [:]
        for (i, node) in made.nodes.enumerated() where node.ports != nil {
            ends[node.id] = NodeID(rawValue: UUID(uuid: (0x4D, 0x50, 0x47, 0x45, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, self == .fence ? 1 : 2, UInt8(i + 1))))
        }
        return GeometryNodeGroup(id: groupID, name: title, nodes: made.nodes.map { node in
            GeometryNode(id: ends[node.id] ?? node.id, name: node.name, kind: node.kind, canvasPosition: node.canvasPosition, parameters: node.parameters,
                         fields: node.fields, muted: node.muted, group: node.group, ports: node.ports, each: node.each)
        }, links: made.links.enumerated().map { i, link in
            NodeLink(id: UUID(uuid: (0x4D, 0x50, 0x47, 0x4C, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, self == .fence ? 1 : 2, UInt8(i + 1))),
                     fromNodeID: ends[link.fromNodeID] ?? link.fromNodeID, fromSocket: link.fromSocket,
                     toNodeID: ends[link.toNodeID] ?? link.toNodeID, toSocket: link.toSocket)
        }, inputs: made.inputs.map { input in
            // A fence can be for a doll's house or a field. The sliders fit themselves to the value.
            var input = input
            if input.kind == .float, input.maximum != nil { input.maximum = 10_000 }
            input.panel = switch (self, input.id) {
            case (.roof, "width"), (.roof, "length"), (.roof, "along"), (.roof, "place"): "Size and Place"
            case (.roof, "material"): "Material"
            case (.fence, "post"), (.fence, "rail"): "Thickness"
            default: nil
            }
            return input
        })
    }

    /// Values that fit the object, where the group needs any.
    func values(fitting bounds: BoundingBox3d) -> [String: NodeValue] {
        guard self == .roof, bounds.max.x > bounds.min.x, bounds.max.z > bounds.min.z else { return [:] }
        let size = bounds.max - bounds.min, middle = (bounds.max + bounds.min) / 2, short = min(size.x, size.z)
        func fit(_ x: Double) -> NodeValue { .float(min(10_000, max(0.05, x))) }
        return ["width": fit(size.x), "length": fit(size.z), "height": fit(short * 0.45), "overhang": .float(min(10_000, short * 0.08)),
                "thickness": .float(min(10_000, max(0.001, short * 0.04))), "along": .bool(size.x > size.z),
                "place": .vec3(SIMD3(middle.x, bounds.max.y, middle.z))]
    }

    private func roof() -> GeometryNodeGraph {
        var build = GeometryStarter.Builder()
        let sheet = build.add("Two Halves", .primitiveGrid, 0, 0, ["width": .float(2), "depth": .float(2), "segX": .int(2), "segZ": .int(1)])
        // The sheet runs from -1 to 1 both ways. Its middle line is the ridge, and the edge of the wall lies at the height of the place.
        let slopes = build.add("Slopes", .setPosition, 1, 0, [:], .init(sockets: [
            .init(id: "width", name: "Width", value: .float(2)), .init(id: "length", name: "Length", value: .float(2)),
            .init(id: "height", name: "Height", value: .float(0.9)), .init(id: "overhang", name: "Overhang", value: .float(0.16)),
            .init(id: "along", name: "Ridge along the Width", value: .bool(false)), .init(id: "place", name: "Place", value: .vec3(SIMD3(0, 1, 0))),
            .init(id: "half", name: "Half", value: .float(0.5)), .init(id: "zero", name: "Zero", value: .float(0))
        ], nodes: [
            .init("width", .input, key: "width"), .init("length", .input, key: "length"), .init("height", .input, key: "height"),
            .init("overhang", .input, key: "overhang"), .init("along", .input, key: "along"), .init("place", .input, key: "place"),
            .init("half", .input, key: "half"), .init("zero", .input, key: "zero"),
            .init("start", .position), .init("sx", .x, inputs: ["vector": "start"]), .init("sz", .z, inputs: ["vector": "start"]),
            .init("across", .select, inputs: ["condition": "along", "a": "length", "b": "width"]),
            .init("ridge", .select, inputs: ["condition": "along", "a": "width", "b": "length"]),
            .init("wall", .multiply, inputs: ["a": "across", "b": "half"]), .init("end", .multiply, inputs: ["a": "ridge", "b": "half"]),
            .init("reachA", .add, inputs: ["a": "wall", "b": "overhang"]), .init("reachB", .add, inputs: ["a": "end", "b": "overhang"]),
            .init("u", .multiply, inputs: ["a": "sx", "b": "reachA"]), .init("v", .multiply, inputs: ["a": "sz", "b": "reachB"]),
            .init("away", .absolute, inputs: ["value": "u"]), .init("part", .divide, inputs: ["a": "away", "b": "wall"]),
            .init("drop", .multiply, inputs: ["a": "part", "b": "height"]), .init("y", .subtract, inputs: ["a": "height", "b": "drop"]),
            // Turned by a quarter, so that the outside stays outside.
            .init("minusU", .subtract, inputs: ["a": "zero", "b": "u"]),
            .init("x", .select, inputs: ["condition": "along", "a": "v", "b": "u"]), .init("z", .select, inputs: ["condition": "along", "a": "minusU", "b": "v"]),
            .init("shape", .combine, inputs: ["x": "x", "y": "y", "z": "z"]), .init("position", .addVectors, inputs: ["a": "shape", "b": "place"])
        ], outputs: ["position": "position"]))
        let thick = build.add("Thickness", .extrudeMesh, 2, 0, ["distance": .float(0.08)])
        let under = build.add("Underside", .flipFaces, 2, 1)
        let both = build.add("Both Sides", .joinGeometry, 3, 0)
        let closed = build.add("Close the Edges", .mergeByDistance, 4, 0, ["distance": .float(0.0001)])
        let color = build.add("Roof Material", .setMaterial, 5, 0, ["materialSlot": .int(0)])
        build.link(sheet, "Geometry", slopes, "Geometry")
        build.link(slopes, "Geometry", thick, "Geometry")
        build.link(slopes, "Geometry", under, "Geometry")
        build.link(thick, "Geometry", both, "GeometryA")
        build.link(under, "Geometry", both, "GeometryB")
        build.link(both, "Geometry", closed, "Geometry")
        build.link(closed, "Geometry", color, "Geometry")
        // The walls under the ridge, in the material of the house. A cylinder with three sides, laid down: its first
        // corner becomes the ridge, and the other two lie 0.866 to each side. Mirrored, because laying it down turns it inside out.
        let block = build.add("Gable Block", .primitiveCylinder, 0, 2, ["radius": .float(1), "height": .float(2), "segments": .int(3)])
        let gable = build.add("Gable Walls", .setPosition, 1, 2, [:], .init(sockets: [
            .init(id: "width", name: "Width", value: .float(2)), .init(id: "length", name: "Length", value: .float(2)),
            .init(id: "height", name: "Height", value: .float(0.9)), .init(id: "along", name: "Ridge along the Width", value: .bool(false)),
            .init(id: "place", name: "Place", value: .vec3(SIMD3(0, 1, 0))),
            .init(id: "half", name: "Half", value: .float(0.5)), .init(id: "zero", name: "Zero", value: .float(0)),
            .init(id: "side", name: "Corner to Wall", value: .float(-2 / 3.0.squareRoot()))
        ], nodes: [
            .init("width", .input, key: "width"), .init("length", .input, key: "length"), .init("height", .input, key: "height"), .init("side", .input, key: "side"),
            .init("along", .input, key: "along"), .init("place", .input, key: "place"), .init("half", .input, key: "half"), .init("zero", .input, key: "zero"),
            .init("start", .position), .init("sx", .x, inputs: ["vector": "start"]), .init("sy", .y, inputs: ["vector": "start"]), .init("sz", .z, inputs: ["vector": "start"]),
            .init("top", .greaterThan, inputs: ["a": "sz", "b": "zero"]),
            .init("across", .select, inputs: ["condition": "along", "a": "length", "b": "width"]),
            .init("ridge", .select, inputs: ["condition": "along", "a": "width", "b": "length"]),
            .init("wall", .multiply, inputs: ["a": "across", "b": "half"]), .init("end", .multiply, inputs: ["a": "ridge", "b": "half"]),
            .init("out", .multiply, inputs: ["a": "sx", "b": "side"]), .init("wide", .multiply, inputs: ["a": "out", "b": "wall"]), .init("u", .select, inputs: ["condition": "top", "a": "zero", "b": "wide"]),
            .init("v", .multiply, inputs: ["a": "sy", "b": "end"]), .init("y", .select, inputs: ["condition": "top", "a": "height", "b": "zero"]),
            .init("minusU", .subtract, inputs: ["a": "zero", "b": "u"]),
            .init("x", .select, inputs: ["condition": "along", "a": "v", "b": "u"]), .init("z", .select, inputs: ["condition": "along", "a": "minusU", "b": "v"]),
            .init("shape", .combine, inputs: ["x": "x", "y": "y", "z": "z"]), .init("position", .addVectors, inputs: ["a": "shape", "b": "place"])
        ], outputs: ["position": "position"]))
        let walled = build.add("Roof and Walls", .joinGeometry, 6, 1)
        let choice = build.add("Closed Ends", .switchGeometry, 7, 0, ["switch": .bool(true)])
        build.link(block, "Geometry", gable, "Geometry")
        build.link(color, "Geometry", walled, "GeometryA")
        build.link(gable, "Geometry", walled, "GeometryB")
        build.link(color, "Geometry", choice, "GeometryA")
        build.link(walled, "Geometry", choice, "GeometryB")
        build.finish(choice, column: 8)
        build.offer("height", "Height", .float(0.9), 0...10_000, [.init(slopes, .field, key: "height"), .init(gable, .field, key: "height")])
        build.offer("overhang", "Overhang", .float(0.16), 0...10_000, [.init(slopes, .field, key: "overhang")])
        build.offer("thickness", "Thickness", .float(0.08), 0.001...10_000, [.init(thick, key: "distance")])
        build.offer("ends", "Closed Ends", .bool(true), nil, [.init(choice, key: "switch")])
        build.offer("width", "Width", .float(2), 0.05...10_000, [.init(slopes, .field, key: "width"), .init(gable, .field, key: "width")])
        build.offer("length", "Length", .float(2), 0.05...10_000, [.init(slopes, .field, key: "length"), .init(gable, .field, key: "length")])
        build.offer("along", "Ridge along the Width", .bool(false), nil, [.init(slopes, .field, key: "along"), .init(gable, .field, key: "along")])
        build.offer("place", "Place", .vec3(SIMD3(0, 1, 0)), nil, [.init(slopes, .field, key: "place"), .init(gable, .field, key: "place")])
        build.offer("material", "Material Slot", .int(0), 0...255, [.init(color, key: "materialSlot")])
        return GeometryNodeGraph(name: title, nodes: build.nodes, links: build.links, inputs: build.inputs)
    }
}

/// How a group meets what an object already shows.
public enum GeometryGroupPlacement: String, CaseIterable, Sendable {
    /// What the object shows goes through the group.
    case through
    /// The group is shown together with what is there.
    case add
    /// Only the group is shown. The nodes from before stay in the graph.
    case replace
}

public extension DocumentSnapshot {
    /// The groups of this project and the ready ones it does not use yet.
    func geometryGroupsToAdd() -> (project: [GeometryNodeGroup], ready: [GeometryReadyGroup]) {
        // Groups that only wait inside one of the library are not offered by themselves.
        let marked = Set(markedGroupIDs), used = Set(objects.values.flatMap { $0.kind.meshData?.geometryGraph?.groups.map(\.id) ?? [] })
        let mine = geometryGroups.filter { marked.contains($0.id) || used.contains($0.id) }, known = Set(mine.map(\.id))
        return (mine, GeometryReadyGroup.allCases.filter { !known.contains($0.groupID) })
    }

    /// The definitions behind `geometryGroupsToAdd`.
    func geometryGroupSource() -> [GeometryNodeGroup] {
        let all = geometryGroups, known = Set(all.map(\.id))
        return all + GeometryReadyGroup.allCases.filter { !known.contains($0.groupID) }.compactMap { try? $0.group() }
    }

    /// The graph of an object with a group at its end, connected so that it shows something at once.
    /// `arriving` holds groups that are not in this project yet. `plainPath` leaves curves of the scene alone.
    func addingGeometryGroup(_ id: NodeGroupID, to object: ObjectID, placement: GeometryGroupPlacement? = nil, values: [String: NodeValue] = [:],
                             node: NodeID = .init(), from arriving: [GeometryNodeGroup] = [], plainPath: Bool = false) throws -> GeometryNodeGraph {
        guard let host = objects[object], let data = host.kind.meshData else { throw PolyCoreError.invalidOperation("Choose an object with geometry.") }
        let isCurve = curveSource(for: object) != nil
        var graph = data.geometryGraph ?? {
            let input = GeometryNode(name: "Group Input", kind: .groupInput, canvasPosition: SIMD2(40, 120))
            let output = GeometryNode(name: "Group Output", kind: .groupOutput, canvasPosition: SIMD2(360, 120))
            return GeometryNodeGraph(name: "\(host.name) Nodes", nodes: [input, output],
                                     links: [NodeLink(fromNodeID: input.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
        }()
        guard let end = graph.nodes.firstIndex(where: { $0.kind == .groupOutput }) else { throw PolyCoreError.invalidOperation("Add an output to the graph first.") }
        let place = graph.nodes[end].canvasPosition
        try graph.addGroup(id, from: arriving + geometryGroupSource(), at: place, node: node)
        guard let group = graph.group(id), let result = group.outgoing.first(where: { $0.type == .geometry }) ?? group.outgoing.first(where: { $0.type == .curve }) else {
            throw PolyCoreError.invalidOperation("This group makes points. Add it in the node editor and put something on them.")
        }
        let output = graph.nodes[end].id, now = graph.links.first { $0.toNodeID == output && $0.toSocket == "Geometry" }
        let entry = group.incoming.first { $0.type == .geometry }
        let how = placement ?? (entry != nil ? .through : isCurve && data.geometryGraph == nil ? .replace : .add)
        guard how != .through || entry != nil else { throw PolyCoreError.invalidOperation("No geometry goes into “\(group.name)”. Add it to what is there, or replace it.") }
        let row = graph.nodes.count - 1
        // Below the wire that goes past it.
        if how == .add { graph.nodes[row].canvasPosition.y += 90 }
        if let ready = GeometryReadyGroup.allCases.first(where: { $0.groupID == id }), let mesh = meshes[data.meshID] {
            // An edited version may have other settings, so take only what still fits.
            let body = group.body(with: graph.groups)
            for (key, value) in ready.values(fitting: mesh.bounds) where group.inputs.first(where: { $0.id == key }).map({ body.narrowed($0).accepts(value) }) == true {
                graph.nodes[row].parameters[key] = value
            }
        }
        graph.nodes[row].parameters.merge(values) { $1 }
        // Shown on the object, so that nobody has to open the graph to change them.
        for input in group.inputs {
            let known = graph.inputs.contains { $0.name == input.name }
            try graph.expose(.init(node, key: input.id), name: known ? "\(group.name) \(input.name)" : input.name)
        }
        graph.links.removeAll { $0.toNodeID == output && $0.toSocket == "Geometry" }
        if how == .through, let now, let entry {
            graph.links.append(NodeLink(fromNodeID: now.fromNodeID, fromSocket: now.fromSocket, toNodeID: node, toSocket: entry.id))
        }
        for (i, port) in group.incoming.filter({ $0.type == .curve }).enumerated() {
            // Its own curve, the first other one in the scene, or a straight line that can be swapped.
            var path = GeometryNode.fresh(isCurve ? .objectCurve : .curveLine, at: place + SIMD2(-262, 250 * Double(i + 1)))
            if !isCurve, !plainPath, let other = objectOrder.first(where: { $0 != object && curveSource(for: $0) != nil }) {
                path = .fresh(.objectCurve, at: path.canvasPosition)
                path.parameters["object"] = .string(other.uuidString)
            } else if !isCurve {
                path.parameters["start"] = .vec3(SIMD3(-2, 0, 0))
                path.parameters["end"] = .vec3(SIMD3(2, 0, 0))
            }
            path.name = port.name
            graph.nodes.append(path)
            graph.links.append(NodeLink(fromNodeID: path.id, fromSocket: "Curve", toNodeID: node, toSocket: port.id))
        }
        var last = (node: node, socket: result.id), step = 262.0
        func follow(_ kind: GeometryNodeKind, _ socket: String) {
            let next = GeometryNode.fresh(kind, at: place + SIMD2(step, 0))
            graph.nodes.append(next)
            graph.links.append(NodeLink(fromNodeID: last.node, fromSocket: last.socket, toNodeID: next.id, toSocket: socket))
            last = (next.id, "Geometry")
            step += 262
        }
        if result.type == .curve { follow(.curveToMesh, "Curve") }
        if how == .add, let now {
            follow(.joinGeometry, "GeometryB")
            graph.links.append(NodeLink(fromNodeID: now.fromNodeID, fromSocket: now.fromSocket, toNodeID: last.node, toSocket: "GeometryA"))
        }
        graph.links.append(NodeLink(fromNodeID: last.node, fromSocket: last.socket, toNodeID: output, toSocket: "Geometry"))
        graph.nodes[graph.nodes.firstIndex { $0.id == output }!].canvasPosition.x = place.x + step
        try graph.validateForEvaluation()
        return graph
    }
}
