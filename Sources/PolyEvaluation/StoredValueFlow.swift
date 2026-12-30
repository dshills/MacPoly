import Foundation
import PolyCore
import simd

/// Carries stored values from node to node. Nothing is worked out until a node reads a value, so graphs without
/// stored values do no extra work.
final class StoredValueFlow {
    /// The values on everything one node hands over.
    struct Held: Sendable {
        var mesh: StoredMeshValues?
        /// On scattered points or on copies.
        var rows = StoredRowValues()
        /// A per-part group can add placements without a row for every name.
        /// Then a stale row can hide behind a missing one even at equal counts.
        var rowsMayOmitCopies = false
        /// Along curves.
        var curve = StoredCurveValues()
        /// On the meshes that copies share.
        var shared: [ObjectIdentifier: StoredMeshValues] = [:]

        var names: [String] { Set(mesh?.layers.keys.map { $0 } ?? []).union(rows.layers.keys).union(curve.layers.keys).sorted() }
    }

    private let nodes: [NodeID: GeometryNode]
    private let links: [NodeID: [NodeLink]]
    private let main: [NodeID: NodeID]
    private let mesh: (NodeID) -> MeshHandle?
    private let sets: (NodeID) -> [GeometryInstanceSet]
    private let points: (NodeID) -> [EvaluatedPointInstance]
    private let curves: (NodeID) -> GeometryCurveSet?
    private let given: Held
    private let active: Bool
    private var known: [NodeID: Held] = [:]

    init(nodes: [NodeID: GeometryNode], links: [NodeID: [NodeLink]], rests: [NodeID: NodeID], given: Held = .init(), mesh: @escaping (NodeID) -> MeshHandle?,
         sets: @escaping (NodeID) -> [GeometryInstanceSet], points: @escaping (NodeID) -> [EvaluatedPointInstance],
         curves: @escaping (NodeID) -> GeometryCurveSet? = { _ in nil }) {
        self.nodes = nodes
        self.links = links
        main = Dictionary(uniqueKeysWithValues: rests.map { ($1, $0) })
        self.mesh = mesh
        self.sets = sets
        self.points = points
        self.curves = curves
        self.given = given
        active = nodes.values.contains { $0.kind.storesValue || $0.each != nil } || !given.names.isEmpty || !given.shared.isEmpty
    }

    // MARK: Reading and storing

    /// What the fields of a node can read.
    func input(of node: GeometryNode) throws -> Held {
        try upstream(node, node.kind.inputSockets["Points"] != nil ? ["Points"] : node.kind.inputSockets["Curve"] != nil ? ["Curve"] : ["Geometry", "GeometryA"])
    }

    /// Works out the value of one Store Value node. Gives back the mesh, with point colors when they are wanted.
    func store(_ node: GeometryNode, mesh source: MeshHandle, sets: [GeometryInstanceSet], fields: GeometrySceneNodes) throws -> MeshHandle {
        var held = try input(of: node)
        let name = node.setting("name").stringValue ?? ""
        let domain = GeometryFieldDomain(rawValue: node.setting("on").stringValue ?? "") ?? .face
        guard held.names.contains(name) || held.names.count < GeometryStoredValue.limit else {
            throw PolyCoreError.invalidOperation("“\(node.name)” is one stored value too many. Use at most \(GeometryStoredValue.limit) names.")
        }
        if domain == .instance {
            guard !sets.isEmpty else {
                known[node.id] = held
                return source
            }
            let ids = sets.flatMap { $0.placements.map(\.stableID) }
            let result = try node.fields.map { try fields.fields($0, copies: sets) }
            let old = try held.rows.layers[name]?.column(for: ids)
            held.rows.layers[name] = .init(rows: .init(ids), column: try Self.value(of: node, result, ids.count, old: old))
            known[node.id] = held
            return source
        }
        guard source.vertexCount > 0 else {
            known[node.id] = held
            return source
        }
        var values = held.mesh ?? StoredMeshValues(mesh: source)
        let context = GeometryFieldContext(mesh: source)
        let result = try node.fields.map { try fields.fields($0, mesh: source, domain: domain) }
        let old = try values.layers[name].map { try context.adapt($0.column, from: $0.domain, to: domain) }
        let column = try Self.value(of: node, result, StoredMeshValues.count(domain, source), old: old)
        values.layers[name] = .init(domain: domain, column: column)
        let output: MeshHandle
        if node.setting("pointColors") == .bool(true) {
            let corners = try context.adapt(column, from: domain, to: .corner)
            output = try source.showing((0..<source.cornerCount).map { SIMD4<Float>(corners[$0].pointColor) }, inColorLayer: name)
        } else {
            // Copies and adapted columns use handle identity to find their layers.
            // Give each Store Value branch its own identity while sharing mesh storage.
            output = MeshHandle(retaining: source.rawRef)
        }
        held.mesh = StoredMeshValues(mesh: output, layers: values.layers)
        known[node.id] = held
        return output
    }

