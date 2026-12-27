import Foundation
import PolyGeometry
import simd

/// A world-space transform sampled from a gesture. Numeric input is authoritative
/// and is expressed in meters, degrees or dimensionless scale, respectively.
public struct MeshEditTransform: Sendable {
    public enum Motion: Sendable {
        case move(SIMD3<Double>)
        case rotate(degrees: Double, axis: SIMD3<Double>)
        case scale(SIMD3<Double>)
    }

    public let motion: Motion
    public let pivot: SIMD3<Double>
    public let individualOrigins: Bool
    public let basis: simd_double3x3
    public let constraint: SnapAxisConstraint
    public let numericOverride: Double?
    public let proportionalRadius: Double?
    public let falloff: FalloffMode

    public init(_ motion: Motion, pivot: SIMD3<Double>, individualOrigins: Bool = false,
                basis: simd_double3x3 = matrix_identity_double3x3, constraint: SnapAxisConstraint = .none,
                numericOverride: Double? = nil, proportionalRadius: Double? = nil, falloff: FalloffMode = .smooth) {
        self.motion = motion
        self.pivot = pivot
        self.individualOrigins = individualOrigins
        self.basis = basis
        self.constraint = constraint
        self.numericOverride = numericOverride
        self.proportionalRadius = proportionalRadius
        self.falloff = falloff
    }

    func matrix() throws -> simd_double4x4 {
        guard pivot.isFinite, basis.determinant.isFinite, abs(basis.determinant) > 1e-12,
              numericOverride?.isFinite != false,
              proportionalRadius.map({ $0.isFinite && $0 > 0 }) ?? true else {
            throw PolyCoreError.invalidOperation("Choose a finite transform and a positive falloff radius.")
        }
        let result: simd_double4x4
        switch try resolved().motion {
        case .move(let delta): result = Transform(translation: delta).matrix
        case .rotate(let degrees, let axis):
            guard let unit = axis.normalized(), degrees.isFinite else {
                throw PolyCoreError.invalidOperation("Rotation needs a valid axis and angle.")
            }
            result = Transform(rotation: Quatd(axis: unit, angleDegrees: degrees)).matrix
        case .scale(let scale):
            guard scale.isFinite, min(abs(scale.x), abs(scale.y), abs(scale.z)) > 1e-12 else {
                throw PolyCoreError.invalidOperation("Scale must be finite and nonzero.")
            }
            let m = basis * simd_double3x3(diagonal: scale) * basis.inverse
            result = simd_double4x4(SIMD4(m.columns.0, 0), SIMD4(m.columns.1, 0),
                                    SIMD4(m.columns.2, 0), SIMD4(0, 0, 0, 1))
        }
        guard result.isFinite else { throw PolyCoreError.invalidOperation("This move needs ordinary numbers.") }
        return result
    }
}

/// Selection-scoped flags. The commands share identities between the palette and menu.
public enum MeshShadingAction: String, CaseIterable, Sendable {
    case markSharp = "model.markSharp"
    case clearSharp = "model.clearSharp"
    case shadeSmooth = "model.shadeSmooth"
    case shadeFlat = "model.shadeFlat"

    public var title: String {
        switch self {
        case .markSharp: return "Mark Sharp"
        case .clearSharp: return "Clear Sharp"
        case .shadeSmooth: return "Shade Smooth"
        case .shadeFlat: return "Shade Flat"
        }
    }

    public var domain: ComponentDomain {
        switch self {
        case .markSharp, .clearSharp: return .edge
        case .shadeSmooth, .shadeFlat: return .face
        }
    }

    fileprivate func apply(to mesh: MeshHandle, ids: [UInt64]) throws -> MeshHandle {
        switch self {
        case .markSharp, .clearSharp:
            let sharp = UInt32(PG_EDGE_SHARP.rawValue)
            return try mesh.setEdgeFlags(edgeIDs: ids, setFlags: self == .markSharp ? sharp : 0,
                                         clearFlags: self == .clearSharp ? sharp : 0).get().mesh
        case .shadeSmooth, .shadeFlat:
            return try mesh.setFaceAttributes(faceIDs: ids, smooth: self == .shadeSmooth).get().mesh
        }
    }
}

/// Each step resolves IDs against its preview base. Replaying a changed numeric
/// value never feeds the last provisional mesh back through an edit.
public enum MeshEditOperation: Sendable {
    case transform(MeshEditTransform)
    case extrudeEdges(worldDelta: SIMD3<Double>)
    case vertexSlide(factor: Double, neighborIndex: Int)
    case extrude(distance: Double, individual: Bool = false)
    case inset(thickness: Double, depth: Double, individual: Bool = false)
    case bevel(width: Double, segments: UInt32, profile: Double = 0.5, corner: MeshBevelCorner = .smooth)
    case tool(MeshTool, MeshToolValues = .init())
    case loopCut(count: UInt32, slide: Double)
    case edgeRoute(MeshEdgeRoute, paths: [ObjectID: [UInt64]] = [:])
    case connect
    case knife(firstFraction: Double, secondFraction: Double)
    /// Cuts one selected mesh along traced segments. Needs no selected components.
    case cutPath(ObjectID, [KnifeSegment])
    case slide(factor: Double)
    case fill
    case gridFill(span: UInt32 = 0, offset: Int32 = 0, simple: Bool = true)
    case bridge(twist: Int32, cuts: UInt32 = 0)
    case split
    case dissolve
    case dissolveVertices
    case merge(toActive: Bool)
    case weld(distance: Double)
    case poke(offset: Double)
    case subdivide(cuts: Int)
    case spin(axis: Axis3D, degrees: Double, steps: Int)
    case shrinkFatten(distance: Double)
    case smooth(factor: Double, iterations: Int)
    case sphere(factor: Double)
    case flipNormals
    case recalculateNormals
    case edgeFlags(set: UInt32, clear: UInt32)
    case edgeCrease(Float)
    case edgeValues(MeshEdgeValues)
    case mergeFaces(FaceMergeSettings)
    case shading(MeshShadingAction)
    case triangulate
    case delete
    case deleteLoose

