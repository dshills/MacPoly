import Foundation
import simd

extension DocumentSnapshot {
    /// Skin and hair that a piece of clothing left out come back when it is gone, whoever took it away. What other pieces still cover stays out of sight.
    mutating func bringBackSkin(since before: DocumentSnapshot) {
        // The same goes for the bloomers of a skirt, also when only they are taken off.
        func bloomers(_ scene: DocumentSnapshot, _ id: ObjectID) -> Bool { scene.objects[id]?.ruffle != nil && scene.objects[id]?.kind.meshData?.hasBloomers == true }
        for rig in Set(before.objects.keys.filter { bloomers(before, $0) && !bloomers(self, $0) }.compactMap { before.objects[$0]?.kind.meshData?.skinBinding?.skeletonID }) {
            guard let wearer = before.wearer(following: rig), objects[wearer] != nil, !ruffles(on: wearer).contains(where: { bloomers(self, $0) }) else { continue }
            showSkin(of: wearer, except: [], under: MeshObjectData.bloomersTitle)
        }
        guard before.objects.count > 0, before.objects.contains(where: { $1.garment != nil && objects[$0]?.garment == nil }) else { return }
        let lost = before.objects.values.filter { $0.garment != nil && objects[$0.id]?.garment == nil }
        for rigID in Set(lost.compactMap { $0.kind.meshData?.skinBinding?.skeletonID }) {
            guard let wearer = before.wearer(following: rigID), let data = objects[wearer]?.kind.meshData else { continue }
            let left = garments(on: wearer), kinds = Set(left.compactMap { objects[$0]?.garment?.kind })
            // Clothes that were changed in the same step have seen to it already.
            if !data.coveredPoints.isEmpty { showSkin(of: wearer, except: left.isEmpty ? [] : stillCovered(on: wearer, by: left)) }
            guard !kinds.contains(.hat), lost.contains(where: { $0.garment?.kind == .hat && $0.kind.meshData?.skinBinding?.skeletonID == rigID }) else { continue }
            for hair in hair(on: wearer) { showSkin(of: hair, except: []) }
        }
    }

    /// The hidden points of a figure that these pieces cover. A face at an edge stays hidden only if the clothes have had skin of their own for it.
    private func stillCovered(on wearer: ObjectID, by pieces: [ObjectID]) -> Set<UInt64> {
        guard let data = objects[wearer]?.kind.meshData, let mesh = meshes[data.meshID], let binding = data.skinBinding, let rig = skeletons[binding.skeletonID],
              let body = try? FittingBody(mesh, binding: binding, rig: rig, world: matrix(of: wearer, asSeenBy: rig)) else { return [] }
        let old = data.coveredPoints, cover = CoveredBody(body, slots: mesh.faces.map(\.materialSlot), pieces: pieces.compactMap { objects[$0]?.garment })
        var points = cover.points.intersection(old)
        // Large faces are cut at the edges of clothes. One that is at an edge only now was never cut, so it comes back whole.
        // Hide Part leaves out a face once half of its corners are covered.
        for face in cover.skin.isEmpty ? [] : body.faces.map({ $0.map { body.ids[$0] } }) where face.allSatisfy(old.contains) && !face.allSatisfy(cover.points.contains) && 2 * face.count(where: points.contains) >= face.count {
            points.subtract(face)
        }
        return points
    }

    /// Leaves out only these points from now on, and nothing when there are none.
    private mutating func showSkin(of id: ObjectID, except points: Set<UInt64>, under title: String = MeshObjectData.coveredTitle) {
        guard var data = objects[id]?.kind.meshData, let modifier = data.coveredBy(title), case .group(let group)? = modifier.reach?.source, points != data.coveredPoints(under: title) else { return }
        if points.isEmpty {
            data.modifiers.removeAll { $0.id == modifier.id }
            data.vertexGroups.removeAll { $0.id == group }
        } else if let at = data.vertexGroups.firstIndex(where: { $0.id == group }) {
            data.vertexGroups[at].weights = VertexWeights(Dictionary(uniqueKeysWithValues: points.map { ($0, Float(1)) }))
        }
        objects[id]?.kind = .mesh(data)
    }
}
