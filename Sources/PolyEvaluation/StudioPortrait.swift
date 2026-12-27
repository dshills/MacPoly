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
        let (skinSlot, skin) = try slot(.skin)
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
        var tintUV = [SIMD2<Float>](repeating: .zero, count: mesh.corners.count)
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
            for face in mesh.faces where face.materialSlot == eye || face.materialSlot == white {
                for i in face.cornerStart..<(face.cornerStart + face.cornerCount) {
                    guard let p = points[mesh.corners[Int(i)].vertexID], (p.x > 0) == left else { continue }
                    let q = (p - center) / (2.02 * radius)
                    let planar = SIMD2<Float>(Float(simd_dot(q, right)), Float(-simd_dot(q, up)))
                    if face.materialSlot == eye {
                        uv[Int(i)] = 0.5 + planar
                    } else {
                        tintUV[Int(i)] = 0.5 + planar * 0.52
                    }
                }
            }
        }
        let mapped = try mesh.replacingActiveUVs(uv)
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
        let host = try StudioComplexion.apply(figure, mesh: mapped, points: points, coordinates: tintUV,
            slot: skinSlot, skin: &face, scene: &result)
        result.meshes[data.meshID] = host
        let tint = try StudioSclera.sclera.get()
        result.images[tint.id] = tint
        result.materials[sclera.id]?.baseColorTexture = TextureBinding(imageID: tint.id,
            wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: face.baseColorTexture?.uvLayerID)
        result.materials[face.id] = face
        // The fitted locks have stable topology and their own skin binding.
        // Hidden body faces can change when clothing is fitted, so never bind there.
        for id in result.hair(on: bodyID) where result.grooms[id] == nil {
            guard let hair = result.objects[id], let style = hair.hair,
                  style.layers == nil, style.finish == .locks,
                  [.short, .swept, .curly].contains(style.cut),
                  let hairData = hair.kind.meshData, let cap = result.meshes[hairData.meshID],
                  hairData.materialSlots.count == 1, let slot = hairData.materialSlots[0],
                  var finish = result.materials[slot], finish.baseColorTexture == nil else { continue }
            try Task.checkCancellation()
            let locks = try cap.weightedNormals(.init(mode: .cornerAngle)).get().mesh
            result.meshes[hairData.meshID] = locks
            let lines = try StudioFibers.grain.get()
            result.images[lines.id] = lines
            finish.baseColorTexture = TextureBinding(imageID: lines.id, wrapT: .clampToEdge)
            result.materials[slot] = finish
            result.grooms[id] = try StudioFibers.comb(locks, style: style, unit: figure.height * figure.head)
        }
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

// Stable skin coordinates in the rest pose. Keep the active and render maps
// intact for the iris, clothes, mouth interior and all non-portrait callers.
private enum StudioComplexion {
    typealias V = SIMD3<Double>
    typealias UV = SIMD2<Float>
    static let maps = Result { try makeMaps() }

