import Foundation

public enum GeometryFieldType: String, CaseIterable, Codable, Sendable, Hashable {
    case float, int, bool, vec3, color

    public var numeric: Bool { self == .int || self == .float }
}

public extension NodeValue {
    var fieldType: GeometryFieldType? {
        switch self {
        case .float: .float
        case .int: .int
        case .bool: .bool
        case .vec3: .vec3
        case .color: .color
        case .string: nil
        }
    }

    var isFiniteValue: Bool {
        switch self {
        case .float(let x): x.isFinite
        case .vec3(let p): p.isFinite
        case .color(let p): p.x.isFinite && p.y.isFinite && p.z.isFinite && p.w.isFinite
        default: true
        }
    }
}

private func fieldFailure(_ text: String) -> PolyCoreError { .invalidOperation(text) }

private let fieldGroupDepthLimit = 12

// Cached types can hide nesting from the active call stack. Each body
// completed before its callers, so one forward pass finds the longest path
// per group. Equal paths keep the first node in source order.
private func validateFieldGroupDepth(_ completed: [GeometryFieldGroup]) throws {
    guard completed.count > fieldGroupDepthLimit else { return }
    var paths: [String: [String]] = [:]
    for group in completed {
        var longest: [String] = []
        for node in group.nodes where node.op == .group || node.op == .repeatZone || node.op == .simulationZone {
            if let key = node.key, let path = paths[key], path.count > longest.count {
                longest = path
            }
        }
        let path = [group.id] + longest
        guard path.count <= fieldGroupDepthLimit else {
            throw fieldFailure("Recursive or deeply nested group path: \(path.joined(separator: " → ")).")
        }
        paths[group.id] = path
    }
}

public extension GeometryFieldProgram {
    func validate() throws { _ = try nodeTypes() }

