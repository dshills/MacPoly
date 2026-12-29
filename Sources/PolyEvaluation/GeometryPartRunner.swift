import Foundation
import PolyCore
import simd

/// Runs a group once for every part of what comes in. Parts with equal geometry and equal settings share one result,
/// so a facade with four kinds of windows works out four windows, however many copies it has.
struct GeometryPartRunner {
    struct Outcome {
        var mesh: MeshHandle
        var sets: [GeometryInstanceSet]
        var held: StoredValueFlow.Held
    }

    let graph: GeometryNodeGraph
    let node: GeometryNode
    let each: GeometryEachPart
    let id: MeshID
    let maxTriangles: Int
    let lookups: GeometrySurfaceLookups
    /// Evaluates the inside of the group for one part.
    let evaluate: (GeometryNodeGraph, MeshHandle, StoredValueFlow.Held) throws -> GeometryGraphEvaluationResult

    private struct Part {
        let id: UInt64
        let size: SIMD3<Double>
        let place: SIMD3<Double>
        var turn = SIMD3<Double>.zero
        let stored: (String) throws -> NodeValue
    }

    func run(mesh: MeshHandle?, sets: [GeometryInstanceSet], held: StoredValueFlow.Held, budget: inout Int) throws -> Outcome {
        if each.part == .copy { return try copies(mesh, sets, held, &budget) }
        guard let mesh, mesh.faceCount > 0 else {
            guard sets.isEmpty else { throw problem("There are only copies here. Choose Every Copy, or add Realize Instances before it.") }
            return Outcome(mesh: .empty(id: id), sets: [], held: .init())
        }
        var result = each.placed ? try placed(mesh, held, &budget) : try surfaces(mesh, held, &budget)
        // Copies that come along with a surface are not parts of it. They pass through.
        result.held.rowsMayOmitCopies = held.rowsMayOmitCopies || !result.sets.isEmpty
        result.sets = sets + result.sets
        return result
    }

    private func problem(_ text: String) -> PolyCoreError { .invalidOperation("“\(node.name)” runs once for each part. \(text)") }

    /// Six digits, so that parts that are equal but for rounding can share a result.
    private static func tidy(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        let step = pow(10, (log10(x)).rounded(.down) - 5)
        return (x / step).rounded() * step
    }

    // MARK: Settings of one part

    private func settings(_ part: Part, number: Int, count: Int) throws -> [String: NodeValue] {
        guard let group = graph.group(of: node) else { return [:] }
        let body = group.body(with: graph.groups)
        var result: [String: NodeValue] = [:]
        for (key, source) in each.settings {
            guard let input = group.inputs.first(where: { $0.id == key }) else { continue }
            let value: NodeValue
            switch source.kind {
            case .number: value = .float(Double(number) + (source.low ?? 0))
            case .count: value = .float(Double(count))
            case .random:
                var x = part.id &+ (UInt64(truncatingIfNeeded: source.seed ?? 0) &* 0x9e3779b97f4a7c15) &+ 0x9e3779b97f4a7c15
                x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
                x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
                let share = Double((x ^ (x >> 31)) >> 11) * 0x1p-53
                let low = source.low ?? 0, high = max(low, source.high ?? 1)
                // Every whole number has the same chance, the highest one included.
                value = input.kind == .int ? .int(Int(min(high, (low + share * (high - low + 1)).rounded(.down))))
                    : input.kind == .bool ? .bool(low + share * (high - low) > 0.5) : .float(low + share * (high - low))
            case .stored: value = try part.stored(source.name ?? "")
            case .width: value = .float(Self.tidy(part.size.x))
            case .height: value = .float(Self.tidy(part.size.y))
            case .depth: value = .float(Self.tidy(part.size.z))
            case .place: value = .vec3(part.place)
            case .turn: value = .vec3(part.turn)
            }
            let type: GeometryFieldType = switch input.kind {
            case .int: .int
            case .bool: .bool
            case .vec3: .vec3
            case .color: .color
            default: .float
            }
            guard let fitting = value.converted(to: type) else {
                throw problem("“\(source.name ?? source.kind.title)” cannot set \(input.name), because it holds a \(value.fieldType?.plainName ?? "text").")
            }
            result[key] = body.clamped(fitting, for: input)
        }
        return result
    }

