import Foundation
import simd

public extension HairSwing {
    /// Which braid or lock of a hairstyle a chain of bones belongs to.
    struct ChainPlace: Sendable, Hashable {
        public var layer: HairLayer.ID
        public var guide: Int
        public var isFlipped: Bool
    }

    /// The bones that a game version of a braid or lock still has, by their numbers from the root to the tip.
    struct KeptBones: Sendable, Hashable {
        public var line: [Int]
        public var ends: Set<Int>

        /// The same for a braid or lock with `count` bones. One that got shorter keeps at least one bone if it had any.
        func line(of count: Int) -> [Int] {
            let stays = line.filter { $0 < count }
            return stays.isEmpty && !line.isEmpty ? [count - 1] : stays
        }

        /// The chains that miss some of their bones in an armature, with those that they have.
        static func places(in chains: [Chain], of rig: SkeletonResource) -> [ChainPlace: KeptBones] {
            let known = Set(rig.joints.map(\.id))
            var out: [ChainPlace: KeptBones] = [:]
            for chain in chains where chain.bones.contains(where: { !known.contains($0.id) }) {
                let line = chain.line
                out[ChainPlace(layer: chain.layer, guide: chain.guide, isFlipped: chain.isFlipped)] = KeptBones(
                    line: (0..<line).filter { known.contains(chain.bones[$0].id) }, ends: Set(chain.fans.indices.filter { known.contains(chain.bones[line + $0].id) }))
            }
            return out
        }
    }
}

/// Bones that a change gave to hair that had bones before.
public struct NewHairBones: Sendable, Hashable {
    public var count = 0
    /// Whether someone had taken bones away from it, as for a game. Then new ones are worth a word.
    public var wasLighter = false
    public init(count: Int = 0, wasLighter: Bool = false) { (self.count, self.wasLighter) = (count, wasLighter) }

    /// For the reply of a tool.
    public var note: String? { count > 0 && wasLighter ? "This change made bones of the hair anew. \(count) came that were not there before. Undo it, or reduce them again." : nil }
    /// For the window.
    public var message: String? { count > 0 && wasLighter ? "This change gave the hair \(count) \(count == 1 ? "bone" : "bones") that it did not have before. Undo brings back how it was." : nil }
}

extension DocumentSnapshot {
    /// The weights that hair has now, if a change leaves its form and the names of its layers alone.
    func bindingOfSameForm(_ hair: SceneObject, _ mesh: MeshHandle, _ style: HairStyle, on rig: SkeletonResource) -> MeshSkinBinding? {
        guard let old = hair.hair, let data = hair.kind.meshData, let binding = data.skinBinding, binding.skeletonID == rig.id, meshes[data.meshID]?.contentHashHex == mesh.contentHashHex,
              (old.moving == nil) == (style.moving == nil), old.layers?.map(\.id) == style.layers?.map(\.id), old.layers?.map(\.name) == style.layers?.map(\.name),
              binding.vertexWeights.values.allSatisfy({ pull in (0..<4).allSatisfy { pull.weights[$0] == 0 || Int(pull.jointIndices[$0]) < rig.joints.count } }) else { return nil }
        return binding
    }
}