    func nodeTypes(in groupID: String? = nil) throws -> [String: GeometryFieldType] {
        var requested: [String: GeometryFieldType]?
        guard version == 1, groups.count <= 64, !outputs.isEmpty, outputs.count <= 128,
              nodes.count + groups.reduce(0, { $0 + $1.nodes.count }) <= 1024 else {
            throw fieldFailure("Unsupported field version, empty output or excessive field graph size.")
        }
        var registry: [String: GeometryFieldGroup] = [:]
        for group in groups {
            guard group.id != "root", validIdentifier(group.id), registry.updateValue(group, forKey: group.id) == nil else {
                throw fieldFailure("Invalid or duplicate group ID '\(group.id)'.")
            }
        }
        var groupTypes: [String: GeometryFieldType] = [:]
        var completed: [GeometryFieldGroup] = []
        var building: [String] = []
        var depth = 0

        func groupType(_ group: GeometryFieldGroup) throws -> GeometryFieldType {
            if let cached = groupTypes[group.id] { return cached }
            guard building.count < fieldGroupDepthLimit, !building.contains(group.id) else {
                throw fieldFailure("Recursive or deeply nested group path: \((building + [group.id]).joined(separator: " → ")).")
            }
            building.append(group.id)
            defer { building.removeLast() }
            let types = try scope(group.nodes, sockets: group.sockets, name: group.id)
            if group.id == groupID { requested = types }
            guard let result = types[group.output] else {
                throw fieldFailure("Missing output '\(group.id).\(group.output)'.")
            }
            groupTypes[group.id] = result
            completed.append(group)
            return result
        }

        func scope(_ nodes: [GeometryFieldNode], sockets: [GeometryFieldSocket], name: String) throws -> [String: GeometryFieldType] {
            var inputs: [String: GeometryFieldType] = [:]
            var local: [String: GeometryFieldNode] = [:]
            var captures: [String: String] = [:]
            var types: [String: GeometryFieldType] = [:]
            var active = Set<String>()
            var path: [String] = []
            guard sockets.count <= 128 else { throw fieldFailure("Too many sockets on '\(name)'.") }
            for socket in sockets {
                guard validIdentifier(socket.id), socket.value.isFiniteValue, let type = socket.value.fieldType,
                      inputs.updateValue(type, forKey: socket.id) == nil else {
                    throw fieldFailure("Invalid or duplicate input socket '\(name).\(socket.id)'.")
                }
            }
            for node in nodes {
                guard validIdentifier(node.id), local.updateValue(node, forKey: node.id) == nil else {
                    throw fieldFailure("Invalid or duplicate field node '\(name).\(node.id)'.")
                }
                guard node.inputs.count <= 128, node.inputs.keys.allSatisfy(validIdentifier),
                      node.inputs.values.allSatisfy(validIdentifier), node.key.map(validIdentifier) ?? true,
                      node.value?.isFiniteValue != false else {
                    throw fieldFailure("Invalid or excessive field inputs on '\(name).\(node.id)'.")
                }
                if node.op == .capture, let key = node.key {
                    guard validIdentifier(key), captures.updateValue(node.id, forKey: key) == nil else {
                        throw fieldFailure("Invalid or duplicate attribute '\(name).\(key)'.")
                    }
                }
            }
            // Keep unresolved nodes off the worker stack. Ask for one dependency
            // at a time so short-circuit checks still report the same first error.
            // Only uncached nodes count towards the shared depth across groups.
            struct Dependency: Error {
                let id: String
                let port: String
            }
            var pending: [GeometryFieldNode] = []
            func push(_ id: String) throws {
                guard let node = local[id] else {
                    throw fieldFailure("Missing field source '\(id)' at \(path.last ?? name).")
                }
                let label = "\(name).\(id)"
                guard depth < 96, active.insert(id).inserted else {
                    throw fieldFailure("Field cycle or depth limit: \((path + [label]).joined(separator: " → ")).")
                }
                depth += 1
                pending.append(node)
            }
            func infer(_ node: GeometryFieldNode) throws -> GeometryFieldType {
                let label = "\(name).\(node.id)"
                var used = Set<String>()
                func input(_ port: String) throws -> GeometryFieldType {
                    used.insert(port)
                    guard let target = node.inputs[port] else { throw fieldFailure("Missing socket '\(label).\(port)'.") }
                    guard let type = types[target] else { throw Dependency(id: target, port: "\(label).\(port)") }
                    return type
                }
                func check(_ condition: Bool, _ expected: String) throws {
                    if !condition { throw fieldFailure("Invalid field '\(label)' (\(node.op.rawValue)). Expected \(expected).") }
                }
                let type: GeometryFieldType
                switch node.op {
                case .constant:
                    guard let value = node.value, value.isFiniteValue, let t = value.fieldType else {
                        throw fieldFailure("Invalid constant '\(label)'.")
                    }
                    type = t
                case .input:
                    guard let key = node.key, let t = inputs[key] else { throw fieldFailure("Missing socket on '\(label)'.") }
                    type = t
                case .index, .elementID, .materialIndex: type = .int
                case .position, .normal, .uv: type = .vec3
                case .mask, .faceArea, .edgeLength: type = .float
                case .random:
                    try check(try input("seed") == .int, "an integer seed")
                    type = .float
                case .add, .subtract, .multiply, .divide, .minimum, .maximum, .lessThan, .greaterThan:
                    try check(try input("a").numeric && input("b").numeric, "numeric a and b")
                    type = node.op == .lessThan || node.op == .greaterThan ? .bool : .float
                case .equal:
                    try check(try input("a") == input("b"), "matching a and b")
                    type = .bool
                case .and, .or:
                    try check(try input("a") == .bool && input("b") == .bool, "boolean a and b")
                    type = .bool
                case .not:
                    try check(try input("value") == .bool, "a boolean")
                    type = .bool
                case .select:
                    type = try input("a")
                    try check(try input("b") == type && input("condition") == .bool, "matching a and b and a boolean condition")
                case .x, .y, .z, .length:
                    try check(try input("vector") == .vec3, "a 3D vector")
                    type = .float
                case .mixColor:
                    try check(try input("a") == .color && input("b") == .color && input("factor").numeric, "colors and numeric factor")
                    type = .color
                case .capture:
                    type = try input("value")
                case .attribute:
                    guard let key = node.key, let source = captures[key] else { throw fieldFailure("Unknown attribute on '\(label)'.") }
                    guard let captured = types[source] else { throw Dependency(id: source, port: "\(label).attribute") }
                    type = captured
                case .group, .repeatZone, .simulationZone:
                    guard let key = node.key, let body = registry[key] else { throw fieldFailure("Missing group on '\(label)'.") }
                    type = try groupType(body)
                    if node.op != .group {
                        try check(try input("initial") == type && body.sockets.contains { $0.id == "state" && $0.value.fieldType == type },
                                  "matching initial, state and result types")
                        try check(!body.sockets.contains { $0.id == "initial" }, "a body without a reserved initial socket")
                        if node.op == .repeatZone { try check((0...4096).contains(node.iterations ?? -1), "0–4096 iterations") }
                        if node.op == .simulationZone { try check(name == "root", "a top-level simulation zone") }
                    }
                    for socket in body.sockets {
                        if node.op != .group && socket.id == "state" { continue }
                        if node.op != .group && socket.id == "step" {
                            try check(socket.value.fieldType == .int, "an integer step")
                        } else if node.inputs[socket.id] != nil {
                            try check(try input(socket.id) == socket.value.fieldType, "matching group socket '\(socket.id)'")
                        }
                    }
                case .sine, .cosine, .floor, .absolute:
                    try check(try input("value").numeric, "a number")
                    type = .float
                case .power, .modulo:
                    try check(try input("a").numeric && input("b").numeric, "numeric a and b")
                    type = .float
                case .clamp, .mapRange, .combine:
                    for port in node.op.scenePorts { try check(try input(port).numeric, "a number for \(port)") }
                    if node.op == .mapRange {
                        try check(node.key.map { FieldEasing(rawValue: $0) != nil } ?? true, "linear, smooth or smoother")
                    }
                    type = node.op == .combine ? .vec3 : .float
                case .dot, .cross, .addVectors, .subtractVectors:
                    try check(try input("a") == .vec3 && input("b") == .vec3, "3D vectors")
                    type = node.op == .dot ? .float : .vec3
                case .normalize:
                    try check(try input("vector") == .vec3, "a 3D vector")
                    type = .vec3
                case .scaleVector:
                    try check(try input("vector") == .vec3 && input("scale").numeric, "a 3D vector and a number")
                    type = .vec3
                case .noise, .voronoi:
                    try check(try input("vector") == .vec3 && input("scale").numeric && input("seed") == .int,
                              "a 3D vector, a number for scale and an integer seed")
                    type = .float
                case .storedValue:
                    try check(node.value?.stringValue.map(GeometryStoredValue.validName) ?? false, "the name of a stored value")
                    guard let kind = node.key.flatMap(GeometryFieldType.init(rawValue:)) else {
                        throw fieldFailure("Choose what kind of value '\(label)' reads: \(GeometryFieldType.allCases.map(\.rawValue).joined(separator: ", ")).")
                    }
                    type = kind
                case .curveParameter: type = .float
                case .curveTangent: type = .vec3
                case .nearestPosition, .nearestNormal, .nearestDistance, .sampleNearest:
                    try check(try input("vector") == .vec3, "a 3D vector")
                    try check(node.key.map { UUID(uuidString: $0) != nil } ?? true, "an object ID")
                    if node.op == .sampleNearest {
                        let attribute = node.value?.stringValue.flatMap(FieldSurfaceAttribute.init(rawValue:))
                        try check(attribute != nil, "one of \(FieldSurfaceAttribute.allCases.map(\.rawValue).joined(separator: ", "))")
                        type = attribute!.type
                    } else { type = node.op == .nearestDistance ? .float : .vec3 }
                case .raycastPosition, .raycastNormal, .raycastDistance, .raycastHit:
                    try check(try input("origin") == .vec3 && input("direction") == .vec3, "3D vectors")
                    try check(node.key.map { UUID(uuidString: $0) != nil } ?? true, "an object ID")
                    try check(node.value.map { ($0.floatValue ?? 0) > 0 } ?? true, "a positive longest distance")
                    type = switch node.op {
                    case .raycastHit: .bool
                    case .raycastDistance: .float
                    default: .vec3
                    }
                }
                try check(used == Set(node.inputs.keys), "only declared input sockets. Check \(node.inputs.keys.sorted())")
                if node.muted {
                    let bypass = node.inputs["a"] ?? node.inputs["value"] ?? node.inputs["initial"] ?? node.inputs["vector"]
                    guard let bypass, types[bypass] == type else { throw fieldFailure("No compatible mute bypass on '\(label)'.") }
                }
                return type
            }
            // Groups nest. Type a body before infer's large frame is on the stack.
            // infer asks for the body first, so the first error stays the same.
            func typeBody(of node: GeometryFieldNode) throws {
                guard node.op == .group || node.op == .repeatZone || node.op == .simulationZone,
                      let key = node.key, let body = registry[key] else { return }
                _ = try groupType(body)
            }
            for node in nodes where types[node.id] == nil {
                try push(node.id)
                while let current = pending.last {
                    do {
                        try typeBody(of: current)
                        types[current.id] = try infer(current)
                        pending.removeLast()
                        active.remove(current.id)
                        depth -= 1
                        if !pending.isEmpty { path.removeLast() }
                    } catch let source as Dependency {
                        path.append(source.port)
                        try push(source.id)
                    }
                }
            }
            return types
        }

        for group in groups { _ = try groupType(group) }
        let types = try scope(nodes, sockets: sockets, name: "root")
        for (port, source) in outputs {
            guard validIdentifier(port), let type = types[source] else { throw fieldFailure("Invalid viewer link '\(source) → \(port)'.") }
            switch port {
            case "selection" where type != .bool, "color" where type != .color,
                 "density" where !type.numeric, "scale" where !type.numeric:
                throw fieldFailure("Wrong output type \(type.rawValue) for '\(port)'.")
            default: break
            }
        }
        if groupID != nil && requested == nil { throw fieldFailure("Unknown field group.") }
        // Keep all existing scope, output and lookup diagnostics ahead of this check.
        try validateFieldGroupDepth(completed)
        return requested ?? types
    }

