import Foundation
import PolyCore
import simd

// Only operate on the generated, unpainted Studio preview. Keep the original
// eye vertices so that every authored look, arc and lid key stays on its rig.
public extension StudioCharacter.Preview.FrameSource {
    /// Keep the frame's binding and motion data for the editor and hand cameras.
    func withPortraitMaterials() throws -> Self {
        try Self(scene: portraitScene(), bodyID: bodyID, skeletonID: skeletonID,
                 fittedLayers: fittedLayers, steps: steps)
    }

    /// A display-only copy. The recipe, motion, fitted layers and delivery mesh stay untouched.
    func portraitScene() throws -> DocumentSnapshot {
        var result = scene
        guard let object = result.objects[bodyID], let figure = object.figure,
              figure.face.style == .natural, figure.detail != .lowPoly,
              let data = object.kind.meshData,
              let mesh = result.meshes[data.meshID],
              data.shapeKeys.contains(where: { $0.name == "eyeLookOutLeft" }) else {
            throw PolyCoreError.invalidOperation("Choose a detailed natural Studio face.")
        }
        defer { withExtendedLifetime(mesh) {} }
        func slot(_ part: CharacterBody.Part) throws -> (UInt32, MaterialResource) {
            for (i, id) in data.materialSlots.enumerated() {
                if let id, let material = result.materials[id], material.name == object.name + " " + part.title,
                   material.baseColorTexture == nil { return (UInt32(i), material) }
            }
            throw PolyCoreError.invalidOperation("Missing unpainted Studio surface \(part.title).")
        }
        let (eye, iris) = try slot(.eyes)
        let (white, sclera) = try slot(.eyeWhites)
        let (pupil, dark) = try slot(.pupils)
        let (_, skin) = try slot(.skin)
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        // The shared sclera border gives the actual socket, including artist face edits.
        // Derive each projection from its pupil instead of assuming scan dimensions.
        var sets = [UInt32: Set<UInt64>]()
        for face in mesh.faces where face.materialSlot == eye || face.materialSlot == white || face.materialSlot == pupil {
            for i in face.cornerStart..<(face.cornerStart + face.cornerCount) {
                sets[face.materialSlot, default: []].insert(mesh.corners[Int(i)].vertexID)
            }
        }
        guard let irisIDs = sets[eye], let pupils = sets[pupil], let whites = sets[white] else {
            throw PolyCoreError.invalidOperation("Incomplete eye surfaces.")
        }
        var uv = mesh.corners.map { SIMD2<Float>($0.uv.x, $0.uv.y) }
        for left in [true, false] {
            func side(_ ids: Set<UInt64>) -> [SIMD3<Double>] {
                ids.sorted().compactMap { points[$0] }.filter { ($0.x > 0) == left }
            }
            let poles = side(pupils.subtracting(irisIDs))
            let rim = side(whites.intersection(irisIDs))
            guard poles.count == 1, rim.count >= 8 else {
                throw PolyCoreError.invalidOperation("Unsupported pupil or socket layout.")
            }
            let center = rim.reduce(.zero, +) / Double(rim.count)
            let forward = simd_normalize(poles[0] - center)
            let right = simd_normalize(simd_cross(SIMD3<Double>(0, 1, 0), forward))
            let up = simd_cross(forward, right)
            let radius = rim.map { simd_distance($0, center) }.max() ?? 0
            guard radius > 0, right.isFinite, up.isFinite else {
                throw PolyCoreError.invalidOperation("Degenerate eye frame.")
            }
            for face in mesh.faces where face.materialSlot == eye {
                for i in face.cornerStart..<(face.cornerStart + face.cornerCount) {
                    guard let p = points[mesh.corners[Int(i)].vertexID], (p.x > 0) == left else { continue }
                    let q = (p - center) / (2.02 * radius)
                    uv[Int(i)] = SIMD2<Float>(Float(0.5 + simd_dot(q, right)), Float(0.5 - simd_dot(q, up)))
                }
            }
        }
        result.meshes[data.meshID] = try mesh.replacingActiveUVs(uv)
        let map = try Self.irisTexture.get()
        result.images[map.id] = map
        var colored = iris, face = skin
        colored.baseColorTexture = TextureBinding(imageID: map.id, wrapS: .clampToEdge, wrapT: .clampToEdge)
        for item in [colored, sclera, dark] {
            var surface = item
            surface.clearcoatFactor = 0.85
            surface.clearcoatRoughness = 0.10
            result.materials[item.id] = surface
        }
        try face.setSkin(radiusMM: SkinProfile.standard.radiusMM, mask: false, detail: 1)
        result.materials[face.id] = face
        return result
    }

    // One immutable texture for all frames and edits. Tint stays on the generated eye material.
    private static let irisTexture = Result { try irisFibers() }

    private static func irisFibers() throws -> ImageResource {
        let side = 256
        var pixels = [UInt8]()
        pixels.reserveCapacity(4 * side * side)
        func channel(_ c: Double) -> UInt8 { ColorService.linearToSRGB8(Float(max(0, min(1, c))), shift: 0) }
        for y in 0..<side {
            for x in 0..<side {
                let u = (Double(x) + 0.5) / 128 - 1, v = (Double(y) + 0.5) / 128 - 1
                let r = hypot(u, v), a = atan2(v, u)
                let collar = 0.56 + 0.04 * sin(11 * a) + 0.025 * sin(31 * a)
                let t = a + 0.017 * sin(21 * a + 7 * r) + 0.025 * cos(10 * a - 5 * r)
                let spokes = 0.16 * cos(47 * t + sin(22 * a)) + 0.125 * sin(104 * t + 9 * r)
                let rim = max(0.11, min(1, (1 - r) * 6.5))
                let value = max(0.05, 0.76 + spokes - 0.14 * cos(32 * (r - collar))) * rim
                let warm = min(1, max(0, (collar + 0.05 - r) * 9))
                pixels += [channel(value), channel(value * (1 - 0.15 * warm)), channel(value * (1 - 0.4 * warm)), 255]
            }
        }
        let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: side, height: side, isSRGB: true).get()
        return ImageResource(name: "Studio iris fibers", format: .png, width: side, height: side, encodedBytes: bytes)
    }
}
