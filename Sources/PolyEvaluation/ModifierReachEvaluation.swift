import Foundation
import PolyCore
import simd

/// The areas that a stack works on, before any modifier ran.
public struct ModifierReachScene: Sendable {
    public var weights: [ModifierReach.Source: VertexWeights]
    /// The mesh that the weights belong to. A geometry graph can hand the stack another one.
    public var mesh: MeshHandle

    /// Nil when no enabled modifier is limited. An area that no longer exists is left out, and its modifier says so.
    static func make(data: MeshObjectData, mesh: MeshHandle, skeleton: SkeletonResource?) -> ModifierReachScene? {
        let sources = Set(data.modifiers.lazy.filter(\.enabled).compactMap(\.reach?.source).filter { !$0.isMeasured })
        guard !sources.isEmpty else { return nil }
        var weights = [ModifierReach.Source: VertexWeights]()
        for source in sources { weights[source] = data.weights(for: source, mesh: mesh, skeleton: skeleton) }
        return ModifierReachScene(weights: weights, mesh: mesh)
    }
}

/// Weights in the vertex order of the mesh between two stages.
struct ReachFields: Sendable {
    var values: [ModifierReach.Source: [Float]] = [:]

    init() {}

    init(_ scene: ModifierReachScene?, sources: Set<ModifierReach.Source>, on mesh: MeshHandle) throws {
        guard let scene else { return }
        let wanted = sources.filter { scene.weights[$0] != nil }
        let list = wanted.map { scene.weights[$0]! }
        let carried = mesh === scene.mesh ? list : try VertexWeights.carry(list, from: scene.mesh, to: mesh)
        for (source, weights) in zip(wanted, carried) { values[source] = weights.dense(on: mesh) }
    }

    func weights(_ reach: ModifierReach) -> [Float]? {
        guard let field = values[reach.source] else { return nil }
        return reach.inverted ? field.map { 1 - $0 } : field
    }

    /// The areas after one finished stage. `again` runs the same stage on another copy of its input.
    func following(_ kind: ModifierKind, from old: MeshHandle, to new: MeshHandle, keeping sources: Set<ModifierReach.Source>,
                         again: (MeshHandle) -> MeshHandle?) throws -> ReachFields {
        var next = ReachFields()
        next.values = values.filter { sources.contains($0.key) }
        guard !next.values.isEmpty, old !== new, kind.reachStyle != .blend else { return next }
        for (source, field) in next.values {
            if kind.carriesMask, let marked = old.withMask(field), let result = again(marked), result.vertexCount == new.vertexCount {
                defer { withExtendedLifetime(result) {} }
                next.values[source] = result.vertices.map { min(1, max(0, $0.mask)) }
            } else {
                let weights = VertexWeights(Dictionary(uniqueKeysWithValues: zip(old.vertices.lazy.map(\.id), field)))
                next.values[source] = try weights.carried(from: old, to: new).dense(on: new)
            }
        }
        return next
    }
}

extension ModifierSpec {
    /// Whether the modifier takes part in a picture of this kind.
    func isShown(quality: EvaluationQuality, editing: Bool) -> Bool {
        guard enabled, let hidden = hiddenIn else { return enabled }
        if quality == .full { return !hidden.contains(.finalRender) }
        return !hidden.contains(.canvas) && !(editing && hidden.contains(.editMode))
    }
}

extension MeshObjectData {
    /// The stack for one kind of picture. Modifiers left out of it count as switched off.
    func shown(quality: EvaluationQuality, editing: Bool) -> MeshObjectData {
        guard modifiers.contains(where: { $0.hiddenIn != nil }) else { return self }
        var data = self
        for i in modifiers.indices { data.modifiers[i].enabled = modifiers[i].isShown(quality: quality, editing: editing) }
        return data
    }
}

extension DocumentSnapshot {
    /// The scene with the modifiers that belong in one kind of picture.
    func showingModifiers(quality: EvaluationQuality, selection: SelectionState) -> DocumentSnapshot {
        let hosts = objects.values.filter { $0.kind.meshData?.modifiers.contains { $0.hiddenIn != nil } == true }
        guard !hosts.isEmpty else { return self }
        var result = self
        for host in hosts {
            guard let data = host.kind.meshData else { continue }
            let editing = selection.mode == .edit && (selection.activeObjectID == host.id || selection.selectedObjectIDs.contains(host.id))
            result.objects[host.id]?.kind = .mesh(data.shown(quality: quality, editing: editing))
        }
        return result
    }
}