    /// What a node that works by itself hands over.
    func record(_ held: Held, for id: NodeID) { known[id] = held }

    /// What a node hands over, when anything is stored at all.
    func output(_ id: NodeID) throws -> Held? { active ? try held(id) : nil }

    // MARK: From node to node

    private func upstream(_ node: GeometryNode, _ ports: [String]) throws -> Held {
        guard active else { return Held() }
        for port in ports {
            if let link = links[node.id]?.first(where: { $0.toSocket == port }) { return try held(link.fromNodeID) }
        }
        return Held()
    }

    private func held(_ id: NodeID) throws -> Held {
        if let result = known[id] { return result }
        let result = try work(id)
        known[id] = result
        return result
    }

    private func work(_ id: NodeID) throws -> Held {
        guard let node = nodes[main[id] ?? id] else { return Held() }
        if node.muted { return try upstream(node, [node.kind.bypassSocket ?? "Geometry"]) }
        switch node.kind {
        case .groupInput: return given
        case .storeValue: return Held()
        case .storeOnPoints: return try upstream(node, ["Points"])
        case .storeOnCurve, .resampleCurve, .setCurveRadius: return Held(curve: try upstream(node, ["Curve"]).curve)
        case .trimCurve:
            let before = try upstream(node, ["Curve"]).curve
            guard !before.layers.isEmpty, let source = curve(node, "Curve") else { return Held() }
            return Held(curve: try before.trimmed(source.pieces(start: node.setting("start").floatValue ?? 0, end: node.setting("end").floatValue ?? 1,
                                                               meters: node.setting("mode") == .string("length"))))
        case .curveToPoints:
            let before = try upstream(node, ["Curve"]).curve, made = points(id)
            guard !before.layers.isEmpty else { return Held() }
            let rows = StoredRowValues.Rows(made.map(\.stableID)), spots = made.curveSpots
            return Held(rows: .init(layers: try before.layers.mapValues { .init(rows: rows, column: try $0.column(at: spots)) }))
        case .curveToMesh:
            let before = try upstream(node, ["Curve"]).curve
            guard !before.layers.isEmpty, let source = curve(node, "Curve"), let target = mesh(id), target.vertexCount > 0 else { return Held() }
            let spots = try source.sweepSpots(profile: curve(node, "Profile"), sides: node.setting("sides").intValue ?? 12)
            guard spots.count == target.vertexCount else { return Held() }
            return Held(mesh: StoredMeshValues(mesh: target, layers: try before.layers.mapValues { .init(domain: .vertex, column: try $0.column(at: spots)) }))
        case .meshEdgesToCurve:
            guard let values = try upstream(node, ["Geometry"]).mesh, !values.layers.isEmpty, let made = curves(id) else { return Held() }
            return Held(curve: try edgeCurves(values, made))
        case .switchGeometry:
            return try upstream(node, [node.setting("switch") == .bool(true) ? "GeometryB" : "GeometryA"])
        case .joinGeometry: return try join(node)
        case .booleanOp:
            let parts = [try upstream(node, ["GeometryA"]), try upstream(node, ["GeometryB"])]
            let meshes = ["GeometryA", "GeometryB"].compactMap { port in links[node.id]?.first { $0.toSocket == port }.flatMap { mesh($0.fromNodeID) } }
            guard meshes.count == 2, let target = mesh(id), target.vertexCount > 0 else { return Held() }
            let both = try Self.combine(zip(meshes, parts).map { ($0, $1.mesh, [:]) })
            return Held(mesh: try Self.carry(both, from: meshes, to: target, .place))
        case .distributePointsOnFaces:
            let before = try upstream(node, ["Geometry"])
            guard let values = before.mesh, !values.layers.isEmpty else { return Held() }
            let rows = points(id), tracer = try StoredValueTracer([values.mesh], to: values.mesh, method: .place)
            let list = StoredRowValues.Rows(rows.map(\.stableID)), places = rows.map(\.position)
            var origins: [GeometryFieldDomain: StoredValueOrigins] = [:]
            var result = Held()
            for (name, layer) in values.layers {
                let from = try origins[layer.domain] ?? tracer.origins(layer.domain, at: places)
                origins[layer.domain] = from
                result.rows.layers[name] = .init(rows: list, column: try from.gather(layer.column))
            }
            return result
        case .instanceOnPoints: return try copies(node)
        case .realizeInstances: return try realize(node)
        case .boundingBox: return Held()
        default:
            guard node.kind.inputSockets["Geometry"] == .geometry else { return Held() }
            var result = try upstream(node, ["Geometry"])
            if let values = result.mesh, let target = mesh(id) {
                let method: StoredValueTracer.Method = switch node.kind {
                case .extrudeMesh: .extrude
                case .subdivide, .convexHull, .hairStrands: .place
                default: .identity
                }
                result.mesh = try Self.carry(values.layers, from: [values.mesh], to: target, method)
            }
            return result
        }
    }

