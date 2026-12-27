import Foundation
import simd

public extension DocumentSnapshot {
    /// Fit upper and lower teeth to a detailed figure in its rest pose.
    /// They share the body's mesh and jaw key, including its sliders, animation and export.
    func studioDentitionCommand(for bodyID: ObjectID) throws -> DocumentCommand {
        guard let body = objects[bodyID], let data = body.kind.meshData, let mesh = meshes[data.meshID],
              var binding = data.skinBinding, let rig = skeletons[binding.skeletonID],
              let head = rig.joints.firstIndex(where: { $0.name == "Head" }), let bone = UInt16(exactly: head),
              let jaw = data.shapeKeys.firstIndex(where: { $0.name == FaceExpression.jawOpen.rawValue }),
              data.shapeKeys[jaw].area == nil, data.materialSlots.count >= CharacterBody.Part.natural.count else {
            throw PolyCoreError.invalidOperation("Choose a detailed character with the jawOpen expression enabled.")
        }
        guard objectsUsingMesh(data.meshID).count == 1 else {
            throw PolyCoreError.invalidOperation("Make the character mesh unique before fitting teeth.")
        }
        let finish = " Teeth Enamel"
        guard !data.materialSlots.compactMap({ $0 }).contains(where: { materials[$0]?.name.hasSuffix(finish) == true }) else {
            throw PolyCoreError.invalidOperation("This character already has teeth.")
        }

        // Natural figures with default settings have no saved FigureShape.
        // Both detailed styles use the same lip and mouth slots.
        var keys = data.shapeKeys
        let teeth = try StudioDentition(mesh, jaw: &keys[jaw].vertexDeltas)
        let faces = CharacterBody.facingOut(teeth.faces, teeth.points)
        let crowns = try MeshHandle.buildFromRaw(positions: teeth.points, faceCornerCounts: faces.map { UInt32($0.count) },
                                                  faceVertexIndices: faces.flatMap { $0.map(UInt32.init) }).get().mesh.smoothlyShaded()
        let slot = data.materialSlots.count
        let joined = try mesh.join(secondary: crowns, materialSlotOffset: UInt32(slot)).get()
        let weight = VertexSkinInfluence(jointIndices: [bone, 0, 0, 0])
        for (i, id) in joined.remap.createdVertices.enumerated() {
            binding.vertexWeights[id] = weight
            if let shift = teeth.lower[i] { keys[jaw].vertexDeltas[id] = shift }
        }
        let enamel = MaterialResource(name: body.name + finish, baseColorFactor: [0.80, 0.755, 0.655, 1],
                                      metallicFactor: 0, roughnessFactor: 0.31)
        let label = "Fit Teeth"
        return .batch(commands: [
            .createMaterial(material: enamel),
            .assignMaterial(objectID: bodyID, slotIndex: slot, materialID: enamel.id),
            .replaceMesh(meshID: data.meshID, newMesh: joined.mesh, label: label),
            .bindMeshToSkeleton(objectID: bodyID, binding: binding),
            .setShapeKeys(objectID: bodyID, keys: keys, label: label)
        ], label: label)
    }
}

struct StudioDentition {
    typealias V = SIMD3<Double>
    var points = [V](), faces = [[Int]]()
    var lower = [Int: V]()

    init(_ mesh: MeshHandle, jaw: inout [UInt64: V]) throws {
        let parts = CharacterBody.Part.natural
        var lips = Set<UInt64>(), mouth = Set<UInt64>()
        let corners = mesh.corners
        for face in mesh.faces {
            let slot = Int(face.materialSlot)
            guard parts.indices.contains(slot), parts[slot] == .lips || parts[slot] == .mouth else { continue }
            let ids = corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map(\.vertexID)
            if parts[slot] == .lips { lips.formUnion(ids) } else { mouth.formUnion(ids) }
        }
        var points = [UInt64: SIMD3<Double>]()
        for vertex in mesh.vertices where mouth.contains(vertex.id) || lips.contains(vertex.id) {
            points[vertex.id] = SIMD3(pgVec3d: vertex.position)
        }
        try self.init(points, lips: lips, mouth: mouth, jaw: &jaw)
    }

