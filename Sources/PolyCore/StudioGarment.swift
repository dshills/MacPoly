import Foundation
import simd

public extension DocumentSnapshot {
    /// Fit a pleated skirt in the body's bind pose. Length runs from above the
    /// knee to the lower calf. Drape settles the cut before the rig takes over.
    /// Recutting keeps the skirt's identity, UVs, vertex groups and painted layers.
    func studioGarmentCommand(for bodyID: ObjectID, length: Double, flare: Double, drape: Double,
                              color: SIMD3<Double>) throws -> DocumentCommand {
        guard [length, flare, drape, color.x, color.y, color.z].allSatisfy({ (0...1).contains($0) }) else {
            throw PolyCoreError.invalidOperation("Length, flare, drape and each color component go from 0 to 1.")
        }
        guard let figure = objects[bodyID], let data = figure.kind.meshData, let mesh = meshes[data.meshID],
              let binding = data.skinBinding, let rig = skeletons[binding.skeletonID],
              (rig.carrier?.objectID ?? wearer(following: rig.id)) == bodyID else {
            throw PolyCoreError.invalidOperation("Choose the body of a rigged character to fit a skirt.")
        }
        let old = objectOrder.lazy.compactMap { self.objects[$0] }.first { object in
            guard object.parentID == bodyID, let piece = object.kind.meshData,
                  piece.skinBinding?.skeletonID == rig.id else { return false }
            return StudioSkirt.groups.allSatisfy(piece.vertexGroups.map(\.name).contains)
        }
        let previous = old?.kind.meshData, id = old?.id ?? ObjectID()
        let body = try FittingBody(mesh, binding: binding, rig: rig, world: matrix(of: bodyID, asSeenBy: rig))
        let skirt = try StudioSkirt(body, length: length, flare: flare, drape: drape)
        let cloth: MeshHandle
        if let previous {
            guard meshInstanceCount(meshID: previous.meshID) == 1, let prior = meshes[previous.meshID],
                  skirt.matches(prior) else {
                throw PolyCoreError.invalidOperation("This skirt shares a mesh or its topology changed. Make it independent or remove it before refitting.")
            }
            cloth = try prior.rebuildingWithPositions(skirt.points).get()
        } else {
            cloth = try skirt.mesh()
        }
        let title = old?.name ?? "\(figure.name) Pleated Skirt"
        var commands = [DocumentCommand](), slots = [MaterialID?]()
        let drawn = AnimeFigure.isDrawn(figure, in: self)
        let hues = [color, color * 0.42 + 0.008, color * 0.24 + SIMD3(0.64, 0.49, 0.29)]
        for (i, hue) in hues.enumerated() {
            let tint = SIMD4(hue.x, hue.y, hue.z, 1)
            if let previous, previous.materialSlots.indices.contains(i), let slot = previous.materialSlots[i],
               var known = materials[slot], objectsUsingMaterial(slot) == [id],
               previous.materialSlots.filter({ $0 == slot }).count == 1 {
                if known.baseColorFactor != tint {
                    known.baseColorFactor = tint
                    commands.append(.updateMaterial(material: known))
                }
                slots.append(slot)
            } else {
                let name = [title, "\(title) Binding", "\(title) Piping"][i]
                var material = MaterialResource(name: name, baseColorFactor: tint, metallicFactor: 0, roughnessFactor: i == 2 ? 0.45 : 0.83)
                material.doubleSided = true
                if drawn { material.anime = AnimeLook(.cloth) }
                commands.append(.createMaterial(material: material))
                slots.append(material.id)
                if previous != nil { commands.append(.assignMaterial(objectID: id, slotIndex: i, materialID: material.id)) }
            }
        }
        let ids = cloth.vertices.map(\.id)
        if previous != nil {
            commands.append(.replaceMesh(meshID: cloth.meshID, newMesh: cloth, label: "Refit Skirt"))
        } else {
            let piece = MeshObjectData(meshID: cloth.meshID, materialSlots: slots, vertexGroups: skirt.groups(ids))
            let object = SceneObject(id: id, name: title, collectionID: figure.collectionID, parentID: bodyID,
                                     childOrder: objectOrder.count, kind: .mesh(piece))
            commands.append(.addObject(object: object, mesh: cloth, meshName: title))
        }
        let weights = try skirt.weights(on: body, rig: rig)
        let skin = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: zip(ids, weights)),
                                   useDualQuaternion: binding.useDualQuaternion)
        commands.append(.bindMeshToSkeleton(objectID: id, binding: skin))
        // Include the skirt even in a selection-only export without hierarchy
        // expansion. Keep the body active for the next studio operation.
        commands.append(.selectObjects(ids: [id, bodyID]))
        return .batch(commands: commands, label: previous == nil ? "Fit Pleated Skirt" : "Refit Pleated Skirt")
    }
}