    private func curve(_ node: GeometryNode, _ port: String) -> GeometryCurveSet? {
        links[node.id]?.first { $0.toSocket == port }.flatMap { curves($0.fromNodeID) }
    }

    static func carry(_ layers: [String: StoredMeshValues.Layer], from sources: [MeshHandle], to target: MeshHandle,
                       _ method: StoredValueTracer.Method) throws -> StoredMeshValues {
        if layers.isEmpty { return StoredMeshValues(mesh: target) }
        if sources.count == 1, sources[0] === target { return StoredMeshValues(mesh: target, layers: layers) }
        let tracer = try StoredValueTracer(sources, to: target, method: method)
        var origins: [GeometryFieldDomain: StoredValueOrigins] = [:]
        var result = StoredMeshValues(mesh: target)
        for (name, layer) in layers {
            let from = try origins[layer.domain] ?? tracer.origins(layer.domain)
            origins[layer.domain] = from
            result.layers[name] = .init(domain: layer.domain, column: try from.gather(layer.column))
        }
        return result
    }

    typealias Part = (mesh: MeshHandle, values: StoredMeshValues?, whole: [String: NodeValue])

    // Pick the domain and type independently to preserve detail from either input.
    private static let domainPriority: [GeometryFieldDomain: Int] = [.face: 1, .edge: 2, .vertex: 3, .corner: 4]

    static func joinedType(_ a: GeometryFieldType, _ b: GeometryFieldType) -> GeometryFieldType {
        if a == .color || b == .color { return .color }
        if a == .vec3 || b == .vec3 { return .vec3 }
        if a == .float || b == .float { return .float }
        if a == .int || b == .int { return .int }
        return .bool
    }

    // Widen only while combining layers. Typed field reads still require a compatible source.
    static func joinedValue(_ value: NodeValue, as type: GeometryFieldType) -> NodeValue {
        if value.fieldType == type { return value }
        if type == .color { return .color(value.pointColor) }
        if type == .vec3, let scalar = value.converted(to: .float)?.floatValue {
            return .vec3(SIMD3(repeating: scalar))
        }
        return value.converted(to: type) ?? .nothing(type)
    }

