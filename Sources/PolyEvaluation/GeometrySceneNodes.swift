import Foundation
import PolyCore
import simd

/// Where a point on a curve sits, so copies can follow it.
public struct CurvePlace: Sendable, Hashable {
    public let turn: Quatd
    public let tangent: SIMD3<Double>
    public let parameter: Double
}

/// Evaluates the curve, scene and field nodes. The graph evaluator resolves
/// links and hands over whatever is connected.
struct GeometrySceneNodes {
    struct Input {
        var mesh: MeshHandle
        var sets: [GeometryInstanceSet] = []
        var otherMesh: MeshHandle?
        var otherSets: [GeometryInstanceSet] = []
        var curve: GeometryCurveSet?
        var profile: GeometryCurveSet?
    }

    struct Output {
        var mesh: MeshHandle?
        var sets: [GeometryInstanceSet] = []
        var restMesh: MeshHandle?
        var restSets: [GeometryInstanceSet] = []
        var curve: GeometryCurveSet?
        var points: [EvaluatedPointInstance]?
        var usedOther = false
    }

    let scene: GeometryNodeScene?
    let lookups: GeometrySurfaceLookups
    let frame: Int
    let maxTriangles: Int

    init(scene: GeometryNodeScene?, frame: Int, maxTriangles: Int) {
        self.scene = scene
        self.frame = frame
        self.maxTriangles = maxTriangles
        lookups = GeometrySurfaceLookups(scene, maxTriangles: maxTriangles)
    }

    static func allowsShared(_ node: GeometryNode) -> Bool {
        switch node.kind {
        case .translateInstances, .rotateInstances, .scaleInstances, .switchGeometry, .boundingBox, .convexHull: true
        case .deleteGeometry, .separateGeometry: node.setting("domain") == .string("instance")
        case .storeValue: true
        case .group: node.each != nil
        default: false
        }
    }

    // MARK: Fields

    func fields(_ program: GeometryFieldProgram, mesh: MeshHandle, domain: GeometryFieldDomain) throws -> GeometryFieldResult {
        let context = GeometryFieldContext(mesh: mesh)
        context.lookups = lookups
        return try GeometryFieldInterpreter.evaluate(program, context: context, domain: domain, frame: frame)
    }

    func fields(_ program: GeometryFieldProgram, points: [EvaluatedPointInstance]) throws -> GeometryFieldResult {
        let context = try GeometryFieldContext(points: points)
        context.lookups = lookups
        return try GeometryFieldInterpreter.evaluate(program, context: context, domain: .instance, frame: frame)
    }

    func fields(_ program: GeometryFieldProgram, rows: GeometryCurveSet.Rows) throws -> GeometryFieldResult {
        let context = GeometryFieldContext(positions: rows.positions, ids: rows.ids)
        context.tangents = rows.tangents
        context.parameters = rows.parameters
        context.curveSpots = rows.spots
        context.lookups = lookups
        return try GeometryFieldInterpreter.evaluate(program, context: context, domain: .point, frame: frame)
    }

    /// Every copy in every shared set, in order.
    func fields(_ program: GeometryFieldProgram, copies sets: [GeometryInstanceSet]) throws -> GeometryFieldResult {
        var positions: [SIMD3<Double>] = [], ids: [UInt64] = []
        for set in sets {
            for p in set.placements {
                let c = p.localMatrix.columns.3
                positions.append(SIMD3(Double(c.x), Double(c.y), Double(c.z)))
                ids.append(p.stableID)
            }
        }
        let context = GeometryFieldContext(positions: positions, ids: ids)
        context.lookups = lookups
        return try GeometryFieldInterpreter.evaluate(program, context: context, domain: .instance, frame: frame)
    }

    // MARK: Nodes