private struct StudioSkirt {
    typealias V = SIMD3<Double>
    static let groups = ["Studio Waistband", "Studio Hem"]
    static let columns = 96   // Eight samples across each of twelve pleats.
    static let band = 3      // Last fixed row.
    let rows: [Double]
    let points: [V]
    let waist: V

    init(_ body: FittingBody, length: Double, flare: Double, drape: Double) throws {
        let hips = (body.legs[0][0] + body.legs[1][0]) * 0.5
        let ankle = (body.legs[0][2] + body.legs[1][2]) * 0.5
        let rise = simd_dot(body.neck - hips, body.up) * 0.265
        let drop = rise + simd_dot(hips - ankle, body.up) * (0.43 + 0.5 * length)
        guard rise > 0, drop > rise else { throw PolyCoreError.invalidOperation("The character needs an upright waist and legs.") }
        let center = hips + body.up * rise
        waist = center
        let form = try Self.form(body, waist: center, rise: rise)
        let band = min(body.height * 0.022 / drop, 0.12)
        rows = [0, band * 0.14, band * 0.86, band] + (1...16).map { band + (0.9 - band) * Double($0) / 16 }
            + [0.915, 0.955, 0.973, 1]
        var cut = [V]()
        for (row, t) in rows.enumerated() {
            let down = drop * t, free = max(0, (down - rise) / (drop - rise))
            let open = pow(free, 1.7) * (0.026 + 0.12 * flare) * (0.72 + 0.28 * length)
            let fold = Self.ease((t - band) / (1 - band)) * (0.013 + 0.013 * flare)
            for k in 0..<Self.columns {
                // A broad, pressed face and a narrower return. The center front
                // sits on a crest. A little bias lets the pleats fan at the hem.
                let angle = 2 * .pi * Double(k) / Double(Self.columns) - .pi
                let phase = 12 * angle + 0.28 * free * sin(3 * angle)
                let crest = 0.6 + 0.5 * cos(phase) - 0.1 * cos(2 * phase)
                let seam = row == 1 || row == 2 ? 0.0014 : 0
                let radius = form.radius(angle, down) + body.height * (open + fold * crest + seam)
                let dip = drop * free * free * (0.012 * cos(3 * angle) - 0.007 * crest)
                cut.append(center + form.direction(angle) * radius + form.way * (down + dip))
            }
        }
        points = try Self.settle(cut, around: form, drop: drop, drape: drape)
    }

    private static func ease(_ x: Double) -> Double {
        let t = max(0, min(1, x))
        return t * t * (3 - 2 * t)
    }