    /// Append mesh values in geometry order.
    static func combine(_ parts: [Part]) throws -> [String: StoredMeshValues.Layer] {
        var kinds: [String: (domain: GeometryFieldDomain, type: GeometryFieldType)] = [:]
        func include(_ name: String, _ domain: GeometryFieldDomain, _ type: GeometryFieldType) {
            let target = domain == .instance ? GeometryFieldDomain.vertex : domain
            guard let first = kinds[name] else {
                kinds[name] = (target, type)
                return
            }
            let promote = domainPriority[target, default: 0] > domainPriority[first.domain, default: 0]
            kinds[name] = (promote ? target : first.domain, joinedType(first.type, type))
        }
        for part in parts {
            for (name, layer) in part.values?.layers ?? [:] { include(name, layer.domain, layer.column.type ?? .float) }
        }
        for part in parts {
            for (name, value) in part.whole { include(name, .instance, value.fieldType ?? .float) }
        }
        var result: [String: StoredMeshValues.Layer] = [:]
        for (name, (domain, type)) in kinds {
            var ready: [ObjectIdentifier: FieldColumn] = [:]
            var ends: [Int] = [], columns: [FieldColumn] = [], total = 0
            for part in parts {
                try Task.checkCancellation()
                let key = ObjectIdentifier(part.mesh)
                if let layer = part.values?.layers[name] {
                    if ready[key] == nil {
                        ready[key] = try GeometryFieldContext(mesh: part.mesh).adapt(layer.column, from: layer.domain, to: domain)
                    }
                    columns.append(ready[key]!)
                } else { columns.append(.uniform(part.whole[name] ?? .nothing(type))) }
                total += StoredMeshValues.count(domain, part.mesh)
                ends.append(total)
            }
            var part = 0
            result[name] = .init(domain: domain, column: try .make(type, count: total) { i in
                while i >= ends[part] { part += 1 }
                return joinedValue(columns[part][i - (part > 0 ? ends[part - 1] : 0)], as: type)
            })
        }
        return result
    }

    private func matches(_ parts: [Part], _ target: MeshHandle) -> Bool {
        parts.reduce(0) { $0 + $1.mesh.faceCount } == target.faceCount && parts.reduce(0) { $0 + $1.mesh.vertexCount } == target.vertexCount
    }

    private var joinedIDs: [NodeID: [UInt64: UInt64]] = [:]

    func recordJoinedIDs(_ replacements: [UInt64: UInt64], for node: NodeID) {
        if active { joinedIDs[node] = replacements }
    }