    private struct Key: Hashable {
        let mesh: ObjectIdentifier
        let settings: [String: NodeValue]
        let values: [String: NodeValue]
    }

    private func result(_ mesh: MeshHandle, _ settings: [String: NodeValue], _ held: StoredValueFlow.Held) throws -> GeometryGraphEvaluationResult {
        try Task.checkCancellation()
        guard let body = graph.partBody(of: node, settings: settings) else { throw problem("Its group is missing.") }
        do {
            let result = try evaluate(body, mesh, held)
            guard result.realizedSources.allSatisfy({ $0.color == .one }) else {
                throw PolyCoreError.invalidOperation("Copies with a color of their own cannot be made real inside it.")
            }
            return result
        } catch let error as PolyCoreError { throw problem(error.errorDescription ?? "\(error)") }
    }

    private func limited(_ count: Int) throws {
        guard count <= GeometryEachPart.resultLimit else {
            throw PolyCoreError.geometryFailure(status: .limitExceeded, message:
                "“\(node.name)” would need more than \(GeometryEachPart.resultLimit) different results. Use fewer parts, or settings with fewer different values.", diagnostics: [])
        }
    }

    // MARK: Copies

    // Equal settings share one evaluated prototype. Keep consecutive depth
    // runs separate so partial realization still consumes the original levels.
    private struct Copies {
        var runs: [(depth: Int, placements: [RenderPlacement])] = []
        var count = 0

        mutating func append(_ placement: RenderPlacement, depth: Int) {
            if runs.last?.depth != depth { runs.append((depth, [])) }
            runs[runs.count - 1].placements.append(placement)
            count += 1
        }
    }