    static func apply(_ figure: FigureShape, mesh: MeshHandle, points: [UInt64: V],
                      coordinates: [UV], slot: UInt32, skin: inout MaterialResource, scene: inout DocumentSnapshot) throws -> MeshHandle {
        let unit = figure.height * figure.head
        let chin = V(0, figure.height - unit, 0)
        let marks = FaceLandmarks.project(figure.face, height: 1)
        let eye = marks.rightEye - [0.642, 0.5]
        let width = ((marks.outerEye?.x ?? 0.6965) - (marks.innerEye?.x ?? 0.5875)) / 0.109
        let opening = ((marks.lowerLid?.y ?? 0.5235) - (marks.upperLid?.y ?? 0.4725)) / 0.051
        let tilt = ((marks.outerEye?.y ?? 0.5) - (marks.innerEye?.y ?? 0.5)) / 0.109
        let mouth = marks.mouthRight - [0.586, 0.7785]
        // Warp a shared atlas to the actual face rather than rebaking for every slider edit.
        func coordinate(_ p: V) -> UV {
            let x = abs(p.x), y = 1 - p.y
            func near(_ dx: Double, _ dy: Double) -> Double { exp(-dx * dx - dy * dy) }
            let socket = near((x - 0.142) / 0.105, (y - 0.5) / 0.094)
            let lip = near((x - 0.04) / 0.118, (y - 0.7785) / 0.091)
            let nose = near(x / 0.08, (y - 0.625) / 0.09)
            let s = min(1, x / 0.086)
            let localX = x - 0.142 - eye.x
            let localY = y - 0.5 - eye.y
            let du = eye.x + localX * (1 - 1 / max(0.5, width))
            let dv = eye.y + localY * (1 - 1 / max(0.5, opening)) + localX * tilt
            let u = x - s * (du * socket + mouth.x * lip)
            let v = y - dv * socket - mouth.y * lip - (marks.nose.y - 0.625) * nose
            return UV(Float(0.5 + (p.x < 0 ? -u : u) / 0.8), Float((v - 0.2) / 0.8))
        }
        var coords = coordinates
        for f in mesh.faces where f.materialSlot == slot {
            let range = Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount)
            guard let first = points[mesh.corners[range.lowerBound].vertexID],
                  first.y > chin.y - 0.1 * unit, first.z > 0 else { continue }
            for i in range {
                if let p = points[mesh.corners[i].vertexID] { coords[i] = coordinate((p - chin) / unit) }
            }
        }
        let mapped = try mesh.addingUVLayer(name: "Portrait skin", coordinates: coords)
        guard let layer = mapped.uvLayers.first(where: { $0.name == "Portrait skin" }) else {
            throw PolyCoreError.invalidOperation("Missing portrait skin coordinates.")
        }
        let (pigment, relief, moisture) = try maps.get()
        scene.images[pigment.id] = pigment
        scene.images[relief.id] = relief
        skin.baseColorTexture = TextureBinding(imageID: pigment.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: layer.id)
        skin.normalTexture = TextureBinding(imageID: relief.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: layer.id)
        scene.images[moisture.id] = moisture
        skin.metallicRoughnessTexture = TextureBinding(imageID: moisture.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: layer.id)
        skin.normalScale = 0.42
        return try mapped.activatingUVLayer(mesh.activeUVLayerID).settingRenderUVLayer(mesh.renderUVLayerID)
    }

    private static func makeMaps() throws -> (ImageResource, ImageResource, ImageResource) {
        let side = 512
        var pigment = [UInt8](repeating: 255, count: side * side * 4)
        var normal = pigment, moisture = pigment
        var state: UInt64 = 1928
        func grain() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 40) / 16777216 - 0.5
        }
        func bell(_ x: Double) -> Double { exp(-x * x) }
        for j in 0..<side {
            let y = 0.8 * (1 - (Double(j) + 0.5) / Double(side))
            for i in 0..<side {
                let x = abs((Double(i) + 0.5) / Double(side) - 0.5) * 0.8
                let index = 4 * (i + j * side)
                normal[index] = 128
                normal[index + 1] = 128
                guard x < 0.30, y > 0.04, y < 0.77 else { continue }
                func patch(_ a: Double, _ b: Double, _ w: Double, _ h: Double) -> Double {
                    bell((x - a) / w) * bell((y - b) / h)
                }
                let fade = min(1, (0.30 - x) * 20, (y - 0.04) * 16, (0.77 - y) * 14)
                let socket = patch(0.137, 0.506, 0.084, 0.054)
                let cheek = patch(0.194, 0.37, 0.079, 0.060)
                let d = (x - 0.142) / 0.062
                let fold = patch(0.142, 0.548 - 0.021 * d * d, 0.053, 0.005)
                let lower = patch(0.145, 0.455 + 0.019 * d * d, 0.050, 0.006)
                let nostril = patch(0.027, 0.345 - 0.21 * (x - 0.027), 0.016, 0.007)
                let ala = patch(0.052, 0.358, 0.010, 0.017)
                let wing = patch(0.040, 0.37, 0.042, 0.032)
                let lip = patch(0.085, 0.224, 0.018, 0.010) + patch(0, 0.178, 0.061, 0.012)
                let bridge = patch(0.049, 0.44, 0.019, 0.075)
                let warmth = 0.28 * cheek + 0.23 * wing + 0.20 * socket + 0.09 * lip
                let pore = grain()
                var tone = 0.94 + 0.084 * pore - 0.27 * socket - 0.18 * fold - 0.08 * lower
                tone -= 0.80 * nostril + 0.30 * ala + 0.13 * bridge + 0.24 * lip
                // A narrow pigmented lash edge and a moist, smoother lower margin.
                // Both ride the existing lid corners as the blink morph closes.
                let along = (x - 0.142) / 0.054
                let arch = sqrt(max(0, 1 - along * along))
                let envelope = min(1, max(0, (1 - abs(along)) * 6))
                let upper = y - 0.5 - 0.024 * arch
                let wet = bell((y - 0.5 + 0.020 * arch) / 0.005) * envelope
                let fine = pow(max(0, cos(172 * along - upper * 930)), 4)
                let lashes = (0.83 * bell(upper / 0.004) + 0.43 * fine * bell((upper - 0.006) / 0.006)) * envelope
                tone *= max(0.08, 1 - lashes - 0.24 * wet)
                moisture[index + 1] = UInt8(255 - 180 * wet)
                let tint = V(1, 1 - warmth, 1 - 0.82 * warmth) * max(0.035, tone)
                for k in 0..<3 {
                    pigment[index + k] = ColorService.linearToSRGB8(Float(1 + (tint[k] - 1) * fade), shift: 0)
                }
                normal[index] = UInt8(128 + 34 * grain() * fade)
                normal[index + 1] = UInt8(128 + 34 * grain() * fade)
            }
        }
        func resource(_ pixels: [UInt8], _ name: String, _ sRGB: Bool) throws -> ImageResource {
            let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: side, height: side, isSRGB: sRGB).get()
            return ImageResource(name: name, format: .png, width: side, height: side, encodedBytes: bytes)
        }
        return try (resource(pigment, "Studio complexion", true), resource(normal, "Studio pores", false),
                    resource(moisture, "Studio lid moisture", false))
    }
}