    private func join(_ node: GeometryNode) throws -> Held {
        let incoming = links[node.id] ?? []
        let ordered = ["GeometryA", "GeometryB"].compactMap { port in incoming.first { $0.toSocket == port } }
        var result = Held(), parts: [Part] = []
        for link in ordered {
            let one = try held(link.fromNodeID)
            result.shared.merge(one.shared) { first, _ in first }
            let replacements = link.toSocket == "GeometryB" ? joinedIDs[node.id] : nil
            // A filtered-out branch can still describe its empty columns for
            // inspection. Only an actual instance component contributes names.
            let copies = sets(link.fromNodeID)
            let count = copies.reduce(0) { $0 + $1.placements.count }
            var rows = one.rows
            // A sibling branch may still own an ID this branch realized or
            // deleted. Drop stale rows before remapping the live collisions.
            if count > 0, !rows.layers.isEmpty,
               one.rowsMayOmitCopies || rows.layers.values.contains(where: { ($0.joinedRows ?? $0.rows).ids.count > count }) {
                var live = Set<UInt64>()
                live.reserveCapacity(count)
                for set in copies { live.formUnion(set.placements.lazy.map(\.stableID)) }
                try Self.compact(&rows, keeping: live)
            }
            // Several sparse layers can share the same membership. Remap
            // and combine each list only once, without expanding zero rows.
            typealias Rows = StoredRowValues.Rows
            var renamed: [ObjectIdentifier: Rows] = [:]
            func remap(_ rows: Rows) -> Rows {
                guard let replacements else { return rows }
                let key = ObjectIdentifier(rows)
                if let found = renamed[key] { return found }
                let updated = Rows(rows.ids.map { replacements[$0] ?? $0 })
                renamed[key] = updated
                return updated
            }
            struct Pair: Hashable { let a, b: ObjectIdentifier }
            var combined: [Pair: Rows] = [:]
            func append(_ a: Rows?, _ b: Rows?) -> Rows? {
                guard let a, let b else { return a ?? b }
                let key = Pair(a: ObjectIdentifier(a), b: ObjectIdentifier(b))
                if let found = combined[key] { return found }
                let both = Rows(a.ids + b.ids)
                combined[key] = both
                return both
            }
            for (name, original) in rows.layers where count > 0 {
                var layer = original
                if let replacements {
                    layer = .init(rows: .init(original.rows.ids.map { replacements[$0] ?? $0 }), column: original.column,
                                  opaqueZeroRows: original.opaqueZeroRows.map(remap))
                }
                guard let first = result.rows.layers[name] else { result.rows.layers[name] = layer; continue }
                let initial = first.column.type ?? .float
                let type = Self.joinedType(initial, layer.column.type ?? .float)
                let ids = first.rows.ids + layer.rows.ids
                let opaque = append(first.opaqueZeros(afterJoiningAs: type), original.opaqueZeros(afterJoiningAs: type).map(remap))
                result.rows.layers[name] = .init(rows: .init(ids), column: try .make(type, count: ids.count) { i in
                    let value = i < first.rows.ids.count ? first.column[i] : layer.column[i - first.rows.ids.count]
                    return Self.joinedValue(value, as: type)
                }, opaqueZeroRows: opaque)
            }
            if let mesh = mesh(link.fromNodeID), mesh.vertexCount > 0 { parts.append((mesh, one.mesh, [:])) }
        }
        // Missing rows have a typed default on the joined component. Otherwise
        // an outer point can overwrite them when the result is instanced again.
        if !result.rows.layers.isEmpty {
            let copies = sets(node.id)
            let count = copies.reduce(0) { $0 + $1.placements.count }
            let sparse = result.rows.layers.compactMap { $1.rows.ids.count < count ? $0 : nil }
            if !sparse.isEmpty {
                let joined = StoredRowValues.Rows(copies.flatMap { $0.placements.map(\.stableID) })
                for name in sparse { result.rows.layers[name]?.joinedRows = joined }
            }
        }
        if let target = mesh(node.id), matches(parts, target) { result.mesh = StoredMeshValues(mesh: target, layers: try Self.combine(parts)) }
        return result
    }

    /// Every copy has the values of its point. Copies of copies keep what they had.
    private func copies(_ node: GeometryNode) throws -> Held {
        let onPoints = try upstream(node, ["Points"]).rows, inner = try upstream(node, ["Instance"])
        var result = Held(shared: inner.shared)
        guard let link = links[node.id]?.first(where: { $0.toSocket == "Points" }) else { return result }
        if let source = links[node.id]?.first(where: { $0.toSocket == "Instance" }) {
            if let values = inner.mesh, let mesh = mesh(source.fromNodeID) { result.shared[ObjectIdentifier(mesh)] = values }
            let names = Set(onPoints.layers.keys).union(inner.rows.layers.keys)
            guard !names.isEmpty else { return result }

            var ids: [UInt64] = [], outer: [UInt64] = [], within: [UInt64?] = []
            let made = Set(sets(node.id).flatMap { $0.placements.map(\.stableID) })
            if !made.isEmpty {
                let namespace = RenderPlacement.namespace(node.id)
                let nested = sets(source.fromNodeID).flatMap { $0.placements.map(\.stableID) }
                ids.reserveCapacity(made.count)
                outer.reserveCapacity(made.count)
                within.reserveCapacity(made.count)
                for (i, point) in points(link.fromNodeID).enumerated() {
                    if i & 4095 == 0 { try Task.checkCancellation() }
                    let copy = RenderPlacement.child(point.stableID, of: namespace)
                    if made.contains(copy) {
                        ids.append(copy)
                        outer.append(point.stableID)
                        within.append(nil)
                    }
                    // makePlacements selects whole points before expanding their
                    // children. One child identifies a selected point even if
                    // the prototype contains only nested copies and no mesh.
                    guard let first = nested.first, made.contains(RenderPlacement.child(first, of: copy)) else { continue }
                    for old in nested {
                        if ids.count & 4095 == 0 { try Task.checkCancellation() }
                        ids.append(RenderPlacement.child(old, of: copy))
                        outer.append(point.stableID)
                        within.append(old)
                    }
                }
            }
            // Preserve typed zero-row columns when selection removed every point.
            let rows = StoredRowValues.Rows(ids)
            for name in names {
                let a = inner.rows.layers[name], b = onPoints.layers[name]
                // The inner value wins on nested copies, but both layers determine
                // the type. Direct mesh copies still need the outer point's value.
                let type: GeometryFieldType
                if let innerType = a?.column.type, let outerType = b?.column.type {
                    type = Self.joinedType(innerType, outerType)
                } else {
                    type = (a ?? b)?.column.type ?? .float
                }
                result.rows.layers[name] = .init(rows: rows, column: try .make(type, count: ids.count) { i in
                    guard let value = within[i].flatMap({ a?.value($0) }) ?? b?.value(outer[i]) else {
                        // A direct copy beside tagged nested copies has a missing
                        // instance row. Zero-fill alpha too, as in Join Geometry.
                        return type == .color ? .color(.zero) : .nothing(type)
                    }
                    return Self.joinedValue(value, as: type)
                })
            }
        }
        return result
    }