    /// A hanging panel bridges the split between the legs. Carry the widest
    /// cut down each meridian, with room for the thighs to move under it.
    private static func form(_ body: FittingBody, waist: V, rise: Double) throws -> RuffleRing {
        let h = body.height, step = (rise + h * 0.115) / 20
        let depth = body.points.map { simd_dot(waist - $0, body.up) }
        let trunk = body.skin.filter { face in
            face.allSatisfy { body.arm[$0] < 0.3 } && face.contains { depth[$0] >= 0 } && face.contains { depth[$0] <= step * 20 }
        }
        var levels = [[Double]]()
        for i in 0...20 {
            let down = Double(i) * step
            let slice = RuffleRing.outline([(body.points, trunk)], at: waist - body.up * down, way: -body.up,
                                           front: body.forward, side: body.across, within: h * 0.32)
            guard let slice else { throw PolyCoreError.invalidOperation("Could not measure the waist and hips of this character.") }
            let room = h * (0.006 + 0.0045 * ease(down / rise))
            let ring = RuffleRing.soft(slice, 5).map { $0 + room }
            levels.append(levels.last.map { zip($0, ring).map(max) } ?? ring)
        }
        return RuffleRing(center: waist, way: -body.up, front: body.forward, side: body.across, levels: levels, step: step)
    }

    /// Fixed-step position-based cloth. Warp and weft resist stretch, the
    /// diagonals resist shear, and longer springs remember the pressed folds.
    /// Alternating traversal prevents a persistent twist at the back seam.
    private static func settle(_ cut: [V], around form: RuffleRing, drop: Double, drape: Double) throws -> [V] {
        guard drape > 0 else { return cut }
        struct Spring {
            let a, b: Int
            let rest, stiffness: Double
        }
        let first = (band + 1) * columns
        var springs = [Spring]()
        springs.reserveCapacity(8 * (cut.count - first))
        func join(_ a: Int, _ b: Int, _ stiffness: Double) {
            springs.append(Spring(a: a, b: b, rest: simd_distance(cut[a], cut[b]), stiffness: stiffness))
        }
        for i in first..<cut.count {
            let start = i - i % columns, next = start + (i + 1) % columns
            join(i, i - columns, 0.96)
            join(i, next, 0.88)
            join(i, next - columns, 0.34)
            join(next, i - columns, 0.34)
            join(i, i - 2 * columns, 0.25)
            join(i, start + (i + 2) % columns, 0.22 - 0.15 * drape)
            // Carry tension up the panel in larger steps as well. Otherwise
            // the whole weight of the hem stretches the first free row.
            let seam = band * columns + i % columns
            join(i, max(seam, i - 5 * columns), 0.78)
            if i >= first + 5 * columns { join(i, max(seam, i - 10 * columns), 0.58) }
        }
        var points = cut, last = cut
        let gravity = form.way * (0.0007 * drop * drape)
        for step in 0..<18 {
            try Task.checkCancellation()
            for i in first..<points.count {
                let p = points[i]
                points[i] += (p - last[i]) * 0.79 + gravity
                last[i] = p
            }
            for pass in 0..<3 {
                for k in springs.indices {
                    let link = springs[(step + pass).isMultiple(of: 2) ? k : springs.count - 1 - k]
                    let delta = points[link.b] - points[link.a], distance = simd_length(delta)
                    guard distance > 1e-12 else { continue }
                    let pinned = link.b < first
                    let move = delta * ((1 - link.rest / distance) * link.stiffness * (pinned ? 1 : 0.5))
                    points[link.a] += move
                    if !pinned { points[link.b] -= move }
                }
                for i in first..<points.count {
                    let p = points[i] - form.center
                    let x = simd_dot(p, form.side), z = simd_dot(p, form.front)
                    let angle = atan2(x, z), gap = form.radius(angle, simd_dot(p, form.way)) - hypot(x, z)
                    if gap > 0 { points[i] += form.direction(angle) * gap }
                }
            }
        }
        return points
    }