    private func validIdentifier(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy { b in
            (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 45 || b == 95
        }
    }
}

public extension GeometryNodeKind {
    var inputSockets: [String: NodeSocketType] {
        switch self {
        case .groupInput, .primitiveCube, .primitiveSphere, .primitiveCone, .primitiveCylinder, .primitiveGrid, .primitiveTorus, .curveSpline,
             .curveLine, .curveCircle, .objectCurve, .objectInfo, .collectionInfo, .group: [:]
        case .resampleCurve, .trimCurve, .setCurveRadius, .curveToPoints, .storeOnCurve: ["Curve": .curve]
        case .curveToMesh: ["Curve": .curve, "Profile": .curve]
        case .storeOnPoints: ["Points": .points]
        case .instanceOnPoints: ["Points": .points, "Instance": .geometry]
        case .joinGeometry, .booleanOp, .switchGeometry: ["GeometryA": .geometry, "GeometryB": .geometry]
        default: ["Geometry": .geometry]
        }
    }

    var outputSockets: [String: NodeSocketType] {
        switch self {
        case .groupOutput, .group: [:]
        case .distributePointsOnFaces, .curveToPoints, .storeOnPoints: ["Points": .points]
        case .curveLine, .curveCircle, .objectCurve, .resampleCurve, .trimCurve, .setCurveRadius,
             .meshEdgesToCurve, .storeOnCurve: ["Curve": .curve]
        case .separateGeometry: ["Selected": .geometry, "Rest": .geometry]
        default: ["Geometry": .geometry]
        }
    }