private enum StudioSclera {
    // Adapt the portrait study to each iris' moving tangent frame.
    static let sclera = Result {
        let n = 192
        var rgba = [UInt8]()
        rgba.reserveCapacity(n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let u = (Double(x) + 0.5) * 2 / Double(n) - 1
                let v = (Double(y) + 0.5) * 2 / Double(n) - 1
                let r = hypot(u, v), a = atan2(v, u)
                let flush = max(0, min(1, (r - 0.53) * 2.5))
                let vein = sin(15 * a + 0.65 * sin(38 * r + 5 * a) + 0.3 * cos(70 * r - 7 * a))
                let tint = flush * (0.47 + 0.18 * pow(max(0, vein), 16))
                rgba += [UInt8(255 - 36 * tint), UInt8(255 - 149 * tint), UInt8(255 - 139 * tint), 255]
            }
        }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(rgba), width: n, height: n, isSRGB: true).get()
        return ImageResource(name: "Studio scleral tint", format: .png, width: n, height: n, encodedBytes: png)
    }
}

private enum StudioFibers {
    typealias V = SIMD3<Double>

    // HairMesh lays out U around each lock and V from root to tip. Fade at
    // both ends to keep the cap and the converging tip corners continuous.
    static let grain = Result { () throws -> ImageResource in
        let width = 512, height = 128
        var bytes = [UInt8]()
        bytes.reserveCapacity(width * height * 4)
        for row in 0..<height {
            let v = (Double(row) + 0.5) / Double(height)
            for col in 0..<width {
                let a = (Double(col) + 0.5) * 2 * .pi / Double(width)
                let u = a + 0.030 * sin(4 * v + 3 * a) + 0.009 * sin(13 * a - 2 * v)
                let bundles = 0.17 * cos(13 * u) + 0.14 * sin(31 * u + 3 * v)
                let fine = 0.15 * cos(89 * u + sin(27 * a)) + 0.09 * sin(147 * u - 4 * v)
                let value = 0.92 + sin(.pi * v) * (0.55 * (bundles + fine) - 0.10)
                let c = ColorService.linearToSRGB8(Float(max(0.12, min(1, value))), shift: 0)
                bytes += [c, c, c, 255]
            }
        }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: width, height: height, isSRGB: true).get()
        return ImageResource(name: "Studio hair fibers", format: .png, width: width, height: height, encodedBytes: png)
    }

    // A bounded finishing pass over solid locks. Roots are area-stratified on
    // the fitted cut and the combed offsets follow the triangle tangent frames.
    static func comb(_ mesh: MeshHandle, style: HairStyle, unit: Double) throws -> GroomResource {
        let length = unit * 0.074 * min(1.3, style.length)
        let base = try GroomResource.bind(to: mesh, count: 1200, length: length,
            radius: unit * 0.00078, segments: 3, seed: style.seed)
        var points = [V]()
        points.reserveCapacity(base.guides.count * 4)
        let strands = try base.deformed(on: mesh, includeChildren: false)
        let crown = mesh.vertices.map { $0.position.y }.max() ?? 0
        let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        let uv = Dictionary(uniqueKeysWithValues: mesh.corners.map { ($0.id, SIMD2<Double>(Double($0.uv.x), Double($0.uv.y))) })
        // Follow the lock's increasing V, including around a curl. Closed ends
        // have a collapsed UV triangle, so use the part and crown direction there.
        func direction(_ root: GroomRoot) -> V? {
            let ids = root.vertexIDs, corners = root.cornerIDs
            guard let a = positions[ids.x], let b = positions[ids.y], let c = positions[ids.z],
                  let t = uv[corners.x], let u = uv[corners.y], let v = uv[corners.z] else { return nil }
            let ab = u - t, ac = v - t
            let det = ab.x * ac.y - ac.x * ab.y
            guard abs(det) > 1e-10 else { return nil }
            return ((c - a) * ab.x - (b - a) * ac.x) / det
        }
        for (guide, strand) in zip(base.guides, strands) {
            let p = strand.points[0]
            let normal = simd_normalize(strand.points[1] - p)
            let phase = Double(strand.guideID) * 2.39996323
            let drop = min(1, (crown - p.y) / (unit * 0.34))
            let sweep = tanh((p.x / unit - style.part * 0.21) * 7)
            let comb = direction(guide.root) ?? V(sweep * 0.80, -0.16 - drop, drop - 1.15)
            let tangent = comb - normal * simd_dot(normal, comb)
            let along = simd_length_squared(tangent) > 1e-10 ? simd_normalize(tangent) :
                simd_normalize(simd_cross(normal, abs(normal.x) < 0.9 ? V(1, 0, 0) : V(0, 0, 1)))
            let across = simd_cross(normal, along)
            let span = length * (0.89 + 0.24 * sin(phase))
            let lift = 0.12 + style.mess * (0.14 + 0.12 * cos(phase))
            points.append(p)
            for step in 1...3 {
                let t = Double(step) / 3
                let arc = sin(2.65 * t)
                let bend = style.curl * 0.33 * (sin(phase + 4 * t) - sin(phase))
                let lateral = bend + t * style.mess * 0.4 * cos(phase)
                let outward = arc * lift + t * 0.065
                points.append(p + span * (along * t + across * lateral + normal * outward))
            }
        }
        return try base.applyingSolvedGuides(points, on: mesh)
    }
}
