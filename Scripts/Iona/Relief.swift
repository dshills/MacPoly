import Foundation
import PolyCore
import simd

extension Plate {
    func details(_ scene: inout DocumentSnapshot, _ body: MeshObjectData, _ origin: V, _ u: Double) throws {
        let mesh = scene.meshes[body.meshID]!
        let records = mesh.vertices
        let corners = mesh.corners
        let rest = records.map { (V(pgVec3d: $0.position) - origin) / u }
        let ix = Dictionary(uniqueKeysWithValues: records.indices.map { (records[$0].id, $0) })
        let layer = scene.materials[body.materialSlots[0]!]!.baseColorTexture!.uvLayerID!
        var uv = mesh.uvCoordinates(layerID: layer)!
        var lash = Set<Int>()
        var shell = Set<Int>()
        var eyes = Set<Int>()
        for f in mesh.faces {
            for j in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                let i = ix[corners[j].vertexID]!
                switch f.materialSlot {
                case 0, 6, 10, 11: shell.insert(i)
                case 13: lash.insert(i)
                case 5, 8, 9:
                    eyes.insert(i)
                    if f.materialSlot != 8 {
                        let p = rest[i]
                        let dx = p.x - (p.x > 0 ? 0.1317 : -0.1317)
                        uv[j] = SIMD2(Float(0.5 + dx / 0.072), Float(0.5 - (p.y - 0.502) / 0.072))
                    }
                default: break
                }
            }
        }
        // Preserve the indices and key deltas of the rest cage.
        var moves = rest
        for i in rest.indices where shell.contains(i) || eyes.contains(i) || lash.contains(i) {
            let p = rest[i]
            let x = abs(p.x)
            let y = p.y
            let s = p.x < 0 ? -1.0 : 1.0
            guard y > -0.10, y < 0.724, p.z > -0.08 else { continue }
            func hill(_ a: Double, _ b: Double, _ h: Double, _ k: Double) -> Double {
                bell((x - a) / h) * bell((y - b) / k)
            }
            let g = ease(-0.08, 0.22, p.z) * ease(0.724, 0.634, p.y) * ease(-0.10, 0.02, p.y)
            let nose = hill(0, 0.375, 0.075, 0.089)
            let jaw = hill(0, 0.031, 0.175, 0.089)
            let mouth = hill(0.003, 0.223, 0.127, 0.056)
            var dy = 0.022 * jaw - 0.031 * nose
            dy += (0.007 * bell(x / 0.029) - 0.007 * bell((x - 0.084) / 0.053)) * mouth
            dy += 0.175 * (y - 0.222) * mouth
            var dx = -0.004 * hill(0.044, 0.367, 0.019, 0.032)
            dx += 0.075 * x * mouth
            dx += 0.009 * hill(0.077, 0.056, 0.052, 0.084)
            dx -= 0.003 * hill(0.218, 0.215, 0.117, 0.103)
            dx *= ease(0, 0.033, x)
            var dz = -0.015 * mouth - 0.008 * nose
            dz += 0.007 * hill(0, 0.275, 0.077, 0.041)
            dz += 0.004 * hill(0.063, 0.127, 0.073, 0.060) - 0.016 * hill(0, 0.090, 0.12, 0.075)
            dz -= 0.002 * hill(0.059, 0.363, 0.026, 0.038)
            let e = (x - 0.132) / 0.062
            let rim = hill(0.133, 0.50, 0.078, 0.041)
            dy += -0.002 * e * rim
            if eyes.contains(i) {
                dy += 0.0012 * rim
            } else {
                dy -= 0.0020 * bell((x - 0.082) / 0.028) * bell((y - 0.511) / 0.014)
                dy += 0.0012 * bell((x - 0.189) / 0.032) * bell((y - 0.487) / 0.014)
            }
            moves[i] += V(s * dx, dy, dz) * g
        }
        // Soften the transitions between the bridge, tip and the alae.
        var ring = [[Int]](repeating: [], count: rest.count)
        for face in mesh.faces where face.materialSlot == 0 {
            let a = Int(face.cornerStart)
            let n = Int(face.cornerCount)
            for j in 0..<n {
                ring[ix[corners[a + j].vertexID]!].append(ix[corners[a + (j + 1) % n].vertexID]!)
            }
        }
        let anchors = rest.indices.filter {
            ring[$0].count >= 3 && rest[$0].z > 0.24 && abs(rest[$0].x) < 0.105 && rest[$0].y > 0.295
                && rest[$0].y < 0.46
        }
        for _ in 0..<8 {
            let src = moves
            for i in anchors {
                let p = rest[i]
                let w = bell((p.y - 0.36) / 0.048) * bell(p.x / 0.076)
                let avg = ring[i].reduce(V.zero) { $0 + src[$1] } / Double(ring[i].count)
                moves[i] += (avg - src[i]) * w * 0.47
            }
        }
        guard var actor = scene.objects.values.first(where: { $0.kind.meshData?.meshID == body.meshID }) else {
            throw PolyCoreError.invalidOperation("Missing actor")
        }
        var adjusted = body
        for k in adjusted.shapeKeys.indices where adjusted.shapeKeys[k].name.hasPrefix("eyeBlink") {
            var deltas = adjusted.shapeKeys[k].vertexDeltas
            for (id, d) in deltas {
                guard let i = ix[id], shell.contains(i), rest[i].y > 0.536 else { continue }
                let t = ease(0.536, 0.560, rest[i].y)
                deltas[id] = d * (1 - 0.95 * t)
            }
            adjusted.shapeKeys[k].vertexDeltas = deltas
        }
        actor.kind = .mesh(adjusted)
        scene.objects[actor.id] = actor
        let lashes = lash.sorted()
        for base in stride(from: 0, to: lashes.count, by: 18) {
            for j in 0..<6 {
                let ids = lashes[(base + j * 3)..<(base + j * 3 + 3)]
                let c = ids.reduce(V.zero) { $0 + moves[$1] } / 3
                let f = Double(j) / 5
                let s = c.x > 0 ? 1.0 : -1.0
                for i in ids {
                    moves[i] +=
                        (moves[i] - c) * 1.74 + V(s * 0.012, 0.006 * sin(Double(base) * 11.7) + 0.003, 0.005) * f
                }
            }
        }
        let points = records.indices.map {
            moves[$0] == rest[$0] ? V(pgVec3d: records[$0].position) : origin + moves[$0] * u
        }
        guard let sculpted = mesh.deformed(to: points) else {
            throw PolyCoreError.invalidOperation("Rest shape folds")
        }
        scene.meshes[body.meshID] = try sculpted.replacingUVLayer(layer, coordinates: uv)
        // Tiny studio catchlights in the optical layer. They follow gaze and sit behind the lids.
        let n = 256
        var rgba = [UInt8]()
        for j in 0..<n {
            for i in 0..<n {
                let x = (Double(i) + 0.5) / Double(n)
                let y = (Double(j) + 0.5) / Double(n)
                let a = hypot(x - 0.457, y - 0.348)
                let b = hypot(x - 0.541, y - 0.336)
                let glint = ease(0.063, 0.037, a) + 0.22 * bell(a / 0.096) + 0.63 * ease(0.026, 0.013, b)
                let c = UInt8(255 * clamp(glint))
                rgba += [c, c, c, 255]
            }
        }
        let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(rgba), width: n, height: n, isSRGB: true).get()
        let spots = ImageResource(
            name: "Pearl • catchlights", format: .png, width: n, height: n, encodedBytes: bytes)
        scene.images[spots.id] = spots
        for index in [5, 9] {
            let key = body.materialSlots[index]!
            scene.materials[key]!.emissiveFactor = [1.05, 1.13, 1.28]
            scene.materials[key]!.emissiveTexture = TextureBinding(
                imageID: spots.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: layer)
        }
        for (id, mat) in scene.materials where mat.name.hasPrefix("Iona Shirt") {
            scene.materials[id]!.baseColorFactor =
                mat.name.hasSuffix("Trim") ? [0.024, 0.023, 0.025, 1] : [0.012, 0.014, 0.019, 1]
        }
        scene.materials[body.materialSlots[2]!]!.baseColorFactor = [0.025, 0.028, 0.040, 1]
        scene.materials[body.materialSlots[7]!]!.baseColorFactor = [0.037, 0.032, 0.034, 1]
    }
}
