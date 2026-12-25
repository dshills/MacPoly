import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Turns the physics of a scene into what the canvas shows, in the pose of the evaluated frame.
/// Outlines are kept between frames. Those of large meshes are made in the background, and the last ones stay until then.
@MainActor
public final class PhysicsOverlayBuilder {
    /// Called when an outline that was made in the background is ready.
    public var onReady: (() -> Void)?

    private struct Key: Hashable {
        var shape: ObjectPhysics.Shape
        var isObstacle: Bool
        var meshes: [String]
        /// In steps far below what can be seen, so that rounding in the pose of a moving object does not start over.
        var scale: [Double] = []
        var authored: [CollisionShape] = []
        var places: [Double] = []
    }
    private struct Entry {
        var key: Key
        var lines: PhysicsOverlayState.Lines
        var followsObjectScale: Bool
    }
    private var entries: [ObjectID: Entry] = [:]
    private var running: [ObjectID: Task<Void, Never>] = [:]
    private var matching: [ObjectID: (mesh: MeshHandle, digest: String, matches: Bool)] = [:]

    /// Meshes up to this size are outlined at once.
    static let immediateVertices = 4_000
    /// With more joints than this, the ones that hold nothing selected shrink to a dot.
    static let detailedJoints = 150

    public init() {}

    /// Nil when there is nothing to show, which costs one look at the selection.
    public func overlay(of snapshot: DocumentSnapshot, packet: RenderPacket, selection: SelectionState, selectedJoint: UUID? = nil,
                        holdsEnd: Bool = false, changedJoint: PhysicsJoint? = nil, view: PhysicsView, style: PhysicsOverlayStyle) -> PhysicsOverlayState? {
        guard selection.mode != .sculpt else { return nil }
        let isObjectMode = selection.mode == .object
        let taking = selection.selectedObjectIDs.filter {
            snapshot.objects[$0].map { Self.physics(of: $0) != nil } == true && snapshot.effectiveViewportVisible(objectID: $0)
        }
        let hasJoints = isObjectMode && snapshot.physics?.joints.isEmpty == false
        if !entries.isEmpty { entries = entries.filter { taking.contains($0.key) } }
        if !matching.isEmpty { matching = matching.filter { taking.contains($0.key) } }
        guard hasJoints || !taking.isEmpty else { return nil }

        var state = PhysicsOverlayState(), meshes = [ObjectID: EvaluatedRenderMesh]()
        if !taking.isEmpty {
            let authored = taking.flatMap { snapshot.objects[$0]?.gameAsset?.collisions.compactMap(\.geometry.sourceObjectID) ?? [] }
            let wanted = Set(taking + authored)
            for instance in packet.instances where wanted.contains(instance.objectID) { meshes[instance.objectID] = packet.meshes[instance.contentKey] }
        }
        for id in taking {
            guard let object = snapshot.objects[id], let physics = Self.physics(of: object), let world = packet.worldMatrices[id] else { continue }
            if physics.isDeformable {
                state.addPins(pinnedPoints(of: object, physics.fabric, world: world, snapshot: snapshot, packet: packet, mesh: meshes[id]), view: view, style: style)
            } else if isObjectMode, let outline = outline(of: object, physics, world: world, snapshot: snapshot, meshes: meshes),
                      !outline.lines.isEmpty, let place = PhysicsPlacement(world) {
                var color = physics.kind == .obstacle ? style.obstacle : style.body
                let isSurface = physics.shape == .mesh || (physics.shape == .automatic && physics.kind == .obstacle)
                // Many lines side by side are kept fine, so that the object still shows between them.
                let isDense = outline.lines.points.count > 2 * 120
                if isSurface { color.w *= 0.55 } else if isDense { color.w *= 0.75 }
                state.shapes.append(.init(lines: outline.lines, place: outline.followsObjectScale ? world : place.matrix, color: color,
                                          width: isSurface || isDense ? 1.2 : 1.8))
            }
        }
        if hasJoints {
            for symbol in symbols(of: snapshot, packet: packet, selection: selection, selectedJoint: selectedJoint, holdsEnd: holdsEnd,
                                  changedJoint: changedJoint, view: view, style: style) { state.add(symbol) }
        }
        return state.isEmpty ? nil : state
    }

    /// Collision for game engines shows the same way on objects without physics of their own.
    private static func physics(of object: SceneObject) -> ObjectPhysics? {
        if let physics = object.physics, physics.isEnabled { return physics }
        return object.gameAsset?.collisions.isEmpty == false ? ObjectPhysics(kind: .obstacle, shape: .gameAsset) : nil
    }