    func run(_ node: GeometryNode, id: MeshID, input: Input, pointBudget: inout Int, placementBudget: inout Int) throws -> Output {
        let namespace = RenderPlacement.namespace(node.id)
        func number(_ key: String) -> Double { node.setting(key).floatValue ?? 0 }
        func whole(_ key: String) -> Int { node.setting(key).intValue ?? 0 }
        func flag(_ key: String) -> Bool { node.setting(key).boolValue ?? false }
        func vector(_ key: String) -> SIMD3<Double> { node.setting(key).vec3Value ?? .zero }
        func text(_ key: String) -> String { node.setting(key).stringValue ?? "" }
        func curve() throws -> GeometryCurveSet {
            guard let curve = input.curve else { throw PolyCoreError.invalidOperation("Connect a curve to “\(node.name)”.") }
            return curve
        }
        let relative = text("space") != "original"
        switch node.kind {
        case .curveLine:
            return Output(curve: try .line(from: vector("start"), to: vector("end"), radius: number("radius")))
        case .curveCircle:
            return Output(curve: try .circle(radius: number("radius"), thickness: number("thickness"), flat: text("plane") == "flat"))
        case .objectCurve:
            guard let scene else { throw unavailable(node) }
            guard let key = ObjectID(uuidString: text("object")) else {
                guard let own = scene.ownCurve else {
                    throw PolyCoreError.invalidOperation("Choose a curve object on “\(node.name)”. This object is not a curve itself.")
                }
                return Output(curve: try GeometryCurveSet([own]))
            }
            guard let source = scene.curves[key] else { throw unavailable(node) }
            let matrix = try scene.placement(source.world, relative: relative, single: true)
            return Output(curve: try GeometryCurveSet([source.source.transformed(by: matrix)]))
        case .resampleCurve:
            return Output(curve: try curve().resampled(count: text("mode") == "count" ? whole("count") : nil, length: number("length"), mode: text("mode")))
        case .trimCurve:
            return Output(curve: try curve().trimmed(start: number("start"), end: number("end"), meters: text("mode") == "length"))
        case .setCurveRadius:
            return Output(curve: try curve().settingRadius(number("radius"), fields: node.fields, node: node) { try fields($0, rows: $1) })
        case .curveToPoints:
            return Output(points: try curve().points(count: text("mode") == "count" ? whole("count") : nil, length: number("length"), mode: text("mode"),
                                                     upright: flag("upright"), namespace: namespace, budget: &pointBudget))
        case .curveToMesh:
            let options = GeometryCurveSet.Sweep(sides: whole("sides"), capEnds: flag("capEnds"), scaleProfile: flag("scaleProfile"),
                                                 smooth: flag("smooth"), materialSlot: whole("materialSlot"))
            return Output(mesh: try curve().mesh(profile: input.profile, options: options, id: id, maxTriangles: maxTriangles))
        case .meshEdgesToCurve:
            let chosen = try node.fields.map { try fields($0, mesh: input.mesh, domain: .edge).selection } ?? nil
            return Output(curve: try .edges(of: input.mesh, selection: chosen, radius: number("radius")))

        case .objectInfo:
            guard let key = ObjectID(uuidString: text("object")) else {
                throw PolyCoreError.invalidOperation("Choose an object on “\(node.name)”.")
            }
            guard let scene, let source = scene.objects[key] else { throw unavailable(node) }
            let matrix = try scene.placement(source.world, relative: relative, single: true)
            return try bring([(source, matrix)], id: id, shared: flag("asInstance"), namespace: namespace,
                             reflectedObjectInfo: relative && simd_determinant(matrix) < 0, budget: &placementBudget)
        case .collectionInfo:
            guard let key = CollectionID(uuidString: text("collection")) else {
                throw PolyCoreError.invalidOperation("Choose a collection on “\(node.name)”.")
            }
            guard let scene, let sources = scene.collections[key] else { throw unavailable(node) }
            return try bring(sources.map { ($0, try scene.placement($0.world, relative: relative, single: false)) },
                             id: id, shared: flag("asInstance"), namespace: namespace, budget: &placementBudget)

        case .setPosition: return Output(mesh: try setPosition(node, input.mesh, offset: vector("offset")))
        case .deleteGeometry, .separateGeometry: return try split(node, id: id, input: input, budget: &placementBudget)
        case .switchGeometry:
            return flag("switch") ? Output(mesh: input.otherMesh ?? .empty(id: id), sets: input.otherSets, usedOther: true)
                : Output(mesh: input.mesh, sets: input.sets)

        case .translateInstances, .rotateInstances, .scaleInstances:
            return Output(mesh: input.mesh, sets: try moveCopies(node, input.sets, budget: &placementBudget))

        case .boundingBox:
            var box = input.mesh.vertexCount > 0 ? input.mesh.bounds : BoundingBox3d.empty
            for set in input.sets where !set.placements.isEmpty { box = box.union(set.bounds) }
            guard box.isValid else { return Output(mesh: .empty(id: id)) }
            // A flat surface still gets a box that can be shaded and exported.
            let size = simd_max(box.extents, SIMD3(repeating: max(1e-4, box.extents.max() * 1e-6)))
            let cube = MeshHandle.cube(id: id, size: size)
            return Output(mesh: try cube.applyTransform(Transform(translation: box.center).matrix).get().mesh)
        case .convexHull:
            var cloud = input.mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
            let extra = input.sets.reduce(0) { $0 + $1.placements.count * $1.prototype.vertexCount }
            guard cloud.count + extra <= 4_000_000 else {
                throw PolyCoreError.geometryFailure(status: .limitExceeded,
                    message: "“\(node.name)” has too many points to wrap. Use a simpler shape.", diagnostics: [])
            }
            for set in input.sets {
                let local = set.prototype.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
                for p in set.placements {
                    try Task.checkCancellation()
                    let matrix = p.localMatrix.placementMatrix
                    cloud += local.map(matrix.transformPoint)
                }
            }
            guard !cloud.isEmpty else { return Output(mesh: .empty(id: id)) }
            let hull = try ConvexHull(of: cloud, vertexLimit: 1024)
            return Output(mesh: try MeshHandle.buildFromRaw(
                id: id, positions: hull.points, faceCornerCounts: Array(repeating: 3, count: hull.triangles.count),
                faceVertexIndices: hull.triangles.flatMap { [UInt32($0.x), UInt32($0.y), UInt32($0.z)] }).get().mesh)
        case .triangulate:
            guard input.mesh.faceCount > 0 else { return Output(mesh: input.mesh) }
            return Output(mesh: try input.mesh.commitTriangulate().get().mesh)
        case .flipFaces:
            let ids = try chosenFaces(node, input.mesh)
            return Output(mesh: ids.isEmpty ? input.mesh : try input.mesh.flipNormals(faceIDs: ids).get().mesh)
        case .shadeSmooth:
            let ids = try chosenFaces(node, input.mesh)
            return Output(mesh: ids.isEmpty ? input.mesh : try input.mesh.setFaceAttributes(faceIDs: ids, smooth: flag("smooth")).get().mesh)
        default:
            throw PolyCoreError.invalidOperation("“\(node.name)” cannot run here.")
        }
    }