    public struct Output: Sendable {
        public let command: DocumentCommand
        public let remaps: [ObjectID: MeshRemapTable]
        public let selection: SelectionState
        /// What differs from the choices that were made, such as corners too tight to round.
        public var notes: [String] = []
    }

    public func prepare(label: String, snapshot: DocumentSnapshot, selection: SelectionState,
                        worldMatrices: [ObjectID: simd_double4x4] = [:]) throws -> Output {
        guard selection.mode == .edit else { throw PolyCoreError.invalidOperation("Enter Edit mode first.") }
        let input: ComponentDomain
        let result: ComponentDomain?
        switch self {
        case .transform, .delete, .deleteLoose, .smooth, .sphere, .shrinkFatten, .recalculateNormals, .triangulate:
            input = selection.domain; result = nil
        case .tool(let tool, _):
            if let reason = tool.refusal(selection) { throw PolyCoreError.invalidOperation(reason) }
            input = selection.domain; result = nil
        case .poke, .subdivide, .spin, .flipNormals: input = .face; result = .face
        case .edgeFlags, .edgeCrease, .edgeValues: input = .edge; result = .edge
        case .mergeFaces:
            guard selection.domain == .face else { throw PolyCoreError.invalidOperation("Select faces first.") }
            input = .face
            result = .face
        case .shading(let action):
            guard selection.domain == action.domain else {
                throw PolyCoreError.invalidOperation(action.domain == .edge ? "Select edges first." : "Select faces first.")
            }
            input = action.domain
            result = nil
        case .extrudeEdges:
            guard selection.domain == .edge else { throw PolyCoreError.invalidOperation("Select boundary edges first.") }
            input = .edge; result = .edge
        case .vertexSlide:
            guard selection.domain == .vertex else { throw PolyCoreError.invalidOperation("Select vertices first.") }
            input = .vertex; result = .vertex
        case .extrude, .inset: input = .face; result = .face
        case .gridFill:
            guard selection.domain == .edge else { throw PolyCoreError.invalidOperation("Select a boundary in Edge mode.") }
            input = .edge; result = .face
        case .bevel, .fill, .bridge, .dissolve: input = .edge; result = .face
        case .edgeRoute(let route, _):
            guard selection.domain == route.domain else { throw PolyCoreError.invalidOperation(route.prompt) }
            input = route.domain
            result = .edge
        case .connect: input = .vertex; result = .edge
        case .cutPath: input = selection.domain; result = .edge
        case .loopCut, .split, .knife, .slide: input = .edge; result = .edge
        case .dissolveVertices:
            guard selection.domain == .vertex else { throw PolyCoreError.invalidOperation("Select vertices in Vertex mode.") }
            input = .vertex
            result = nil
        case .merge, .weld: input = .vertex; result = .vertex
        }
        let includeAll: Bool
        switch self {
        case .triangulate, .recalculateNormals, .cutPath:
            includeAll = true
        case .tool(let tool, _): includeAll = tool.takesAll && selection.totalComponentCount == 0
        case .weld, .poke, .subdivide, .spin, .flipNormals, .smooth, .sphere, .shrinkFatten:
            includeAll = selection.totalComponentCount == 0 && selection.componentCount(in: input) == 0
        default: includeAll = false
        }
        var next = selection
        var remaps: [ObjectID: MeshRemapTable] = [:]
        var notes: [String] = []
        var outputs: [(MeshID, MeshHandle)] = []
        var carried: [DocumentCommand] = []
        var seen = Set<MeshID>()
        for id in selection.selectedObjectIDs {
            let components = selection.components(for: id)
            var ids = components[input].sorted()
            guard includeAll || !ids.isEmpty else { continue }
            if case .cutPath(let target, _) = self, target != id { continue }
            guard let data = snapshot.objects[id]?.kind.meshData, let mesh = snapshot.meshes[data.meshID],
                  !snapshot.effectiveLocked(objectID: id), snapshot.effectiveViewportVisible(objectID: id) else {
                throw PolyCoreError.invalidOperation("The edited mesh is missing, hidden or locked.")
            }
            guard snapshot.geometrySources[data.meshID] == nil else {
                throw PolyCoreError.invalidOperation("Convert an editable curve or text copy to mesh before baking or editing its vertices.")
            }
            guard seen.insert(data.meshID).inserted else {
                throw PolyCoreError.invalidOperation("Two selected objects share the same mesh. Select only one of them.")
            }
            guard ids.allSatisfy({ mesh.containsComponent($0, in: input) }) else {
                throw PolyCoreError.invalidOperation("The selected parts are not there any more. Select them again.")
            }
            // Hidden parts take no part in an edit of the whole mesh.
            let shown = snapshot.sculpts[data.meshID] == nil ? mesh.visibleComponents() : nil
            if let shown {
                guard shown[input].isSuperset(of: ids) else { throw PolyCoreError.invalidOperation("Reveal the hidden parts before editing them.") }
                switch self {
                case .triangulate, .recalculateNormals: throw PolyCoreError.invalidOperation("Reveal the hidden faces first. This changes the whole mesh.")
                case .cutPath: break
                default: if includeAll { ids = shown[input].sorted() }
                }
            }
            let wholeMesh = includeAll && shown == nil
            let output: MeshEditResult
            var sources: [MeshVertexSource]?
            var toolDomain: ComponentDomain?
            switch self {
            case .transform(let request):
                let world = worldMatrices[id] ?? snapshot.worldMatrix(objectID: id)
                let inverse = world.inverse
                guard inverse.isFinite else { throw PolyCoreError.invalidOperation("This object has a size of 0. Give it a size above 0 first.") }
                let vertices = try mesh.componentVertices(input, ids: ids)
                let center = request.individualOrigins ? mesh.componentCenter(vertices, world: world) : request.pivot
                let local = inverse * Transform(translation: center).matrix * (try request.matrix())
                    * Transform(translation: -center).matrix * world
                output = try mesh.transformVertices(vertexIDs: vertices, transform: local, pivot: .zero,
                    proportional: request.proportionalRadius != nil,
                    proportionalRadius: request.proportionalRadius ?? 0, falloff: request.falloff).get()
            case .extrudeEdges(let delta):
                let inverse = (worldMatrices[id] ?? snapshot.worldMatrix(objectID: id)).inverse
                guard inverse.isFinite && delta.isFinite else {
                    throw PolyCoreError.invalidOperation("This move needs ordinary numbers, and the object a size above 0.")
                }
                output = try mesh.extrudeBoundaryEdges(edgeIDs: ids, delta: inverse.transformDirection(delta)).get()
            case .vertexSlide(let factor, let index):
                output = try mesh.slideVertices(vertexIDs: ids, factor: factor, neighborIndex: index)
            case .extrude(let distance, let individual):
                if individual {
                    output = try mesh.extrudeIndividualFaces(faceIDs: ids, distance: distance).get()
                } else {
                    output = try mesh.extrudeRegion(faceIDs: ids, distance: distance).get()
                }
            case .inset(let thickness, let depth, let individual):
                output = try mesh.insetFaces(faceIDs: ids, thickness: thickness, depth: depth, individual: individual).get()
            case .bevel(let width, let segments, let profile, let corner):
                let made = try mesh.bevel(.edge, ids: ids, width: width, segments: segments, profile: profile, corner: corner)
                output = made.result
                sources = made.sources
            case .tool(let tool, let values):
                let made = try mesh.apply(tool, values, domain: input, ids: ids, world: worldMatrices[id] ?? snapshot.worldMatrix(objectID: id),
                                          pivot: try snapshot.selectionCenter(selection, worldMatrices: worldMatrices))
                guard let domain = made.domain else {
                    outputs.append((data.meshID, try mesh.protectingHiddenParts(in: made.result.mesh, onlyMoves: true)))
                    continue
                }
                output = made.result
                sources = made.sources
                toolDomain = domain
            case .loopCut(let count, let slide):
                let start = components.active.flatMap { components.edges.contains($0) ? $0 : nil } ?? ids[0]
                output = try mesh.loopCut(startEdgeID: start, cutCount: count, slide: slide).get()
            case .edgeRoute(let route, let paths):
                if route == .connectPath {
                    guard let order = paths[id] ?? (ids.count == 2 ? ids : nil),
                          order.count == ids.count, Set(order) == components.vertices else {
                        throw PolyCoreError.invalidOperation("Order the selected vertices on each edited mesh.")
                    }
                    output = try mesh.connectPath(vertexIDs: order).get()
                } else {
                    output = try mesh.rotateEdges(edgeIDs: ids, counterClockwise: route == .rotateCounterClockwise).get()
                }
            case .connect, .knife:
                guard ids.count == 2 else {
                    throw PolyCoreError.invalidOperation("Choose exactly two endpoints on each edited mesh.")
                }
                let first: Double, second: Double
                if case .knife(let a, let b) = self { first = a; second = b }
                else { first = 0; second = 0 }
                let reversed = components.active == ids[0]
                output = try mesh.cutFace(domain: MeshDomain(componentDomain: input),
                    firstID: reversed ? ids[1] : ids[0], secondID: reversed ? ids[0] : ids[1],
                    firstFraction: first, secondFraction: second).get()
            case .cutPath(_, let segments):
                output = try mesh.cut(along: segments).get()
            case .slide(let factor):
                output = try mesh.slideEdgeStrips(edgeIDs: ids, factor: factor)
            case .fill:
                output = try mesh.fillLoop(edgeIDs: ids).get()
            case .gridFill(let span, let offset, let simple):
                output = try mesh.gridFill(edgeIDs: ids, span: span, offset: offset, simple: simple,
                                           documentID: snapshot.documentID)
            case .bridge(let twist, let cuts):
                let pair = try mesh.boundaryPair(ids)
                output = try mesh.bridgeLoops(loopAEdges: pair.0, loopBEdges: pair.1, twist: twist, cuts: cuts).get()
            case .split:
                output = try mesh.splitEdges(edgeIDs: ids).get()
            case .dissolveVertices:
                output = try mesh.dissolveVertices(vertexIDs: ids, documentID: snapshot.documentID)
            case .dissolve:
                output = try mesh.dissolveEdges(edgeIDs: ids).get()
            case .merge(let toActive):
                guard ids.count >= 2, !toActive || components.active.map(components.vertices.contains) == true else {
                    throw PolyCoreError.invalidOperation("Select two or more vertices and an active vertex on each mesh.")
                }
                output = try mesh.mergeVertices(vertexIDs: ids, toActive: toActive,
                                                activeVertexID: components.active ?? 0).get()
            case .weld(let distance):
                output = try mesh.weldByDistance(vertexIDs: wholeMesh ? nil : ids, distance: distance).get()
                if output.remap.mergedCount == 0 { continue }
            case .poke(let offset):
                let refined = try mesh.pokeFaces(faceIDs: ids, offset: offset).get()
                output = mesh.refinedResult(refined, selectedFaces: ids)
            case .subdivide(let cuts):
                let refined = try mesh.subdivideFaces(faceIDs: ids, cuts: cuts).get()
                output = mesh.refinedResult(refined, selectedFaces: ids)
            case .spin(let axis, let degrees, let steps):
                let spun = try mesh.spinFaces(faceIDs: ids, axis: axis, angleDegrees: degrees, steps: steps).get()
                output = mesh.refinedResult(spun, selectedFaces: ids)
            case .smooth, .sphere, .shrinkFatten:
                let vertices = wholeMesh ? nil : try mesh.componentVertices(input, ids: ids)
                let edited: MeshHandle
                switch self {
                case .smooth(let factor, let iterations):
                    edited = try mesh.smoothVertices(vertexIDs: vertices, factor: factor, iterations: iterations).get()
                case .sphere(let factor):
                    edited = try mesh.toSphere(vertexIDs: vertices, factor: factor).get()
                case .shrinkFatten(let distance):
                    edited = try mesh.shrinkFatten(vertexIDs: vertices, distance: distance).get()
                default: throw PolyCoreError.invalidOperation("Unsupported vertex operation.")
                }
                outputs.append((data.meshID, try mesh.protectingHiddenParts(in: edited, onlyMoves: true)))
                continue
            case .mergeFaces(let settings):
                output = try mesh.mergeFaces(faceIDs: ids, settings: settings).get()
                if output.remap.deletedFaces.isEmpty { continue }
            case .shading(let action):
                outputs.append((data.meshID, try action.apply(to: mesh, ids: ids)))
                continue
            case .edgeFlags(let set, let clear):
                let edited = try mesh.setEdgeFlags(edgeIDs: ids, setFlags: set, clearFlags: clear).get()
                outputs.append((data.meshID, try mesh.protectingHiddenParts(in: edited.mesh)))
                continue
            case .edgeCrease(let weight):
                let edited = try mesh.settingCreases(edgeIDs: ids, weights: Array(repeating: weight, count: ids.count))
                outputs.append((data.meshID, try mesh.protectingHiddenParts(in: edited)))
                continue
            case .edgeValues(let values):
                let edited = try mesh.setting(values, edgeIDs: ids, world: worldMatrices[id] ?? snapshot.worldMatrix(objectID: id))
                outputs.append((data.meshID, try mesh.protectingHiddenParts(in: edited)))
                continue
            case .flipNormals, .recalculateNormals:
                let edited: MeshHandle
                if case .flipNormals = self { edited = try mesh.flipNormals(faceIDs: wholeMesh ? nil : ids).get().mesh }
                else { edited = try mesh.recalculateNormals(outward: true).get().mesh }
                outputs.append((data.meshID, try mesh.protectingHiddenParts(in: edited)))
                continue
            case .triangulate:
                output = try mesh.commitTriangulate().get()
            case .deleteLoose:
                let loose = Set(try mesh.selectTopology(.loose(input)))
                let removing = ids.filter { loose.contains($0) }
                guard !removing.isEmpty else { continue }
                output = try mesh.deleteElements(domain:MeshDomain(componentDomain:input),elementIDs:removing).get()
            case .delete:
                output = try mesh.deleteElements(domain: MeshDomain(componentDomain: input), elementIDs: ids).get()
            }
            if !output.remap.createdVertices.isEmpty || !output.remap.deletedVertices.isEmpty {
                if let sources {
                    carried += snapshot.carryingVertexData(data.meshID, from: mesh, to: output.mesh, sources: sources)
                } else { try snapshot.requireUnboundVertices(data.meshID) }
            }
            var onlyMoves = false
            if case .transform = self { onlyMoves = true }
            let edited = try mesh.protectingHiddenParts(in: output.mesh, onlyMoves: onlyMoves)
            outputs.append((data.meshID, edited))
            remaps[id] = output.remap
            for note in output.notes where !notes.contains(note) { notes.append(note) }
            if case .transform = self {
                if !output.remap.faceDescendants.isEmpty && (!components.faces.isEmpty || !components.corners.isEmpty) {
                    var after = components
                    after.followSplits(output.remap, from: mesh, to: edited, domain: input)
                    next.setComponents(after, for: id)
                }
                continue
            }
            var after = MeshComponentSelection()
            if case .deleteLoose = self {
                after[input] = Set(ids.filter { output.mesh.containsComponent($0, in:input) })
                after.active = components.active.flatMap { after[input].contains($0) ? $0 : nil } ?? after[input].min()
            }
            if let result = toolDomain ?? result {
                next.domain = result
                let candidates: [UInt64]
                switch self {
                case .merge, .weld:
                    candidates = ids.map { output.remap.vertexRemaps[$0] ?? $0 }
                case .split:
                    candidates = ids.map { output.remap.edgeRemaps[$0] ?? $0 } + output.remap.createdEdges
                default: candidates = output.remap.selectedResult
                }
                after[result] = Set(candidates.filter { output.mesh.containsComponent($0, in: result) })
                if case .extrudeEdges = self, let edge = components.active,
                   let copy = output.remap.edgeRemaps[edge], after.edges.contains(copy) {
                    after.active = copy
                } else if let active = components.active, after[result].contains(active) {
                    after.active = active
                } else {
                    after.active = after[result].min()
                }
            }
            next.setComponents(after, for: id)
        }
        if case .weld = self, outputs.isEmpty {
            throw PolyCoreError.invalidOperation("No vertices within the weld distance.")
        }
        if case .mergeFaces = self, outputs.isEmpty {
            throw PolyCoreError.invalidOperation("No compatible adjacent faces. Check your selection, angles and protected boundaries.")
        }
        if outputs.isEmpty, case .deleteLoose = self {
            throw PolyCoreError.invalidOperation("Select loose components in the active vertex, edge or face domain.")
        }
        guard !outputs.isEmpty else { throw PolyCoreError.invalidOperation("Select components to edit.") }
        let commands = outputs.map { DocumentCommand.replaceMesh(meshID: $0.0, newMesh: $0.1,
                                                                 label: label, newSelection: next) } + carried
        return Output(command: .batch(commands: commands, label: label), remaps: remaps, selection: next, notes: notes)
    }