    // MARK: - Joints

    /// In drawing order: the selected joint comes last and covers the others.
    public func symbols(of snapshot: DocumentSnapshot, packet: RenderPacket, selection: SelectionState, selectedJoint: UUID? = nil,
                        holdsEnd: Bool = false, changedJoint: PhysicsJoint? = nil, view: PhysicsView, style: PhysicsOverlayStyle) -> [PhysicsJointSymbol] {
        guard selection.mode == .object, let joints = snapshot.physics?.joints, !joints.isEmpty else { return [] }
        let held = Set(joints.flatMap { [$0.first, $0.second].compactMap { $0 } }), chosen = Set(selection.selectedObjectIDs)
        var middles = [ObjectID: SIMD3<Double>]()
        for instance in packet.instances where held.contains(instance.objectID) {
            guard let world = packet.worldMatrices[instance.objectID], let mesh = packet.meshes[instance.contentKey],
                  snapshot.effectiveViewportVisible(objectID: instance.objectID) else { continue }
            middles[instance.objectID] = world.transformPoint(mesh.localBounds.center)
        }
        var layers: [[PhysicsJointSymbol]] = [[], [], []]
        for saved in joints {
            let joint = changedJoint?.id == saved.id ? changedJoint ?? saved : saved
            guard snapshot.effectiveViewportVisible(objectID: joint.first), let world = packet.worldMatrices[joint.first],
                  let pose = joint.pose(on: world) else { continue }
            let emphasis: PhysicsJointSymbol.Emphasis = joint.id == selectedJoint ? .selected
                : chosen.contains(joint.first) || joint.second.map(chosen.contains) == true ? .related : .faint
            if emphasis == .faint {
                // Off the canvas with room to spare. Joints of the selection may still reach into it.
                guard let place = view.screen(pose.position), place.x > -200, place.y > -200,
                      place.x < view.size.x + 200, place.y < view.size.y + 200 else { continue }
            }
            let symbol = emphasis == .faint && joints.count > Self.detailedJoints
                ? PhysicsJointSymbol(dotFor: joint, position: pose.position, rotation: pose.rotation, view: view, style: style)
                : PhysicsJointSymbol(joint, position: pose.position, rotation: pose.rotation,
                                     end: Self.secondEnd(of: joint, snapshot: snapshot, packet: packet, centre: joint.second.flatMap { middles[$0] }),
                                     holdsEnd: holdsEnd && emphasis == .selected, first: middles[joint.first],
                                     second: joint.second.flatMap { middles[$0] }, emphasis: emphasis, view: view, style: style)
            layers[emphasis == .faint ? 0 : emphasis == .related ? 1 : 2].append(symbol)
        }
        return layers.flatMap { $0 }
    }

    /// Where the second end of a spring or distance joint is now.
    public static func secondEnd(of joint: PhysicsJoint, snapshot: DocumentSnapshot, packet: RenderPacket) -> SIMD3<Double>? {
        let mesh = joint.second.flatMap { id in packet.instances.first { $0.objectID == id } }.flatMap { packet.meshes[$0.contentKey] }
        let world = joint.second.flatMap { packet.worldMatrices[$0] }
        return secondEnd(of: joint, snapshot: snapshot, packet: packet, centre: mesh.flatMap { world?.transformPoint($0.localBounds.center) })
    }

    private static func secondEnd(of joint: PhysicsJoint, snapshot: DocumentSnapshot, packet: RenderPacket, centre: SIMD3<Double>?) -> SIMD3<Double>? {
        guard joint.hasTwoEnds else { return nil }
        return joint.secondEnd(on: joint.second.flatMap { packet.worldMatrices[$0] }, centre: centre,
                               start: joint.second == nil ? snapshot.worldMatrix(objectID: joint.first).transformPoint(joint.position) : nil)
    }

    // MARK: - Shapes