    private func copies(_ mesh: MeshHandle?, _ sets: [GeometryInstanceSet], _ held: StoredValueFlow.Held, _ budget: inout Int) throws -> Outcome {
        guard !sets.isEmpty else {
            guard (mesh?.faceCount ?? 0) == 0 else { throw problem("There are no copies here. Connect Instance on Points, or choose Every Face or Every Separate Piece.") }
            return Outcome(mesh: .empty(id: id), sets: [], held: held)
        }
        let count = sets.reduce(0) { $0 + $1.placements.count }
        let readsValues = graph.partBody(of: node, settings: [:])?.usesStoredValues == true
        var order: [Key] = [], members: [Key: Copies] = [:], sources: [Key: MeshHandle] = [:], number = 0
        for set in sets {
            let extent = set.prototype.bounds.extents
            for placement in set.placements {
                if number & 4095 == 0 { try Task.checkCancellation() }
                let m = placement.localMatrix.placementMatrix
                func length(_ c: SIMD4<Double>) -> Double { simd_length(SIMD3(c.x, c.y, c.z)) }
                let part = Part(id: placement.stableID,
                                size: extent * SIMD3(length(m.columns.0), length(m.columns.1), length(m.columns.2)),
                                place: SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)) { name in
                    guard let layer = held.rows.layers[name] else { throw missing(name, held.rows.layers.keys.sorted(), "copies") }
                    return layer.value(placement.stableID) ?? .nothing(layer.column.type ?? .float)
                }
                let whole = readsValues ? held.rows.layers.compactMapValues { $0.value(placement.stableID) } : [:]
                let key = Key(mesh: ObjectIdentifier(set.prototype), settings: try settings(part, number: number, count: count), values: whole)
                if members[key] == nil {
                    order.append(key)
                    sources[key] = set.prototype
                    try limited(order.count)
                }
                members[key, default: Copies()].append(placement, depth: set.depth)
                number += 1
            }
        }
        var made: [GeometryInstanceSet] = [], after = held
        for key in order {
            let source = sources[key]!, own = members[key]!
            var values = held.shared[key.mesh] ?? StoredMeshValues(mesh: source)
            for (name, value) in key.values where values.layers[name] == nil { values.layers[name] = .init(domain: .face, column: .uniform(value)) }
            let result = try result(source, key.settings, .init(mesh: values, shared: held.shared))
            if result.mesh.faceCount > 0 {
                guard own.count <= budget else { throw tooMany() }
                budget -= own.count
                for run in own.runs {
                    var set = try GeometryInstanceSet(prototype: result.mesh, placements: run.placements)
                    set.depth = run.depth
                    made.append(set)
                }
                if let values = result.held?.mesh { after.shared[ObjectIdentifier(result.mesh)] = values }
            }
            after.shared.merge(result.held?.shared ?? [:]) { first, _ in first }
            for inner in result.instanceSets where !inner.placements.isEmpty {
                guard inner.placements.count <= budget / own.count else { throw tooMany() }
                budget -= own.count * inner.placements.count
                for run in own.runs {
                    var set = try GeometryInstanceSet(prototype: inner.prototype, placements: run.placements.flatMap { outer in
                        inner.placements.map { $0.nested(in: outer) }
                    })
                    set.depth = inner.depth + run.depth
                    made.append(set)
                }
                after.rowsMayOmitCopies = true
                try after.rows.add(outer: own.runs.flatMap { $0.placements.map(\.stableID) }, of: held.rows,
                                   inner: inner.placements.map(\.stableID), of: result.held?.rows ?? .init())
            }
        }
        return Outcome(mesh: mesh ?? .empty(id: id), sets: made, held: after)
    }

    private func tooMany() -> PolyCoreError {
        .geometryFailure(status: .limitExceeded, message: "“\(node.name)” makes too many copies. Use fewer parts.", diagnostics: [])
    }

    private func missing(_ name: String, _ known: [String], _ what: String) -> PolyCoreError {
        problem(known.isEmpty ? "Nothing stores “\(name)” on the \(what) before it. Add a Store Value node."
            : "Nothing stores “\(name)” on the \(what) before it. Stored here: \(known.joined(separator: ", ")).")
    }

    // MARK: Faces, pieces and stored values

    private func surfaces(_ mesh: MeshHandle, _ held: StoredValueFlow.Held, _ budget: inout Int) throws -> Outcome {
        let context = GeometryFieldContext(mesh: mesh)
        func onFaces(_ name: String) throws -> FieldColumn {
            guard let layer = held.mesh?.layers[name] else { throw missing(name, held.mesh?.layers.keys.sorted() ?? [], "surface") }
            return try context.adapt(layer.column, from: layer.domain, to: .face)
        }
        let groups = try parts(of: mesh, value: each.part == .value ? onFaces(each.name ?? "") : nil)
        try limited(groups.count)
        guard groups.count * mesh.faceCount <= 200_000_000 else { throw problem("This surface has too many faces for that many parts. Use a simpler surface.") }
        var columns: [String: FieldColumn] = [:]
        for source in each.settings.values { if let name = source.name { columns[name] = try onFaces(name) } }

        var pieces: [StoredValueFlow.Part] = [], sets: [GeometryInstanceSet] = [], after = StoredValueFlow.Held(rows: held.rows, shared: held.shared), triangles = 0
        for (number, faces) in groups.enumerated() {
            try Task.checkCancellation()
            let first = faces[0]
            let one = groups.count == 1 ? mesh : try mesh.separateFaces(faceIDs: faces.map { mesh.faces[$0].id }).get().separated
            let frame = each.part == .face ? frame(of: first, in: mesh) : (one.bounds.extents, .zero)
            let part = Part(id: mesh.faces[first].id, size: frame.0, place: one.bounds.center, turn: frame.1) { columns[$0]?[first] ?? .float(0) }
            let values = try held.mesh.map { try StoredValueFlow.carry($0.layers, from: [mesh], to: one, .identity) }
            let result = try result(one, settings(part, number: number, count: groups.count), .init(mesh: values, shared: held.shared))
            if result.mesh.faceCount > 0 {
                triangles += ModifierStackEvaluator.derivedTriangleCount(of: result.mesh)
                guard triangles <= maxTriangles else {
                    throw PolyCoreError.geometryFailure(status: .limitExceeded, message: "“\(node.name)” makes too many triangles. Use fewer parts or a simpler group.", diagnostics: [])
                }
                pieces.append((result.mesh, result.held?.mesh, [:]))
            }
            after.shared.merge(result.held?.shared ?? [:]) { first, _ in first }
            for inner in result.instanceSets where !inner.placements.isEmpty {
                guard inner.placements.count <= budget else { throw tooMany() }
                budget -= inner.placements.count
                var set = try GeometryInstanceSet(prototype: inner.prototype, placements: inner.placements.map {
                    $0.replacing(matrix: $0.localMatrix, id: RenderPlacement.child($0.stableID, of: part.id))
                })
                set.depth = inner.depth
                sets.append(set)
                try after.rows.add(outer: [part.id], of: .init(), inner: inner.placements.map(\.stableID), of: result.held?.rows ?? .init())
            }
        }
        guard !pieces.isEmpty else { return Outcome(mesh: .empty(id: id), sets: sets, held: after) }
        let joined = pieces.count == 1 ? pieces[0].mesh : try GeometryInstanceSet.realize(try pieces.map {
            try GeometryInstanceSet(prototype: $0.mesh, placements: [.init(localMatrix: matrix_identity_float4x4, stableID: 0)])
        }, maxTriangles: maxTriangles).mesh
        if pieces.contains(where: { $0.values?.layers.isEmpty == false }) { after.mesh = StoredMeshValues(mesh: joined, layers: try StoredValueFlow.combine(pieces)) }
        return Outcome(mesh: joined, sets: sets, held: after)
    }

    private func points(of row: Int, in mesh: MeshHandle) -> [SIMD3<Double>] {
        let face = mesh.faces[row], start = Int(face.cornerStart)
        return (start..<start + Int(face.cornerCount)).compactMap { mesh.index(ofVertex: mesh.corners[$0].vertexID).map { SIMD3(pgVec3d: mesh.vertices[$0].position) } }
    }

    /// Works out every different result once, and sets a copy of it onto each face.
    private func placed(_ mesh: MeshHandle, _ held: StoredValueFlow.Held, _ budget: inout Int) throws -> Outcome {
        try withExtendedLifetime(mesh) {
            let context = GeometryFieldContext(mesh: mesh), count = mesh.faceCount
            let layers = held.mesh?.layers ?? [:]
            var columns: [String: FieldColumn] = [:]
            for (name, layer) in layers { columns[name] = try context.adapt(layer.column, from: layer.domain, to: .face) }
            guard let group = graph.group(of: node) else { throw problem("Its group is missing.") }
            // Whatever reads the face itself, or the values on it, can differ from face to face.
            let alone = !group.incoming.isEmpty
            struct Member { let row: Int; let matrix: simd_float4x4 }
            var order: [[String: NodeValue]] = [], members: [[Member]] = [], known: [[String: NodeValue]: Int] = [:]
            for row in 0..<count {
                if row & 1023 == 0 { try Task.checkCancellation() }
                let corners = points(of: row, in: mesh)
                guard let first = corners.first else { continue }
                var low = first, high = first
                for p in corners { low = simd_min(low, p); high = simd_max(high, p) }
                let frame = frame(of: row, in: mesh), place = (low + high) / 2
                let part = Part(id: mesh.faces[row].id, size: frame.0, place: place, turn: frame.1) { name in
                    guard let column = columns[name] else { throw missing(name, layers.keys.sorted(), "surface") }
                    return column[row]
                }
                let settings = try settings(part, number: row, count: count)
                let member = Member(row: row, matrix: simd_float4x4(placement: Transform(translation: place, rotation: .fromEulerXYZDegrees(frame.1), scale: .one).matrix))
                if !alone, let i = known[settings] { members[i].append(member); continue }
                known[settings] = order.count
                order.append(settings)
                members.append([member])
                try limited(order.count)
            }
            guard !alone || count * count <= 200_000_000 else { throw problem("This surface has too many faces for that many parts. Use a simpler surface.") }
            var sets: [GeometryInstanceSet] = [], after = StoredValueFlow.Held(rows: held.rows, shared: held.shared), triangles = 0
            for (settings, own) in zip(order, members) {
                var source = MeshHandle.empty(id: id), values: StoredMeshValues?
                if alone {
                    let one = count == 1 ? mesh : try mesh.separateFaces(faceIDs: [mesh.faces[own[0].row].id]).get().separated
                    source = try one.applyTransform(own[0].matrix.placementMatrix.inverse).get().mesh
                    values = try held.mesh.map { try StoredValueFlow.carry($0.layers, from: [mesh], to: source, .identity) }
                }
                let result = try result(source, settings, .init(mesh: values, shared: held.shared)), ids = own.map { mesh.faces[$0.row].id }
                var faces = StoredRowValues()
                let rows = StoredRowValues.Rows(ids)
                for (name, column) in columns { faces.layers[name] = .init(rows: rows, column: try .make(column.type ?? .float, count: own.count) { column[own[$0].row] }) }
                let outer = own.map { RenderPlacement(localMatrix: $0.matrix, stableID: mesh.faces[$0.row].id) }
                func add(_ inner: [RenderPlacement], _ prototype: MeshHandle, depth: Int) throws {
                    guard inner.count <= budget / own.count else { throw tooMany() }
                    budget -= own.count * inner.count
                    var set = try GeometryInstanceSet(prototype: prototype, placements: outer.flatMap { outer in
                        inner.map { $0.nested(in: outer) }
                    })
                    set.depth = depth
                    sets.append(set)
                }
                if result.mesh.faceCount > 0 {
                    triangles += ModifierStackEvaluator.derivedTriangleCount(of: result.mesh)
                    guard triangles <= maxTriangles else {
                        throw PolyCoreError.geometryFailure(status: .limitExceeded, message: "“\(node.name)” makes too many triangles. Use fewer parts or a simpler group.", diagnostics: [])
                    }
                    try add([.init(localMatrix: matrix_identity_float4x4, stableID: 0)], result.mesh, depth: 0)
                    try after.rows.add(outer: ids, of: faces, inner: [0], of: .init())
                    if let values = result.held?.mesh { after.shared[ObjectIdentifier(result.mesh)] = values }
                }
                after.shared.merge(result.held?.shared ?? [:]) { first, _ in first }
                for inner in result.instanceSets where !inner.placements.isEmpty {
                    try add(inner.placements, inner.prototype, depth: inner.depth + 1)
                    try after.rows.add(outer: ids, of: faces, inner: inner.placements.map(\.stableID), of: result.held?.rows ?? .init())
                }
            }
            return Outcome(mesh: .empty(id: id), sets: sets, held: after)
        }
    }

    /// Width and height of a single face as seen from its front, and the turn that points Z out of it and keeps X level.
    private func frame(of row: Int, in mesh: MeshHandle) -> (SIMD3<Double>, SIMD3<Double>) {
        withExtendedLifetime(mesh) {
            let points = points(of: row, in: mesh)
            var out = SIMD3<Double>.zero
            for (i, p) in points.enumerated() { out += simd_cross(p - points[0], points[(i + 1) % points.count] - points[0]) }
            guard simd_length(out) > 1e-14 else { return (.zero, .zero) }
            out = simd_normalize(out)
            let level = SIMD3(out.z, 0, -out.x)
            // A face that lies flat has no level side of its own.
            let right = simd_length(level) > 1e-6 ? simd_normalize(level) : SIMD3(1, 0, 0), up = simd_cross(out, right)
            func length(_ axis: SIMD3<Double>) -> Double {
                let along = points.map { simd_dot($0, axis) }
                return along.max()! - along.min()!
            }
            let yaw = simd_length(level) > 1e-6 ? atan2(out.x, out.z) : 0
            let pitch = -asin(min(1, max(-1, out.y)))
            return (SIMD3(length(right), length(up), 0), SIMD3(pitch, yaw, 0) * (180 / .pi))
        }
    }

    /// Rows of faces that go in together, in a lasting order.
    private func parts(of mesh: MeshHandle, value: FieldColumn?) throws -> [[Int]] {
        if each.part == .face { return (0..<mesh.faceCount).map { [$0] } }
        if let value {
            if value.isUniform { return [Array(0..<mesh.faceCount)] }
            var groups: [NodeValue: [Int]] = [:], order: [NodeValue] = []
            for i in 0..<mesh.faceCount {
                if groups[value[i]] == nil { order.append(value[i]) }
                groups[value[i], default: []].append(i)
            }
            // Numbers go up, so that floor 0 comes first.
            func number(_ value: NodeValue) -> Double? { value.converted(to: .float)?.floatValue }
            return order.enumerated().sorted { a, b in
                let x = number(a.element) ?? 0, y = number(b.element) ?? 0
                return x == y ? a.offset < b.offset : x < y
            }.map { groups[$0.element]! }
        }
        return withExtendedLifetime(mesh) {
            var parent = Array(0..<mesh.vertexCount)
            func root(_ i: Int) -> Int {
                var i = i
                while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
                return i
            }
            func points(_ face: Int) -> [Int] {
                let start = Int(mesh.faces[face].cornerStart)
                return (start..<start + Int(mesh.faces[face].cornerCount)).compactMap { mesh.index(ofVertex: mesh.corners[$0].vertexID) }
            }
            for f in 0..<mesh.faceCount {
                let list = points(f)
                for p in list.dropFirst() { parent[root(p)] = root(list[0]) }
            }
            var groups: [Int: Int] = [:], result: [[Int]] = []
            for f in 0..<mesh.faceCount {
                let key = root(points(f)[0])
                if groups[key] == nil { groups[key] = result.count; result.append([]) }
                result[groups[key]!].append(f)
            }
            return result
        }
    }
}