    private var onlyMovesPoints: Bool {
        switch self {
        case .transform, .smooth, .sphere, .shrinkFatten, .vertexSlide: return true
        default: return false
        }
    }

    @MainActor
    @discardableResult
    public func preview(in history: TransactionHistory, worldMatrices: [ObjectID: simd_double4x4] = [:], stage: ShapeKeyStage? = nil,
                        for request: HistoryRequest? = nil) throws -> Output {
        guard let session = history.previewSession, request.map(history.accepts) ?? true else {
            throw PolyCoreError.invalidPreviewState("This edit preview is no longer active.")
        }
        let token = request ?? history.request
        do {
            let output = try prepare(label: session.label, snapshot: stage?.staging(session.baseSnapshot) ?? session.baseSnapshot,
                                     selection: session.baseSelection,
                                     worldMatrices: worldMatrices)
            _ = try history.updatePreview(command: stage?.redirecting(output.command, in: session.baseSnapshot, isMove: onlyMovesPoints) ?? output.command, for: token).get()
            return output
        } catch {
            history.invalidatePreviewResult(for: token)
            throw error
        }
    }
}

private extension MeshComponentSelection {
    mutating func followSplits(_ remap: MeshRemapTable, from source: MeshHandle, to edited: MeshHandle, domain: ComponentDomain) {
        for parent in remap.deletedFaces {
            guard let children = remap.faceDescendants[parent] else { continue }
            let selected = faces.remove(parent) != nil
            // A vertex identifies a corner only within its own face. A seam can
            // have independently selected UVs on the other side of the same edge.
            var picked = Set<UInt64>()
            if !corners.isEmpty, let face = source.findFace(id: parent) {
                let start = Int(face.cornerStart)
                for corner in source.corners[start..<(start + Int(face.cornerCount))] {
                    if corners.remove(corner.id) != nil { picked.insert(corner.vertexID) }
                }
            }
            guard selected || !picked.isEmpty else { continue }
            for child in children {
                guard let face = edited.findFace(id: child), face.flags & MeshHandle.hiddenBit == 0 else { continue }
                if selected {
                    faces.insert(child)
                    if domain == .face && active == parent { active = child }
                }
                if !picked.isEmpty {
                    let start = Int(face.cornerStart)
                    for corner in edited.corners[start..<(start + Int(face.cornerCount))] where picked.contains(corner.vertexID) {
                        corners.insert(corner.id)
                    }
                }
            }
        }
    }
}

