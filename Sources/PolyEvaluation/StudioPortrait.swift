import Foundation
import PolyCore
import simd

// Only operate on newly generated, unpainted Studio characters. Keep the original
// eye vertices so that every authored look, arc and lid key stays on its rig.
public extension StudioCharacter.Preview.FrameSource {
    /// Keep the frame's binding and motion data for the editor and hand cameras.
    func withPortraitMaterials() throws -> Self {
        try Self(scene: portraitScene(), bodyID: bodyID, skeletonID: skeletonID,
                 fittedLayers: fittedLayers, steps: steps)
    }

    /// Decorate a fresh frame once, after fitting and animation. The source stays untouched.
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
        let (map, relief) = try StudioOptics.irisMaps.get()
        result.images[map.id] = map
        result.images[relief.id] = relief
        var colored = iris, face = skin
        colored.baseColorTexture = TextureBinding(imageID: map.id, wrapS: .clampToEdge, wrapT: .clampToEdge)
        colored.normalTexture = TextureBinding(imageID: relief.id, wrapS: .clampToEdge, wrapT: .clampToEdge)
        colored.normalScale = 1
        for item in [colored, sclera, dark] {
            var surface = item
            let lens = item.id != sclera.id
            surface.roughnessFactor = lens ? 0.162 : 0.26
            surface.ior = 1.376
            surface.clearcoatFactor = lens ? 1 : 0.7
            surface.clearcoatRoughness = lens ? 0.068 : 0.14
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
            guard var hair = result.objects[id], let style = hair.hair,
                  style.layers == nil, style.finish == .locks,
                  [.short, .swept, .curly].contains(style.cut),
                  var hairData = hair.kind.meshData, let cap = result.meshes[hairData.meshID],
                  hairData.materialSlots.count == 1, let slot = hairData.materialSlots[0],
                  let finish = result.materials[slot], finish.baseColorTexture == nil else { continue }
            try Task.checkCancellation()
            let groom = try StudioFibers.comb(cap, style: style, head: scene.dressedHead(of: bodyID))
            // Keep the fitted mesh as a skinned emitter. The painted scalp shares
            // its old material, so neither of these finishes may change that slot.
            var emitter = MaterialResource(name: "Studio strand emitter", baseColorFactor: .zero)
            emitter.alphaMode = .mask(cutoff: 0.5)
            var fibers = MaterialResource(name: "Studio fibers", baseColorFactor: finish.baseColorFactor,
                metallicFactor: 0, roughnessFactor: finish.roughnessFactor, ior: finish.ior)
            fibers.hairRoughness = 0.34
            result.materials[emitter.id] = emitter
            result.materials[fibers.id] = fibers
            hairData.materialSlots = [emitter.id, fibers.id]
            hair.kind = .mesh(hairData)
            result.objects[id] = hair
            result.grooms[id] = groom
        }
        return result
    }
}