    private func outline(of object: SceneObject, _ physics: ObjectPhysics, world: simd_double4x4, snapshot: DocumentSnapshot,
                         meshes: [ObjectID: EvaluatedRenderMesh]) -> Entry? {
        guard let mesh = meshes[object.id], let place = PhysicsPlacement(world) else { return nil }
        var key = Key(shape: physics.shape, isObstacle: physics.kind == .obstacle, meshes: [mesh.contentKey])
        var scale = matrix_identity_double3x3
        if [.sphere, .capsule, .cylinder].contains(physics.shape) {
            scale = place.scale
            let entries = (0..<9).map { scale[$0 / 3][$0 % 3] }
            let step = exp2(log2(max(entries.map(abs).max() ?? 1, 1e-100)).rounded(.down) - 17)
            key.scale = entries.map { ($0 / step).rounded() * step }
        }
        var others: [ObjectID: (mesh: MeshHandle, place: simd_double4x4)] = [:]
        if physics.shape == .gameAsset {
            key.authored = object.gameAsset?.collisions ?? []
            let rest = snapshot.worldMatrix(objectID: object.id).inverse
            for id in Set(key.authored.compactMap(\.geometry.sourceObjectID)).sorted() {
                guard let data = snapshot.objects[id]?.kind.meshData else { continue }
                // Modelled in place around the owner, so where the two rest is what counts.
                let known = meshes[id], relative = rest * snapshot.worldMatrix(objectID: id)
                guard relative.isFinite, let handle = known?.meshHandle ?? snapshot.meshes[data.meshID] else { continue }
                others[id] = (handle, relative)
                key.meshes.append(known?.contentKey ?? handle.contentHashHex)
                key.places += (0..<16).map { relative[$0 / 4][$0 % 4] }
            }
        }
        if let old = entries[object.id], old.key == key { return old }

        let shape = physics.shape, isObstacle = key.isObstacle, authored = key.authored, handle = mesh.meshHandle, sources = others, turned = scale
        let make: @Sendable () -> (lines: PhysicsOverlayState.Lines, followsObjectScale: Bool) = {
            let outline = try? PhysicsOutline.make(shape, isObstacle: isObstacle, mesh: handle, gameAsset: authored, scale: turned) { id in
                sources[id].flatMap { try? $0.mesh.applyTransform($0.place).get().mesh }
            }
            return (.init(outline?.segments ?? []), outline?.followsObjectScale ?? true)
        }
        if ([handle] + others.values.map(\.mesh)).allSatisfy({ $0.vertexCount <= Self.immediateVertices }) {
            let made = make(), entry = Entry(key: key, lines: made.lines, followsObjectScale: made.followsObjectScale)
            entries[object.id] = entry
            return entry
        }
        if running[object.id] == nil {
            let id = object.id, wanted = key
            running[id] = Task { [weak self] in
                let made = await Task.detached(priority: .userInitiated) { make() }.value
                guard let self else { return }
                running[id] = nil
                entries[id] = Entry(key: wanted, lines: made.lines, followsObjectScale: made.followsObjectScale)
                onReady?()
            }
        }
        return entries[object.id]
    }

    // MARK: - Pins

    /// Where the pinned points are now, in the world.
    private func pinnedPoints(of object: SceneObject, _ fabric: PhysicsFabric, world: simd_double4x4, snapshot: DocumentSnapshot,
                              packet: RenderPacket, mesh: EvaluatedRenderMesh?) -> [SIMD3<Double>] {
        guard !fabric.pinnedVertexIDs.isEmpty, let data = object.kind.meshData, let base = snapshot.meshes[data.meshID] else { return [] }
        func points(_ mesh: MeshHandle) -> [SIMD3<Double>] {
            fabric.pinnedVertexIDs.compactMap { id in mesh.findVertex(id: id).map { world.transformPoint(SIMD3(pgVec3d: $0.position)) } }
        }
        // Modifiers that keep the points, solved motion and shape keys are all in the evaluated mesh.
        if let mesh, mesh.vertexCount == base.vertexCount {
            let now = points(mesh.meshHandle)
            if !now.isEmpty { return now }
        }
        if let motion = snapshot.meshMotion(for: object.id, clipID: packet.clipID), follows(motion, base, object.id) {
            let now = motion.positions(at: TimeClock.ticksToSeconds(packet.evaluatedTick) * motion.fps)
            return withExtendedLifetime(base) {
                let wanted = Set(fabric.pinnedVertexIDs)
                return zip(base.vertices, now).filter { wanted.contains($0.0.id) }.map { world.transformPoint($0.1) }
            }
        }
        return points(base)
    }

    private func follows(_ motion: MeshMotion, _ mesh: MeshHandle, _ id: ObjectID) -> Bool {
        if let known = matching[id], known.mesh === mesh, known.digest == motion.digest { return known.matches }
        let matches = motion.matches(mesh)
        matching[id] = (mesh, motion.digest, matches)
        return matches
    }
}