extension MeshHandle {
    fileprivate func refinedResult(_ edited: MeshHandle, selectedFaces: [UInt64]) -> MeshEditResult {
        let newFaces = edited.faces.compactMap { findFace(id: $0.id) == nil ? $0.id : nil }
        let remap = MeshRemapTable(
            vertexRemaps: [:], edgeRemaps: [:], faceRemaps: [:],
            createdVertices: edited.vertices.compactMap { findVertex(id: $0.id) == nil ? $0.id : nil },
            createdEdges: edited.edges.compactMap { findEdge(id: $0.id) == nil ? $0.id : nil },
            createdFaces: newFaces, deletedVertices: [], deletedEdges: [], deletedFaces: [],
            selectedResult: selectedFaces.isEmpty ? [] : selectedFaces + newFaces,
            discardedSplitNormals: false, maxFeasibleWidth: 0, mergedCount: 0)
        return MeshEditResult(mesh: edited, remap: remap, diagnostics: [])
    }

    fileprivate func boundaryPair(_ ids: [UInt64]) throws -> ([UInt64], [UInt64]) {
        let invalid = PolyCoreError.invalidOperation("Select two disjoint closed boundary loops on each mesh.")
        var adjacency: [UInt64: [UInt64]] = [:]
        for id in ids {
            guard let edge = findEdge(id: id) else { throw invalid }
            adjacency[edge.v0, default: []].append(id)
            adjacency[edge.v1, default: []].append(id)
        }
        guard adjacency.values.allSatisfy({ $0.count == 2 }) else { throw invalid }
        var remaining = Set(ids)
        var loops: [[UInt64]] = []
        for id in ids where remaining.contains(id) {
            guard loops.count < 2 else { throw invalid }
            var queue = [id], loop: [UInt64] = []
            while let next = queue.popLast() {
                guard remaining.remove(next) != nil, let edge = findEdge(id: next) else { continue }
                loop.append(next)
                queue.append(contentsOf: adjacency[edge.v0] ?? [])
                queue.append(contentsOf: adjacency[edge.v1] ?? [])
            }
            loops.append(loop)
        }
        guard loops.count == 2 else { throw invalid }
        return (loops[0], loops[1])
    }