    /// Transfer the skin at the waistband. Below the hips each side follows
    /// its leg, with a continuous blend down the center front and back.
    func weights(on body: FittingBody, rig: SkeletonResource) throws -> [VertexSkinInfluence] {
        let bones = try HumanBones.found(in: rig)
        let joints = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.id, $0) })
        guard let hips = joints[bones.hips], let left = joints[bones.left.thigh], let right = joints[bones.right.thigh],
              let calfL = joints[bones.left.shin], let calfR = joints[bones.right.shin] else {
            throw PolyCoreError.invalidOperation("The skirt needs hip and leg bones.")
        }
        let width = abs(simd_dot(body.legs[0][0] - body.legs[1][0], body.across))
        let thigh = simd_dot(body.legs[0][0] - body.legs[0][1], body.up)
        let hipDepth = simd_dot(waist - body.legs[0][0], body.up)
        let near = body.faces.indices.filter { i in
            body.faces[i].contains { abs(simd_dot(body.points[$0] - waist, body.up)) < body.height * 0.035 && body.arm[$0] < 0.3 }
        }
        let belt = (Self.band + 1) * Self.columns
        var result = [VertexSkinInfluence]()
        for (i, p) in points.enumerated() {
            if i < belt, let skin = body.pull(near: p, among: near) {
                result.append(skin.four)
                continue
            }
            let down = simd_dot(waist - p, body.up), t = (down - hipDepth) / max(1e-9, thigh)
            let side = Self.ease(0.5 + simd_dot(p - waist, body.across) / max(1e-9, width * 1.7))
            let legs = 0.88 * Self.ease((t + 0.15) / 0.6)
            let shin = Self.ease((t - 0.78) / 0.6)
            let pull = Ruffle.influence([(hips, 1 - legs), (left, legs * side * (1 - shin)), (right, legs * (1 - side) * (1 - shin)),
                                         (calfL, legs * side * shin), (calfR, legs * (1 - side) * shin)])
            if i >= belt, down < hipDepth {
                let at = Self.band * Self.columns + i % Self.columns
                let start = simd_dot(waist - points[at], body.up)
                result.append(Garment.mix(result[at], pull, Self.ease((down - start) / max(1e-9, hipDepth - start))).four)
            } else {
                result.append(pull)
            }
        }
        return result
    }

    func groups(_ ids: [UInt64]) -> [VertexGroup] {
        let strips = [ids.prefix((Self.band + 1) * Self.columns), ids.suffix(5 * Self.columns)]
        return zip(Self.groups, strips).map { name, strip in
            VertexGroup(name: name, weights: VertexWeights(Dictionary(uniqueKeysWithValues: strip.map { ($0, Float(1)) })))
        }
    }

    /// The seam is split in UVs only. Keep a regular quad grid so editing one
    /// loop changes the entire hem and a refit can retain the same vertex IDs.
    private var indices: [UInt32] {
        let n = Self.columns
        var result = [UInt32]()
        for i in 0..<(points.count - n) {
            let next = i % n == n - 1 ? i - n + 1 : i + 1
            result += [UInt32(i), UInt32(i + n), UInt32(next + n), UInt32(next)]
        }
        return result
    }

    func matches(_ mesh: MeshHandle) -> Bool {
        guard mesh.vertexCount == points.count, mesh.faceCount == points.count - Self.columns,
              mesh.faces.allSatisfy({ $0.cornerCount == 4 }) else { return false }
        let ids = mesh.vertices.map(\.id)
        return zip(mesh.corners, indices).allSatisfy { $0.vertexID == ids[Int($1)] }
    }

    func mesh() throws -> MeshHandle {
        var marks = [SIMD2<Float>](), slots = [UInt32]()
        for row in 0..<(rows.count - 1) {
            let top = Float(1 - rows[row]), bottom = Float(1 - rows[row + 1])
            let piping = row == Self.band - 1 || row == rows.count - 5 || row == rows.count - 3
            let binding = row < Self.band || row == rows.count - 2
            for k in 0..<Self.columns {
                let left = Float(k) / Float(Self.columns), right = Float(k + 1) / Float(Self.columns)
                marks += [[left, top], [left, bottom], [right, bottom], [right, top]]
                slots.append(piping ? 2 : binding ? 1 : 0)
            }
        }
        let built = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: slots.count),
                                                faceVertexIndices: indices, cornerUVs: marks, faceMaterialSlots: slots).get()
        return try built.mesh.smoothlyShaded()
    }
}