    /// A copy supplies a value only where the prototype has no layer of that name.
    private func realize(_ node: GeometryNode) throws -> Held {
        var result = try upstream(node, ["Geometry"])
        guard let link = links[node.id]?.first(where: { $0.toSocket == "Geometry" }), let target = mesh(node.id) else { return result }
        let left = Set(sets(node.id).flatMap { $0.placements.map(\.stableID) })
        var parts: [Part] = []
        if let base = mesh(link.fromNodeID), base.vertexCount > 0 { parts.append((base, result.mesh, [:])) }
        let baseCount = parts.count
        for set in sets(link.fromNodeID) {
            let values = result.shared[ObjectIdentifier(set.prototype)]
            for placement in set.placements where !left.contains(placement.stableID) {
                let whole = result.rows.layers.compactMapValues { $0.value(placement.stableID) }
                parts.append((set.prototype, values, whole))
            }
        }
        result.mesh = matches(parts, target) ? StoredMeshValues(mesh: target, layers: try Self.combine(parts)) : nil
        if parts.count > baseCount {
            // A series of small realizations can keep sharing its columns
            // until at least half the rows are stale.
            try Self.compact(&result.rows, keeping: left, minimumCount: 2 * left.count)
        }
        return result
    }

    // Preserve sparse defaults and empty types when pruning old IDs.
    private static func compact(_ values: inout StoredRowValues, keeping left: Set<UInt64>, minimumCount: Int = 0) throws {
        var filtered: [ObjectIdentifier: StoredRowValues.Rows] = [:]
        func remaining(_ rows: StoredRowValues.Rows) -> StoredRowValues.Rows {
            let key = ObjectIdentifier(rows)
            if let known = filtered[key] { return known }
            let ids = left.isEmpty ? [] : rows.ids.filter { left.contains($0) }
            let kept = ids.count == rows.ids.count ? rows : StoredRowValues.Rows(ids)
            filtered[key] = kept
            return kept
        }
        for (name, layer) in values.layers {
            // A part can append explicit IDs outside the original sparse join.
            let count = max(layer.rows.ids.count, layer.joinedRows?.ids.count ?? 0)
            guard count > 0, count >= minimumCount else { continue }
            let rows = remaining(layer.rows)
            let column = rows === layer.rows || layer.column.isUniform ? layer.column : try layer.column(for: rows.ids)
            values.layers[name] = .init(rows: rows, column: column, joinedRows: layer.joinedRows.map(remaining),
                                        opaqueZeroRows: layer.opaqueZeroRows.map(remaining))
        }
    }
}