    /// Build a right-handed orientation from an authored face's normal and first
    /// nondegenerate edge, including world transforms and non-uniform scales.
    public func orientation(faceID: UInt64, world: simd_double4x4) throws -> simd_double3x3 {
        let invalid = PolyCoreError.invalidOperation("Choose a valid face with a nonzero normal.")
        guard let face = findFace(id: faceID),
              let z = world.transformNormal(faceNormal(faceID: faceID)).normalized() else { throw invalid }
        let start = Int(face.cornerStart)
        guard let first = findVertex(id: corners[start].vertexID) else { throw invalid }
        for k in 1..<Int(face.cornerCount) {
            guard let other = findVertex(id: corners[start + k].vertexID) else { continue }
            let edge = world.transformDirection(SIMD3<Double>(pgVec3d: other.position) - SIMD3<Double>(pgVec3d: first.position))
            if let y = simd_cross(z, edge).normalized() {
                return simd_double3x3(columns: (simd_cross(y, z), y, z))
            }
        }
        throw invalid
    }

    public func containsComponent(_ id: UInt64, in domain: ComponentDomain) -> Bool {
        switch domain {
        case .vertex: return findVertex(id: id) != nil
        case .edge: return findEdge(id: id) != nil
        case .face: return findFace(id: id) != nil
        }
    }