    /// Match the order of mesh.join and apply only the change in generated fit.
    /// The existing skin, manual offsets, key identities and painted enamel stay intact.
    static func refit(_ mesh: MeshHandle, slot: UInt32, before: MeshHandle, after: MeshHandle,
                      oldJaw: inout [UInt64: V], newJaw: inout [UInt64: V], moves: inout [UInt64: V]) throws {
        let old = try Self(before, jaw: &oldJaw), new = try Self(after, jaw: &newJaw)
        var ids = Set<UInt64>()
        let corners = mesh.corners
        for face in mesh.faces where face.materialSlot == slot {
            for index in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                ids.insert(corners[index].vertexID)
            }
        }
        let ordered = mesh.vertices.lazy.map(\.id).filter(ids.contains)
        guard ids.count == old.points.count, old.points.count == new.points.count else {
            throw PolyCoreError.invalidOperation("The teeth have been remodeled. Refit them in Character Studio before reshaping the face.")
        }
        for (index, id) in ordered.enumerated() {
            moves[id] = new.points[index] - old.points[index]
            oldJaw[id] = old.lower[index]
            newJaw[id] = new.lower[index]
        }
    }

    init(_ face: [UInt64: V], lips: Set<UInt64>, mouth: Set<UInt64>, jaw: inout [UInt64: V]) throws {
        // The ring common to lips and mouth bounds the pocket, excluding the
        // separate ink stroke on an anime face. The figure faces local +Z.
        let rim = lips.intersection(mouth), ring = rim.compactMap { face[$0] }
        let missing = PolyCoreError.invalidOperation("The character needs a detailed mouth with moving lips.")
        guard ring.count >= 12, let left = ring.map(\.x).min(), let right = ring.map(\.x).max(),
              let front = ring.map(\.z).max(), let back = mouth.compactMap({ face[$0]?.z }).min(), front > back else { throw missing }
        let x = (left + right) / 2, half = (right - left) / 2
        let middle = rim.filter { abs((face[$0]?.x ?? left) - x) < half * 0.05 }
        guard let bottom = middle.min(by: { (jaw[$0]?.y ?? 0) < (jaw[$1]?.y ?? 0) }),
              let anchor = face[bottom], let shift = jaw[bottom], shift.y < 0,
              let top = middle.compactMap({ face[$0]?.y }).max(), top > anchor.y else { throw missing }
        let drop = -shift.y, line = (top + anchor.y) / 2
        let center = V(x, line, back - 0.09 * drop)
        var drawn = false
        for (id, p) in face where !lips.contains(id) {
            if p.z > front + 0.1 * drop {
                // Keep the dark line on the upper lip instead of stretching
                // the ribbon across the opening. Only its ends turn down.
                drawn = true
                let side = min(1, abs(p.x - x) / (1.16 * half))
                jaw[id] = V(-0.05 * (p.x - x), shift.y, shift.z) * (0.5 * pow(side, 3.5))
            } else {
                // At rest the original pocket hides even the incisal edges.
                // Deepen its interior as the lips part, keeping the lip rim intact.
                jaw[id, default: .zero].z -= 1.10 * drop
            }
        }
        if drawn {
            // Thin drawn lips can put the upper seam inside drawnJaw's soft
            // transition. Keep that seam up while the lower lip drops away.
            for id in lips {
                guard let p = face[id], let d = jaw[id], d.y < 0, -d.y < 0.6 * drop else { continue }
                let side = min(1, abs(p.x - x) / half)
                let limit = drop * (0.08 + 0.52 * pow(side, 3.5))
                if -d.y > limit { jaw[id] = d * (limit / -d.y) }
            }
        }

        let radius = 1.23 * half
        // Two incisors, canine, two premolars and two molars per quadrant.
        let stations = [0.0, 0.35, 0.63, 0.92, 1.21, 1.51, 1.87, 2.22]
        for upper in [true, false] {
            let start = points.count
            for sign in [-1.0, 1.0] {
                for i in 0..<(stations.count - 1) {
                    let a = stations[i], b = stations[i + 1]
                    crown(i, upper: upper, sign: sign, center: center, radius: radius, drop: drop,
                          along: (a + b) / 2, width: b - a)
                }
            }
            if !upper {
                // Match the rigid part of FaceExpressions.jaw / drawnJaw at the
                // measured lower lip. Skin softens at the corners, enamel doesn't.
                let turn = simd_quatd(angle: (drawn ? 9.0 : 11.5) * .pi / 180, axis: [1, 0, 0])
                for i in start..<points.count {
                    let arm = points[i] - anchor
                    lower[i] = shift + turn.act(arm) - arm
                }
            }
        }
    }

    /// Rounded sections from the biting edge to the narrower neck. The arch
    /// turns through a quadrant and continues straight back at the molars.
    private mutating func crown(_ tooth: Int, upper: Bool, sign: Double, center: V, radius: Double,
                                drop: Double, along: Double, width: Double) {
        let direction = upper ? 1.0 : -1.0, outer = upper ? 1.0 : 0.81
        let thickness = tooth < 2 ? 0.15 : tooth == 2 ? 0.18 : tooth < 5 ? 0.23 : 0.29
        // Upper incisors overlap the inset lower row. The broader chewing
        // surfaces farther back meet with a little clearance.
        let bite = [-0.23, -0.18, -0.20, -0.07, -0.04, -0.025, -0.025][tooth]
        let edge = upper ? bite : tooth < 3 ? 0.04 : bite - 0.02
        let height = (upper ? 0.60 : 0.46) * (tooth < 3 ? 1 : 0.80)
        let profile = [(0.0, 0.79, tooth < 3 ? 0.38 : 0.68), (0.05, 0.94, 0.76),
                       (0.22, 1.0, 0.94), (0.55, 0.97, 1.0), (0.88, 0.84, 0.85), (1.0, 0.65, 0.61)]
        let count = 12
        var last = [Int]()
        for (level, wide, deep) in profile {
            var ring = [Int]()
            for k in 0..<count {
                let angle = 2 * Double.pi * Double(k) / Double(count)
                let a = cos(angle), b = sin(angle), scale = pow(pow(a, 4) + pow(b, 4), -0.25)
                let across = a * scale, t = along + width * 0.48 * wide * across
                let r = outer - thickness * 0.5 * (1 - deep * b * scale)
                let bend = min(t, .pi / 2)
                let cusp = (tooth == 2 ? 0.105 : 0.022) * abs(across) * (1 - level)
                let y = edge + direction * (height * level + cusp)
                ring.append(points.count)
                points.append(center + V(sign * radius * r * sin(bend), drop * y, radius * (r * cos(bend) - 1 - (t - bend))))
            }
            if last.isEmpty {
                // A small hollow between the cusps on the chewing surface.
                let tip = points.count
                var middle = ring.reduce(V.zero) { $0 + points[$1] } / Double(count)
                middle.y = center.y + drop * (edge + (tooth < 3 ? 0 : 0.05 * direction))
                points.append(middle)
                for k in ring.indices { faces.append([tip, ring[k], ring[(k + 1) % count]]) }
            }
            else {
                for k in ring.indices {
                    let n = (k + 1) % count
                    faces.append([last[k], last[n], ring[n], ring[k]])
                }
            }
            last = ring
        }
        faces.append(last)
    }
}
