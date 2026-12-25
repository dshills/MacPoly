import Foundation
import simd

extension DocumentSnapshot {
    /// Skin and hair that a piece of clothing left out come back when it is gone, whoever took it away. What other pieces still cover stays out of sight.
    mutating func bringBackSkin(since before: DocumentSnapshot) {
        // The same goes for the bloomers of a skirt, also when only they are taken off.
        func bloomers(_ scene: DocumentSnapshot, _ id: ObjectID) -> Bool { scene.objects[id]?.ruffle != nil && scene.objects[id]?.kind.meshData?.hasBloomers == true }
        for rig in Set(before.objects.keys.filter { bloomers(before, $0) && !bloomers(self, $0) }.compactMap { before.objects[$0]?.kind.meshData?.skinBinding?.skeletonID }) {
            guard let wearer = before.wearer(following: rig), objects[wearer] != nil, !ruffles(on: wearer).contains(where: { bloomers(self, $0) }) else { continue }
            showSkin(of: wearer, except: [:], under: MeshObjectData.bloomersTitle)
        }
        guard before.objects.count > 0, before.objects.contains(where: { $1.garment != nil && objects[$0]?.garment == nil }) else { return }
        let lost = before.objects.values.filter { $0.garment != nil && objects[$0.id]?.garment == nil }
        for rigID in Set(lost.compactMap { $0.kind.meshData?.skinBinding?.skeletonID }) {
            guard let wearer = before.wearer(following: rigID), let data = objects[wearer]?.kind.meshData else { continue }
            let left = garments(on: wearer), kinds = Set(left.compactMap { objects[$0]?.garment?.kind })
            // Clothes that were changed in the same step have seen to it already.
            if !data.coveredPoints.isEmpty { showSkin(of: wearer, except: left.isEmpty ? [:] : stillCovered(on: wearer, by: left)) }
            guard !kinds.contains(.hat), lost.contains(where: { $0.garment?.kind == .hat && $0.kind.meshData?.skinBinding?.skeletonID == rigID }) else { continue }
            for hair in hair(on: wearer) { showSkin(of: hair, except: [:]) }
        }
    }

    /// The hidden points of a figure that these pieces cover, by how much each counts. A face at an edge stays hidden only if the clothes have had skin of their own for it.
    private func stillCovered(on wearer: ObjectID, by pieces: [ObjectID]) -> [UInt64: Float] {
        guard let data = objects[wearer]?.kind.meshData, let mesh = meshes[data.meshID], let binding = data.skinBinding, let rig = skeletons[binding.skeletonID],
              let body = try? FittingBody(mesh, binding: binding, rig: rig, world: matrix(of: wearer, asSeenBy: rig)) else { return [:] }
        let old = data.covered, cover = CoveredBody(body, slots: mesh.faces.map(\.materialSlot), pieces: pieces.compactMap { objects[$0]?.garment })
        let points = body.whole(cover.points), rim = body.whole(cover.rim)
        var left = old.compactMapValues { $0 > 0 ? $0 : nil }.filter { points.contains($0.key) || rim.contains($0.key) }
        for id in left.keys where !points.contains(id) { left[id] = min(left[id]!, CoveredBody.rimWeight) }
        // Large faces are cut at the edges of clothes. One that is at an edge only now was never cut, so it comes back whole.
        // Hide Part leaves out a face once its corners reach one half on average.
        for face in cover.skin.isEmpty ? [] : body.skin.map({ $0.map { body.ids[$0] } }) where face.allSatisfy({ old[$0] ?? 0 >= 0.5 }) && !face.allSatisfy(cover.points.contains)
            && face.reduce(Float(0), { $0 + (left[$1] ?? 0) }) >= 0.5 * Float(face.count) {
            for id in body.whole(Set(face)) { left[id] = nil }
        }
        return left.values.contains { $0 >= 0.5 } ? left : [:]
    }

    /// Leaves out only these points from now on, and nothing when there are none.
    private mutating func showSkin(of id: ObjectID, except points: [UInt64: Float], under title: String = MeshObjectData.coveredTitle) {
        guard var data = objects[id]?.kind.meshData, let modifier = data.coveredBy(title), case .group(let group)? = modifier.reach?.source, points != data.covered(under: title) else { return }
        if points.isEmpty {
            data.modifiers.removeAll { $0.id == modifier.id }
            data.vertexGroups.removeAll { $0.id == group }
        } else if let at = data.vertexGroups.firstIndex(where: { $0.id == group }) {
            data.vertexGroups[at].weights = VertexWeights(points)
        }
        objects[id]?.kind = .mesh(data)
    }
}