    public func componentVertices(_ domain: ComponentDomain, ids: [UInt64]) throws -> [UInt64] {
        if domain == .vertex { return ids }
        return try convertSelection(from: MeshDomain(componentDomain: domain), ids: ids, to: .vertex).get()
    }

    public func componentCenter(_ ids: [UInt64], world: simd_double4x4) -> SIMD3<Double> {
        guard !ids.isEmpty else { return world.transformPoint(.zero) }
        var sum = SIMD3<Double>.zero
        for id in ids {
            if let v = findVertex(id: id) { sum += world.transformPoint(SIMD3<Double>(pgVec3d: v.position)) }
        }
        return sum / Double(ids.count)
    }
}

private extension DocumentSnapshot {
    /// World-space middle of every selected vertex, over all edited meshes.
    func selectionCenter(_ selection: SelectionState, worldMatrices: [ObjectID: simd_double4x4]) throws -> SIMD3<Double> {
        var sum = SIMD3<Double>.zero, count = 0.0
        for id in selection.selectedObjectIDs {
            let ids = selection.components(for: id)[selection.domain].sorted()
            guard !ids.isEmpty, let key = objects[id]?.kind.meshData?.meshID, let mesh = meshes[key] else { continue }
            let vertices = try mesh.componentVertices(selection.domain, ids: ids)
            sum += mesh.componentCenter(vertices, world: worldMatrices[id] ?? worldMatrix(objectID: id)) * Double(vertices.count)
            count += Double(vertices.count)
        }
        return count > 0 ? sum / count : .zero
    }

    func requireUnboundVertices(_ meshID: MeshID) throws {
        for id in objectsUsingMesh(meshID) {
            if let data = objects[id]?.kind.meshData, data.skinBinding != nil || !data.shapeKeys.isEmpty {
                throw PolyCoreError.invalidOperation("This shape has bones or shape keys that follow its vertices, so vertices cannot be added or removed.")
            }
        }
    }

    func partitionSource(_ id: ObjectID) throws -> (SceneObject, MeshObjectData, MeshHandle) {
        guard let object = objects[id], let data = object.kind.meshData, let mesh = meshes[data.meshID],
              !mesh.isReadOnlyPreview, !effectiveLocked(objectID: id), effectiveViewportVisible(objectID: id) else {
            throw PolyCoreError.invalidOperation("Choose editable, visible meshes.")
        }
        guard geometrySources[data.meshID] == nil, data.geometryGraph == nil else {
            throw PolyCoreError.invalidOperation("Convert an editable copy to mesh before separating or joining it.")
        }
        try requireUnboundVertices(data.meshID)
        guard object.constraints.isEmpty, !clips.values.contains(where: { clip in
            clip.tracks.contains { $0.target.objectID == id }
        }) else {
            throw PolyCoreError.invalidOperation("Bake the animation or constraints on a copy before separating or joining.")
        }
        return (object, data, mesh)
    }
}

public extension MeshEditOperation {
    /// Construct every part before publication. The final replacements restore
    /// the edit selection after addObject selects its newly-created object.
    static func separate(snapshot: DocumentSnapshot, selection: SelectionState) throws -> DocumentCommand {
        guard selection.mode == .edit else { throw PolyCoreError.invalidOperation("Enter Edit mode first.") }
        var add: [DocumentCommand] = []
        var replace: [DocumentCommand] = []
        var next = selection
        next.clearComponentSelection()
        var names = Set(snapshot.objects.values.map(\.name))
        for id in selection.selectedObjectIDs {
            let faces = selection.components(for: id).faces.sorted()
            guard !faces.isEmpty else { continue }
            let (object, data, mesh) = try snapshot.partitionSource(id)
            guard snapshot.objectsUsingMesh(data.meshID).count == 1 else {
                throw PolyCoreError.invalidOperation("Make the source mesh unique before separating its faces.")
            }
            guard faces.count < mesh.faceCount, faces.allSatisfy({ mesh.findFace(id: $0) != nil }) else {
                throw PolyCoreError.invalidOperation("Choose a valid subset and leave at least one face on the source.")
            }
            let part = try mesh.separateFaces(faceIDs: faces).get()
            var copied = data
            copied.meshID = part.separated.meshID
            try copied.carryVertexGroups(from: mesh, to: part.separated)
            copied.modifiers = data.modifiers.map {
                ModifierSpec(name: $0.name, enabled: $0.enabled, kind: $0.kind, reach: $0.reach, hiddenIn: $0.hiddenIn)
            }
            let base = object.name + " Part"
            var name = base, serial = 1
            while !names.insert(name).inserted {
                name = base + String(format: ".%03d", serial)
                serial += 1
            }
            let new = SceneObject(name: name, collectionID: object.collectionID, parentID: object.parentID,
                                  transform: object.transform, viewportVisible: object.viewportVisible,
                                  renderVisible: object.renderVisible, kind: .mesh(copied))
            add.append(.addObject(object: new, mesh: part.separated, meshName: name))
            replace.append(.replaceMesh(meshID: data.meshID, newMesh: part.remaining, label: "Separate Faces", newSelection: next))
        }
        guard !add.isEmpty else { throw PolyCoreError.invalidOperation("Select faces to separate.") }
        return .batch(commands: add + replace, label: "Separate Faces")
    }