    var bypassSocket: String? {
        if outputSockets["Curve"] == .curve, inputSockets["Curve"] == .curve { return "Curve" }
        if outputSockets["Points"] == .points, inputSockets["Points"] == .points { return "Points" }
        if outputSockets["Geometry"] != .geometry { return nil }
        if inputSockets["Geometry"] == .geometry { return "Geometry" }
        if inputSockets["GeometryA"] == .geometry { return "GeometryA" }
        return nil
    }
}

public extension GeometryNodeGraph {
    func canonicalData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    func validateForEvaluation() throws {
        try validateGroups()
        try validateNodes(inGroup: false)
    }

    /// Checks the nodes, links and inputs, but not the groups they use.
    internal func validateNodes(inGroup: Bool) throws {
        guard (1...2).contains(formatVersion), nodes.count <= 16384, links.count <= 65536,
              Set(links.map(\.id)).count == links.count else {
            throw fieldFailure("Unsupported geometry graph version, size or duplicate link.")
        }
        if case .failure(let cycle) = topologicalOrder() { throw fieldFailure(cycle.message) }
        let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        for node in nodes {
            guard node.canvasPosition.x.isFinite, node.canvasPosition.y.isFinite,
                  node.parameters.values.allSatisfy(\.isFiniteValue) else { throw fieldFailure("Non-finite value at '\(node.name)'.") }
            if let value = node.parameters["distanceMin"] {
                guard formatVersion >= 2, node.kind == .distributePointsOnFaces,
                      let distance = value.floatValue, distance >= 0,
                      distance == 0 || (distance * distance).isNormal else {
                    throw fieldFailure("Use a finite, nonnegative Distance Min on a version 2 distribution node.")
                }
            }
            if node.kind == .realizeInstances, let value = node.parameters["depth"] {
                guard formatVersion >= 2, case .int(let depth) = value,
                      (0...16384).contains(depth) else {
                    throw fieldFailure("Realization depth must be a whole number from 0 through 16384.")
                }
            }
            if formatVersion == 1 {
                guard node.fields == nil, !node.muted, node.kind != .realizeInstances, node.kind != .group, !node.kind.needsSceneGraph else {
                    throw fieldFailure("Upgrade the graph to version 2 to use '\(node.name)'.")
                }
                continue
            }
            guard (node.kind == .group) == (node.group != nil), node.ports == nil || inGroup && [.groupInput, .groupOutput].contains(node.kind) else {
                throw fieldFailure("Only a group node names a group, and only a group lists what goes in and out: '\(node.name)'.")
            }
            if node.muted, !canMute(node) { throw fieldFailure("No geometry bypass for '\(node.name)'.") }
            if let fields = node.fields {
                let accepted = node.kind.fieldOutputs
                guard !accepted.isEmpty else {
                    throw fieldFailure("Field program attached to unsupported node '\(node.name)'.")
                }
                let types = try fields.nodeTypes()
                if ![.distributePointsOnFaces, .instanceOnPoints].contains(node.kind) {
                    guard fields.outputs.keys.contains(where: { accepted[$0] != nil }) else {
                        throw fieldFailure("The fields on '\(node.name)' need an output named \(accepted.keys.sorted().joined(separator: " or ")).")
                    }
                    for (port, source) in fields.outputs {
                        guard let expected = accepted[port], let type = types[source] else { continue }
                        // Any kind of value can be stored.
                        if node.kind.storesValue, port == "value" { continue }
                        guard type == expected || type.numeric && expected.numeric else {
                            throw fieldFailure("The '\(port)' field on '\(node.name)' must be \(expected.rawValue), not \(type.rawValue).")
                        }
                    }
                }
            }
            if node.each != nil { try validateParts(of: node) }
            if node.kind == .group { try validateSettings(ofGroup: node) } else { try node.validateSettings() }
            if node.kind == .realizeInstances {
                for key in ["start", "count"] {
                    guard let value = node.parameters[key] else { continue }
                    guard case .int(let n) = value, n >= 0 else { throw fieldFailure("Invalid '\(node.name).\(key)' range.") }
                }
            }
        }
        try validateInputs()
        if formatVersion == 1 { return }
        var incoming: [NodeID: Set<String>] = [:]
        for link in links {
            let from = byID[link.fromNodeID], to = byID[link.toNodeID]
            guard let output = from.flatMap({ outputSockets(of: $0)[link.fromSocket] }),
                  output == to.flatMap({ inputSockets(of: $0)[link.toSocket] }),
                  incoming[link.toNodeID, default: []].insert(link.toSocket).inserted else {
                throw fieldFailure("Missing, incompatible or duplicate geometry link \(from?.name ?? "?").\(link.fromSocket) → \(to?.name ?? "?").\(link.toSocket).")
            }
        }
    }
}

public extension GeometryFieldNode {
    func inputSocketIDs(in program: GeometryFieldProgram) -> [String] {
        switch op {
        case .random: ["seed"]
        case .add, .subtract, .multiply, .divide, .minimum, .maximum, .lessThan, .greaterThan, .equal, .and, .or: ["a", "b"]
        case .not, .capture: ["value"]
        case .select: ["condition", "a", "b"]
        case .x, .y, .z, .length: ["vector"]
        case .mixColor: ["a", "b", "factor"]
        case .group: program.groups.first { $0.id == key }?.sockets.map(\.id) ?? []
        case .repeatZone, .simulationZone:
            ["initial"] + (program.groups.first { $0.id == key }?.sockets.map(\.id).filter { $0 != "state" && $0 != "step" } ?? [])
        default: op.scenePorts
        }
    }
}