extension StoredRowValues {
    /// Adds copies made inside a part. Their own values come first, then those of the part.
    mutating func add(outer: [UInt64], of parts: StoredRowValues, inner: [UInt64], of own: StoredRowValues) throws {
        let names = Set(parts.layers.keys).union(own.layers.keys)
        guard !names.isEmpty else { return }
        let ids = outer.flatMap { part in inner.map { RenderPlacement.child($0, of: part) } }
        for name in names {
            let before = layers[name], child = own.layers[name], parent = parts.layers[name]
            let type = [before, child, parent].compactMap { $0?.column.type }.reduce(.bool, StoredValueFlow.joinedType)
            let old = before?.rows.ids ?? [], all = old + ids
            let column = try FieldColumn.make(type, count: all.count) { i in
                if i < old.count { return StoredValueFlow.joinedValue(before!.column[i], as: type) }
                let n = i - old.count
                guard let value = child?.value(inner[n % inner.count]) ?? parent?.value(outer[n / inner.count]) else {
                    return type == .color ? .color(.zero) : .nothing(type)
                }
                return StoredValueFlow.joinedValue(value, as: type)
            }
            // The new IDs are explicit. Keep sharing the original join's
            // membership so missing siblings retain their typed zero.
            layers[name] = .init(rows: .init(all), column: column, joinedRows: before?.joinedRows,
                                 opaqueZeroRows: before?.opaqueZeros(afterJoiningAs: type))
        }
    }
}