    /// Preserve each material slot, including unassigned slots. Refuse to delete
    /// anything still used as a dependency elsewhere in the document.
    static func join(snapshot: DocumentSnapshot, selection: SelectionState) throws -> DocumentCommand {
        guard selection.mode == .object, let active = selection.activeObjectID,
              selection.selectedObjectIDs.contains(active), selection.selectedObjectIDs.count >= 2 else {
            throw PolyCoreError.invalidOperation("Select at least two mesh objects in Object mode to join.")
        }
        let other = selection.selectedObjectIDs.filter { $0 != active }
        let deleting = Set(other)
        guard !deleting.isEmpty, deleting.count == other.count else {
            throw PolyCoreError.invalidOperation("Choose distinct objects to join.")
        }
        for object in snapshot.objects.values where !deleting.contains(object.id) {
            let targets = object.constraints.flatMap(\.dependencies)
            let modifiers = object.kind.meshData?.modifiers.flatMap(\.targetObjectIDs) ?? []
            guard deleting.isDisjoint(with: targets), deleting.isDisjoint(with: modifiers) else {
                throw PolyCoreError.invalidOperation("Reassign the constraint or modifier targeting a joined object first.")
            }
            guard deleting.isDisjoint(with: object.kind.meshData?.geometryGraph?.referencedObjects ?? []) else {
                throw PolyCoreError.invalidOperation("The geometry nodes of “\(object.name)” read a joined object. Choose another object there first.")
            }
        }
        for rig in snapshot.skeletons.values where !deleting.isDisjoint(with: rig.ikConstraints.compactMap(\.targetObjectID) + rig.relations.compactMap(\.kind.objectID)) {
            throw PolyCoreError.invalidOperation("Reassign inverse kinematics and bone constraint targets before joining these objects.")
        }
        func source(_ id: ObjectID) throws -> (SceneObject, MeshObjectData, MeshHandle) {
            do { return try snapshot.partitionSource(id) } catch PolyCoreError.invalidOperation(let reason) {
                throw PolyCoreError.invalidOperation("“\(snapshot.objects[id]?.name ?? "An object")” can’t be joined. \(reason)")
            }
        }
        let (_, data, base) = try source(active)
        guard snapshot.objectsUsingMesh(data.meshID).allSatisfy({ $0 == active || deleting.contains($0) }) else {
            throw PolyCoreError.invalidOperation("Make the active mesh unique before joining it to another object.")
        }
        var combined = base
        let inverse = snapshot.worldMatrix(objectID: active).inverse
        var assignments: [DocumentCommand] = []
        var slots = max(1, data.materialSlots.count)
        guard base.faces.allSatisfy({ Int($0.materialSlot) < slots }) else {
            throw PolyCoreError.invalidOperation("Resolve missing materials on the active mesh before joining.")
        }
        for id in other {
            let (part, secondary, mesh) = try source(id)
            guard secondary.modifiers.isEmpty else {
                throw PolyCoreError.invalidOperation("Apply or remove the modifiers of “\(part.name)” before joining.")
            }
            let added = secondary.materialSlots.isEmpty ? [nil] : secondary.materialSlots
            guard slots + added.count <= Int(UInt32.max), mesh.faces.allSatisfy({ Int($0.materialSlot) < added.count }) else {
                throw PolyCoreError.invalidOperation("Resolve missing materials before joining.")
            }
            let triangles = combined.cornerCount - 2 * combined.faceCount + mesh.cornerCount - 2 * mesh.faceCount
            guard triangles <= MeshBudget.triangles else { throw PolyCoreError.invalidOperation("Join exceeds the mesh budget.") }
            combined = try combined.join(secondary: mesh, secondaryToPrimary: inverse * snapshot.worldMatrix(objectID: id),
                                         materialSlotOffset: UInt32(slots)).get().mesh
            // Material layer IDs are local to the source. A shared resource
            // cannot be rebound to a different ID without changing its other users.
            for material in added {
                if let material, let resource = snapshot.materials[material] {
                    for binding in resource.allTextureBindings {
                        let from = binding.uvLayerID ?? mesh.renderUVLayerID
                        let to = binding.uvLayerID ?? combined.renderUVLayerID
                        guard let original = mesh.uvLayers.first(where: { $0.id == from }),
                              combined.uvLayers.contains(where: { $0.id == to && $0.name == original.name }) else {
                            throw PolyCoreError.invalidOperation("Join would change the UV map for '\(resource.name)'. Match the map names and texture assignments first.")
                        }
                    }
                }
                assignments.append(.assignMaterial(objectID: active, slotIndex: slots, materialID: material))
                slots += 1
            }
        }
        var next = selection
        next.selectSingleObject(active)
        // Newly introduced UV layers must exist before assigning their materials.
        assignments.insert(.replaceMesh(meshID: data.meshID, newMesh: combined, label: "Join Meshes", newSelection: next), at: 0)
        assignments.append(.deleteObjects(objectIDs: other, keepChildren: true))
        return .batch(commands: assignments, label: "Join Meshes")
    }
}