extension NodeValue {
    /// Numbers, whole numbers and choices stand in for each other. Nil for anything else.
    func converted(to type: GeometryFieldType) -> NodeValue? {
        if fieldType == type { return self }
        let number: Double
        switch self {
        case .float(let x): number = x
        case .int(let x): number = Double(x)
        case .bool(let x): number = x ? 1 : 0
        default: return nil
        }
        switch type {
        case .float: return .float(number)
        case .int: return .int(Int(max(-9e15, min(9e15, number.rounded()))))
        case .bool: return .bool(number > 0.5)
        case .vec3, .color: return nil
        }
    }

    /// The value as a linear color, so that numbers show as gray.
    var pointColor: SIMD4<Double> {
        switch self {
        case .color(let c): return c
        case .vec3(let v): return SIMD4(v, 1)
        default:
            let gray = converted(to: .float)?.floatValue ?? 0
            return SIMD4(gray, gray, gray, 1)
        }
    }
}

extension GeometryFieldContext {
    func stored(_ node: GeometryFieldNode, domain: Domain) throws -> FieldColumn {
        let name = node.value?.stringValue ?? "", held = try lookups?.stored?() ?? .init()
        guard let type = node.key.flatMap(GeometryFieldType.init(rawValue:)) else { throw PolyCoreError.invalidOperation("Choose what kind of value to read.") }
        func typed(_ column: FieldColumn) throws -> FieldColumn {
            guard let kind = column.type, kind != type else { return column }
            guard NodeValue.nothing(kind).converted(to: type) != nil else {
                throw PolyCoreError.invalidOperation("“\(name)” holds a \(kind.plainName), not a \(type.plainName). Choose \(kind.plainName) on Stored Value.")
            }
            let count = column.count ?? 1
            try reserve(count)
            return try .make(type, count: count, uniform: column.isUniform) { column[$0].converted(to: type) ?? .nothing(type) }
        }
        if let mesh {
            if let layer = held.mesh?.layers[name] {
                let column = layer.column, count = try ids(layer.domain).count
                guard column.isUniform || column.count == count else {
                    throw PolyCoreError.invalidOperation("“\(name)” does not fit this surface.")
                }
                return try adapt(typed(column), from: layer.domain, to: domain)
            }
            // Painted colors can be read by the name of their layer.
            if let layer = mesh.colorLayers.first(where: { $0.name == name }), let colors = mesh.cornerColors(layerID: layer.id) {
                return try adapt(typed(.colors(colors.map { SIMD4<Double>($0) })), from: .corner, to: domain)
            }
        } else if let curveSpots, let layer = held.curve.layers[name] {
            return try typed(layer.column(at: curveSpots))
        } else if curveSpots == nil, let layer = held.rows.layers[name] {
            return try typed(layer.column(for: ids(domain)))
        }
        let names = Set(mesh == nil ? (curveSpots == nil ? Array(held.rows.layers.keys) : Array(held.curve.layers.keys)) : Array(held.mesh?.layers.keys ?? [:].keys) + (mesh?.colorLayers.map(\.name) ?? [])).sorted()
        throw PolyCoreError.invalidOperation(names.isEmpty
            ? "Nothing before this node stores a value named “\(name)”. Add a Store Value node before it."
            : "Nothing before this node stores a value named “\(name)”. Stored here: \(names.joined(separator: ", ")).")
    }
}

extension GeometryFieldType {
    var plainName: String {
        switch self {
        case .float: "number"
        case .int: "whole number"
        case .bool: "yes or no"
        case .vec3: "vector"
        case .color: "color"
        }
    }
}

extension MeshHandle {
    /// Puts colors in the layer with this name, makes it the one that is painted and shown, and adds it when it is new.
    func showing(_ colors: [SIMD4<Float>], inColorLayer name: String) throws -> MeshHandle {
        let mesh: MeshHandle
        if let id = colorLayers.first(where: { $0.name == name })?.id { mesh = try replacingColorLayer(id, colors: colors) }
        else { mesh = try addingColorLayer(name: name, colors: colors) }
        guard let id = mesh.colorLayers.first(where: { $0.name == name })?.id else { return mesh }
        return try mesh.activatingColorLayer(id).settingRenderColorLayer(id)
    }
}