    private func unavailable(_ node: GeometryNode) -> PolyCoreError {
        .invalidOperation("“\(node.name)” reads the scene, which is not available here.")
    }

    private func chosenFaces(_ node: GeometryNode, _ mesh: MeshHandle) throws -> [UInt64] {
        guard mesh.faceCount > 0 else { return [] }
        let chosen = try node.fields.map { try fields($0, mesh: mesh, domain: .face).selection } ?? nil
        return mesh.faces.enumerated().compactMap { chosen?[$0.offset] == false ? nil : $0.element.id }
    }

    private func bring(_ sources: [(GeometryNodeScene.Source, simd_double4x4)], id: MeshID, shared: Bool, namespace: UInt64,
                       reflectedObjectInfo: Bool = false, budget: inout Int) throws -> Output {
        var sets: [GeometryInstanceSet] = []
        func charge(_ copies: Int, _ name: String) throws {
            guard copies <= budget else {
                throw PolyCoreError.geometryFailure(status: .limitExceeded,
                    message: "“\(name)” has too many copies to bring in. Reduce its copies.", diagnostics: [])
            }
            budget -= copies
        }
        for (i, (source, matrix)) in sources.enumerated() {
            let identity = RenderPlacement.child(UInt64(i), of: namespace)
            var parent = RenderPlacement(localMatrix: simd_float4x4(placement: matrix), stableID: identity)
            parent.reflectedObjectInfo = reflectedObjectInfo
            if source.mesh.vertexCount > 0 {
                try charge(1, source.name)
                sets.append(try GeometryInstanceSet(prototype: source.mesh, placements: [parent]))
            }
            for inner in source.instanceSets where !inner.placements.isEmpty {
                try charge(inner.placements.count, source.name)
                var set = try GeometryInstanceSet(prototype: inner.prototype, placements: inner.placements.map {
                    $0.nested(in: parent)
                })
                set.depth = inner.depth + 1
                sets.append(set)
            }
        }
        if shared || sets.isEmpty { return Output(mesh: .empty(id: id), sets: sets) }
        if sets.count == 1, sources.count == 1, sources[0].0.instanceSets.isEmpty {
            // One plain mesh keeps double precision. Apply the same limits
            // as realization, including the byte bound for faceless geometry.
            let mesh = sources[0].0.mesh
            let bytes = mesh.estimatedMemoryBytes
            guard bytes <= GeometryInstanceSet.realizationByteLimit,
                  ModifierStackEvaluator.derivedTriangleCount(of: mesh) <= min(maxTriangles, MeshBudget.triangles) else {
                throw PolyCoreError.geometryFailure(status: .limitExceeded,
                    message: "Realization exceeds the triangle or memory limit. Choose fewer placements.", diagnostics: [])
            }
            let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: bytes * 3), priority: .foreground)
            defer { lease.release() }
            return Output(mesh: try sets[0].placements[0].realize(mesh, preciseMatrix: sources[0].1))
        }
        return Output(mesh: try GeometryInstanceSet.realize(sets, maxTriangles: maxTriangles).mesh)
    }

    private func setPosition(_ node: GeometryNode, _ mesh: MeshHandle, offset: SIMD3<Double>) throws -> MeshHandle {
        guard mesh.vertexCount > 0 else { return mesh }
        let result = try node.fields.map { try fields($0, mesh: mesh, domain: .vertex) }
        let chosen = result?.selection, places = result?.vectors("position"), offsets = result?.vectors("offset")
        let moved = mesh.vertices.enumerated().map { i, vertex -> SIMD3<Double> in
            let old = SIMD3<Double>(pgVec3d: vertex.position)
            guard chosen?[i] != false else { return old }
            return (places?[i] ?? old) + (offsets?[i] ?? offset)
        }
        if case .success(let result) = mesh.rebuildingWithPositions(moved) { return result }
        // A strongly bent polygon has no single plane. Triangles always do, and keep the same points.
        return try mesh.commitTriangulate().get().mesh.rebuildingWithPositions(moved).get()
    }

    private func split(_ node: GeometryNode, id: MeshID, input: Input, budget: inout Int) throws -> Output {
        let mesh = input.mesh
        let deleting = node.kind == .deleteGeometry
        guard let program = node.fields else {
            throw PolyCoreError.invalidOperation("“\(node.name)” needs a selection. Open its fields to choose what it works on.")
        }
        let domain = node.setting("domain").stringValue ?? "face"
        if domain == "instance" {
            guard !input.sets.isEmpty else { return deleting ? Output(mesh: mesh) : Output(mesh: .empty(id: id), restMesh: mesh) }
            let total = input.sets.reduce(0) { $0 + $1.placements.count }
            guard total <= budget else { throw copyLimit() }
            budget -= total
            let chosen = try fields(program, copies: input.sets).selection
            var kept: [GeometryInstanceSet] = [], taken: [GeometryInstanceSet] = []
            var row = 0
            for set in input.sets {
                var parts: ([RenderPlacement], [RenderPlacement]) = ([], [])
                for p in set.placements {
                    if chosen?[row] == true { parts.1.append(p) } else { parts.0.append(p) }
                    row += 1
                }
                for (placements, wanted) in [(parts.0, false), (parts.1, true)] where !placements.isEmpty {
                    if deleting && wanted { continue }
                    var piece = try GeometryInstanceSet(prototype: set.prototype, placements: placements)
                    piece.depth = set.depth
                    if wanted { taken.append(piece) } else { kept.append(piece) }
                }
            }
            return deleting ? Output(mesh: mesh, sets: kept)
                : Output(mesh: .empty(id: id), sets: taken, restMesh: mesh, restSets: kept)
        }
        guard mesh.faceCount > 0 else { return deleting ? Output(mesh: mesh) : Output(mesh: mesh, restMesh: mesh) }
        let element: GeometryFieldDomain = domain == "vertex" ? .vertex : domain == "edge" ? .edge : .face
        let result = try fields(program, mesh: mesh, domain: element)
        guard let chosen = result.selection else {
            throw PolyCoreError.invalidOperation("“\(node.name)” needs a selection field.")
        }
        let ids = zip(result.ids, chosen).filter(\.1).map(\.0)
        if deleting {
            if ids.isEmpty { return Output(mesh: mesh) }
            if ids.count == chosen.count { return Output(mesh: .empty(id: id)) }
            let kernel: MeshDomain = element == .vertex ? .vertex : element == .edge ? .edge : .face
            // Faces go with their edges and points. Nothing may be left to delete from.
            let doomed = facesTouching(Set(ids), mesh, element)
            if doomed.count == mesh.faceCount { return Output(mesh: .empty(id: id)) }
            return Output(mesh: try mesh.deleteElements(domain: kernel, elementIDs: ids).get().mesh)
        }
        // A face goes with the selection when every one of its points or edges is selected.
        let set = Set(ids)
        let faces: [UInt64] = element == .face ? ids : mesh.faces.compactMap { face in
            let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
            return range.allSatisfy { set.contains(element == .vertex ? mesh.corners[$0].vertexID : mesh.corners[$0].edgeID) } ? face.id : nil
        }
        if faces.isEmpty { return Output(mesh: .empty(id: id), restMesh: mesh) }
        if faces.count == mesh.faceCount { return Output(mesh: mesh, restMesh: .empty(id: id)) }
        let parts = try mesh.separateFaces(faceIDs: faces, newMeshID: id).get()
        return Output(mesh: parts.separated, restMesh: parts.remaining)
    }

    private func facesTouching(_ ids: Set<UInt64>, _ mesh: MeshHandle, _ domain: GeometryFieldDomain) -> [UInt64] {
        mesh.faces.compactMap { face in
            if domain == .face { return ids.contains(face.id) ? face.id : nil }
            let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
            return range.contains { ids.contains(domain == .vertex ? mesh.corners[$0].vertexID : mesh.corners[$0].edgeID) } ? face.id : nil
        }
    }

    private func copyLimit() -> PolyCoreError {
        .geometryFailure(status: .limitExceeded, message: "Placement budget exceeded before allocation. Reduce point counts.", diagnostics: [])
    }

    private func moveCopies(_ node: GeometryNode, _ sets: [GeometryInstanceSet], budget: inout Int) throws -> [GeometryInstanceSet] {
        let total = sets.reduce(0) { $0 + $1.placements.count }
        guard total > 0 else { return sets }
        guard total <= budget else { throw copyLimit() }
        budget -= total
        let result = try node.fields.map { try fields($0, copies: sets) }
        let chosen = result?.selection
        let key = node.kind == .translateInstances ? "translation" : node.kind == .rotateInstances ? "rotation" : "scale"
        let vectors = result?.vectors(node.kind == .scaleInstances ? "axes" : key)
        let factors = node.kind == .scaleInstances ? result?.numbers(key) : nil
        let centers = result?.vectors("pivot")
        let pivot = node.parameters["pivot"]?.vec3Value
        let fallback = node.setting(key).vec3Value ?? (key == "scale" ? .one : .zero)
        let localField = result?.booleans("local")
        let localDefault = node.setting("local").boolValue ?? true
        var row = 0
        return try sets.map { set in
            var copy = try GeometryInstanceSet(prototype: set.prototype, placements: set.placements.map { p in
                defer { row += 1 }
                if row & 16383 == 0 { try Task.checkCancellation() }
                guard chosen?[row] != false else { return p }
                let local = localField?[row] ?? localDefault
                let amount = factors.map { (vectors?[row] ?? .one) * $0[row] } ?? vectors?[row] ?? fallback
                let old = p.localMatrix.placementMatrix
                let new: simd_double4x4
                switch node.kind {
                case .translateInstances:
                    var step = matrix_identity_double4x4
                    step.columns.3 = SIMD4(amount, 1)
                    new = local ? old * step : step * old
                default:
                    var change: simd_double4x4
                    if node.kind == .rotateInstances {
                        change = Transform(rotation: Quatd.fromEulerXYZDegrees(amount)).matrix
                    } else {
                        guard simd_abs(amount).min() >= Transform.minScaleMagnitude else {
                            throw PolyCoreError.invalidOperation("“\(node.name)” scales a copy to nothing. Keep every scale away from zero, or delete those copies.")
                        }
                        change = simd_double4x4(diagonal: SIMD4(amount, 1))
                    }
                    // T(pivot) * change * T(-pivot), in copy or host coordinates.
                    // Old nonlocal rotations without a pivot turned each copy in place.
                    if let center = centers?[row] ?? pivot {
                        change.columns.3 = SIMD4(center, 1) - change * SIMD4(center, 0)
                    }
                    var transformed = local ? old * change : change * old
                    if !local, localField == nil, node.kind == .rotateInstances, centers == nil, pivot == nil {
                        transformed.columns.3 = old.columns.3
                    }
                    new = transformed
                }
                return p.replacing(matrix: simd_float4x4(placement: new))
            })
            copy.depth = set.depth
            return copy
        }
    }

    /// Extrude with fields. A distance field pulls each face out by itself.
    func extrude(_ node: GeometryNode, _ mesh: MeshHandle, distance: Double) throws -> (mesh: MeshHandle, diagnostics: [DiagnosticItem]) {
        guard mesh.faceCount > 0 else { return (mesh, []) }
        let result = try node.fields.map { try fields($0, mesh: mesh, domain: .face) }
        let chosen = result?.selection, distances = result?.numbers("distance")
        var amounts: [UInt64: Double] = [:]
        var ids: [UInt64] = []
        for (i, face) in mesh.faces.enumerated() where chosen?[i] != false {
            let amount = distances?[i] ?? distance
            guard abs(amount) > 1e-9 else { continue }
            ids.append(face.id)
            amounts[face.id] = amount
        }
        guard !ids.isEmpty else { return (mesh, []) }
        guard distances != nil || node.parameters["individual"]?.boolValue == true else {
            let out = try mesh.extrudeRegion(faceIDs: ids, distance: distance).get()
            return (out.mesh, out.diagnostics)
        }
        let first = amounts[ids[0]]!
        let out = try mesh.extrudeIndividualFaces(faceIDs: ids, distance: first).get()
        if ids.allSatisfy({ amounts[$0] == first }) { return (out.mesh, out.diagnostics) }
        // Each cap keeps its face ID and owns its points, so every cap can move on its own.
        var positions = out.mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        for face in out.mesh.faces {
            guard let amount = amounts[face.id] else { continue }
            let shift = mesh.faceNormal(faceID: face.id) * (amount - first)
            for corner in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) {
                if let v = out.mesh.index(ofVertex: out.mesh.corners[corner].vertexID) { positions[v] += shift }
            }
        }
        return (try out.mesh.rebuildingWithPositions(positions).get(), out.diagnostics)
    }
}

extension GeometryFieldContext {
    convenience init(points: [EvaluatedPointInstance]) throws {
        let ids = points.map(\.stableID)
        guard points.count <= 2_000_000, points.allSatisfy({ $0.position.isFinite }),
              zip(ids, ids.dropFirst()).allSatisfy({ $0 < $1 }) || Set(ids).count == ids.count else {
            throw PolyCoreError.invalidOperation("Point fields need one finite position and a unique stable ID per element.")
        }
        self.init(positions: points.map(\.position), ids: ids)
        if !points.isEmpty, points.allSatisfy({ $0.curve != nil }) {
            tangents = points.map { $0.curve!.tangent }
            parameters = points.map { $0.curve!.parameter }
        }
    }
}