public extension MeshHandle {
    /// Sweep one open profile around the local origin into a separate mesh.
    /// A full turn shares the first ring, while the corner UVs split at the seam.
    func spinProfile(edgeIDs: [UInt64], axis: Axis3D, degrees: Double, steps: Int) throws -> MeshHandle {
        guard (1...8192).contains(edgeIDs.count), Set(edgeIDs).count == edgeIDs.count,
              (1...1024).contains(steps), degrees.isFinite, abs(degrees) > 0, abs(degrees) <= 360,
              abs(degrees) / Double(steps) < 180 else {
            throw PolyCoreError.invalidOperation("Choose one open profile, a turn up to 360° and 1–1024 steps under 180° each.")
        }
        let cells = edgeIDs.count * steps
        guard cells <= MeshBudget.triangles / 2 else {
            throw PolyCoreError.invalidOperation("Spin exceeds the triangle budget. Reduce the steps.")
        }
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: cells * 1536 + edgeIDs.count * 512))
        defer { lease.release() }
        if let shown = visibleComponents(), !shown.edges.isSuperset(of: edgeIDs) {
            throw PolyCoreError.invalidOperation("Reveal hidden profile edges first.")
        }
        var neighbors = [UInt64:[UInt64]]()
        for id in edgeIDs {
            guard let e = findEdge(id: id) else { throw PolyCoreError.invalidOperation("Select the profile again.") }
            neighbors[e.v0, default: []].append(e.v1)
            neighbors[e.v1, default: []].append(e.v0)
        }
        let tips = neighbors.filter { $0.value.count == 1 }.keys.sorted()
        guard tips.count == 2, neighbors.values.allSatisfy({ $0.count <= 2 }) else {
            throw PolyCoreError.invalidOperation("Select a chain with two ends and no branches.")
        }
        let direction = axis.unitVector
        var profile = [SIMD3<Double>]()
        var current = tips[0]
        while let edges = neighbors.removeValue(forKey: current), let vertex = findVertex(id: current) {
            let p = vertex.position
            profile.append([p.x,p.y,p.z])
            guard let next = edges.first(where: { neighbors[$0] != nil }) else { break }
            current = next
        }
        guard profile.count == edgeIDs.count + 1 else {
            throw PolyCoreError.invalidOperation("Select a single connected chain of edges.")
        }
        let last = profile.count - 1
        if simd_dot(profile[last] - profile[0], direction) < 0 { profile.reverse() }
        let pole = profile.map { simd_length_squared(simd_cross($0, direction)) == 0 }
        guard !pole.dropFirst().dropLast().contains(true), pole.contains(false) else {
            throw PolyCoreError.invalidOperation("Only the ends of the profile may touch the spin axis.")
        }
        var distance = [0.0]
        for i in 1...last {
            let a = simd_cross(profile[i-1], direction), b = simd_cross(profile[i], direction)
            guard pole[i-1] || pole[i] || simd_dot(a, b) > 0 else {
                throw PolyCoreError.invalidOperation("Keep the profile on one side of the spin axis.")
            }
            distance.append(distance[i-1] + simd_distance(profile[i-1], profile[i]))
        }
        guard distance[last] > 0 else { throw PolyCoreError.invalidOperation("Choose a longer profile.") }
        let closed = abs(degrees) == 360
        var points = [SIMD3<Double>](), sizes = [UInt32](), indices = [UInt32](), uv = [SIMD2<Float>]()
        var first = [UInt32](), previous = [UInt32]()
        for step in 0...steps {
            var ring = [UInt32]()
            if step == steps && closed {
                ring = first
            } else {
                let turn = simd_quatd(angle: degrees * .pi / 180 * Double(step) / Double(steps), axis: direction)
                for i in profile.indices {
                    if step > 0 && pole[i] {
                        ring.append(first[i])
                    } else {
                        ring.append(UInt32(points.count))
                        points.append(turn.act(profile[i]))
                    }
                }
            }
            if step == 0 { first = ring; previous = ring; continue }
            let u = Float(step - 1) / Float(steps), v = Float(step) / Float(steps)
            for i in 0..<last {
                let lo = Float(distance[i] / distance[last]), hi = Float(distance[i+1] / distance[last])
                let start = indices.count
                indices.append(previous[i])
                uv.append([pole[i] ? (u+v)/2 : u,lo])
                if !pole[i] { indices.append(ring[i]); uv.append([v,lo]) }
                indices.append(ring[i+1])
                uv.append([pole[i+1] ? (u+v)/2 : v,hi])
                if !pole[i+1] { indices.append(previous[i+1]); uv.append([u,hi]) }
                if degrees < 0 {
                    indices[start...].reverse()
                    uv[start...].reverse()
                }
                sizes.append(UInt32(indices.count-start))
            }
            previous = ring
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: sizes,
            faceVertexIndices: indices, cornerUVs: uv).get().mesh
    }
}

public extension MeshEditOperation {
    static func spinProfile(snapshot: DocumentSnapshot, selection: SelectionState, axis: Axis3D,
                            degrees: Double, steps: Int) throws -> DocumentCommand {
        guard selection.mode == .edit, selection.domain == .edge, selection.selectedObjectIDs.count == 1,
              let id = selection.activeObjectID, selection.selectedObjectIDs.first == id,
              let source = snapshot.objects[id], let data = source.kind.meshData,
              let mesh = snapshot.meshes[data.meshID], !snapshot.effectiveLocked(objectID: id),
              snapshot.effectiveViewportVisible(objectID: id), !selection.components(for: id).edges.isEmpty else {
            throw PolyCoreError.invalidOperation("Select a chain of edges on one editable mesh.")
        }
        let spun = try mesh.spinProfile(edgeIDs: Array(selection.components(for: id).edges),
                                       axis: axis, degrees: degrees, steps: steps)
        let name = source.name + " Spin"
        let result = SceneObject(name: name, collectionID: source.collectionID, parentID: source.parentID,
            childOrder: snapshot.objectOrder.count, transform: source.transform,
            kind: .mesh(.init(meshID: spun.meshID, materialSlots: data.materialSlots)))
        return .batch(commands: [.addObject(object: result, mesh: spun, meshName: name),
                                 .selectObjects(ids: [result.id])], label: "Spin Profile")
    }
}