// Studio adaptation of the portrait study. Work in socket coordinates, never fixed scan dimensions.
private enum StudioOptics {
    private static func image(_ name: String, _ pixels: [UInt8], _ side: Int, _ color: Bool) throws -> ImageResource
    {
        let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: side, height: side, isSRGB: color)
            .get()
        return ImageResource(name: name, format: .png, width: side, height: side, encodedBytes: bytes)
    }

    static let irisMaps = Result { try makeIris() }
    private static func makeIris() throws -> (ImageResource, ImageResource) {
        let n = 384
        var tint = [UInt8]()
        var normals = [UInt8]()
        func byte(_ x: Double) -> UInt8 { UInt8(min(255, max(0, 255 * x))) }
        for j in 0..<n {
            for i in 0..<n {
                let x = (Double(i) + 0.5) * 2 / Double(n) - 1
                let y = (Double(j) + 0.5) * 2 / Double(n) - 1
                let a = atan2(y, x)
                let r = hypot(x, y)
                let ray = a + 0.022 * sin(14 * a + 9 * r) + 0.01 * cos(31 * a - 11 * r)
                let collar = 0.61 + 0.029 * sin(17 * a) + 0.019 * cos(37 * a)
                let fine = sin(121 * ray + 3 * sin(8 * r + 9 * a)) * cos(44 * ray - 5 * r)
                let fans = sin(37 * ray - 2 * r) + cos(62 * ray + 2 * sin(19 * a))
                let crest = exp(-pow((r - collar) / 0.046, 2))
                let rim = min(1, max(0.09, (1.006 - r + 0.012 * fine) * 7.4))
                let depth = 0.72 + 0.13 * fans + 0.20 * fine + 0.23 * crest - 0.13 * cos(35 * r + 4 * ray)
                let light = max(0.06, depth * rim * min(1, 0.25 + 10 * max(0, r - 0.44)))
                let mix = min(1, max(0, (collar - r + 0.08) * 6))
                for value in [light, light * (1 - 0.18 * mix), light * (1 - 0.39 * mix)] {
                    tint.append(ColorService.linearToSRGB8(Float(min(1, value)), shift: 0))
                }
                tint.append(255)
                // Radial corneal slope in the eye's UV frame, vanishing at
                // both shared edges to keep the surface continuous.
                let slope = 0.16 * max(0, sin(.pi * min(1, max(0, (r - 0.445) / 0.54))))
                let nx = x * slope
                let ny = -y * slope
                normals += [
                    byte(0.5 + 0.5 * nx), byte(0.5 + 0.5 * ny), byte(0.5 + 0.5 * sqrt(1 - nx * nx - ny * ny)), 255,
                ]
            }
        }
        return try (image("Optical iris", tint, n, true), image("Corneal slope", normals, n, false))
    }

    // The Studio complexion atlas is already warped to match the edited eye landmarks.
    static func detailLids(tint: inout [UInt8], wet: inout [UInt8], side n: Int) {
        func bell(_ x: Double) -> Double { exp(-x * x) }
        for j in 0..<n {
            let y = 0.8 * (1 - (Double(j) + 0.5) / Double(n)) - 0.5
            guard abs(y) < 0.090 else { continue }
            for i in 0..<n {
                let x = (0.8 * abs((Double(i) + 0.5) / Double(n) - 0.5) - 0.142) / 0.0545
                guard abs(x) < 1.5 else { continue }
                let arch = sqrt(max(0, 1 - x * x))
                let envelope = min(1, max(0, 5 * (1 - abs(x))))
                let line = bell((y - 0.028 * arch - 0.002) / 0.0048) * envelope
                let crease = bell((y - 0.039 * arch - 0.009) / 0.005) * envelope
                let edge = bell((y + 0.024 * arch + 0.002) / 0.004) * envelope
                let corner = bell((x + 0.93) / 0.16) * bell(y / 0.012)
                let shadow = bell(x / 1.08) * bell((y - 0.023) / 0.042)
                let factor = 1 - 0.28 * line - 0.085 * crease - 0.065 * shadow
                let flush = 0.16 * corner + 0.073 * edge + 0.031 * shadow
                let k = 4 * (i + j * n)
                for c in 0...2 {
                    let v = Double(tint[k + c]) * factor * (c == 0 ? 1 : 1 - flush)
                    tint[k + c] = UInt8(min(255, max(0, v.rounded())))
                }
                wet[k + 1] = min(wet[k + 1], UInt8(255 - 205 * max(corner, edge)))
            }
        }
    }
}

// Stable skin coordinates in the rest pose. Keep the active and render maps intact.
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
        StudioOptics.detailLids(tint: &pigment, wet: &moisture, side: side)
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

    // A strand cut supplies the artist's part, curl and silhouette, but its own
    // cap has different vertices. Transfer the paths, never its skin binding.
    static func comb(_ mesh: MeshHandle, style: HairStyle, head: HairHead) throws -> GroomResource {
        var fine = style
        fine.finish = .strands
        let donor = try fine.make(on: head)
        guard let growth = donor.groom else { throw GroomError.noGuides }
        let paths = try growth.deformed(on: donor.mesh, includeChildren: false)
        let index = try mesh.makeSurfaceIndex().get()
        let count = min(3600, paths.count)
        let segments = 8
        var hits = [SurfaceHit](), points = [V]()
        hits.reserveCapacity(count)
        points.reserveCapacity(count * (segments + 1))
        let size = simd_length(head.place.transformDirection([0, 1, 0]))
        for i in 0..<count {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let path = paths[i * paths.count / count].points
            let p = path[0]
            guard let hit = index.nearest(to: p) else { throw GroomError.noSurface }
            hits.append(hit)
            points.append(hit.point)
            // Fade the surface projection out over the first quarter. Follow the
            // donor through the rest of the lock, including the curled ends.
            for step in 1...segments {
                let t = Double(step) / Double(segments)
                let u = t * Double(path.count - 1)
                let a = min(Int(u), path.count - 2)
                let point = path[a] + (path[a+1] - path[a]) * (u - Double(a))
                points.append(point + (hit.point - p) * max(0, 1 - 4 * t))
            }
        }
        let base = try GroomResource.empty(on: mesh, children: 1, clump: 0.18, materialSlot: 1)
            .planting(on: mesh, hits: hits, length: 0.01, radius: 0.00165 * size, segments: segments)
        return try base.applyingSolvedGuides(points, on: mesh)
    }
}
