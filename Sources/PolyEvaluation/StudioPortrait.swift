import os
import Foundation
import PolyCore
import simd

// Only operate on newly generated, unpainted Studio characters. Keep the original
// eye vertices so that every authored look, arc and lid key stays on its rig.
public extension StudioCharacter.Preview.FrameSource {
    /// Keep the frame's binding and motion data for the editor and hand cameras.
    func withPortraitMaterials() throws -> Self {
        try Self(scene: portraitScene(), bodyID: bodyID, skeletonID: skeletonID,
                 fittedLayers: fittedLayers, steps: steps, study: study)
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
        result = try StudioOptics.applyLashes(to: result, bodyID: bodyID, skin: skinSlot,
                                              eyeSlots: [eye, pupil, white], study: study)
        if study, let finished = result.meshes[data.meshID] {
            let unit = figure.height * figure.head
            try StudioPaint.paint(&result, data: data, mesh: finished, origin: [0, figure.height - unit, 0],
                                  unit: unit, bare: result.hair(on: bodyID).isEmpty)
        }
        return result
    }
}

// Studio adaptation of the portrait study. Work in socket coordinates, never fixed scan dimensions.
private enum StudioOptics {
    typealias Point = SIMD3<Double>

    // Fit only after the eye and skin maps have been installed. Appending to
    // the skinned mesh leaves the fitted clothing's Hide pass enabled.
    static func applyLashes(to input: DocumentSnapshot, bodyID: ObjectID, skin: UInt32,
                            eyeSlots: Set<UInt32>, study: Bool) throws -> DocumentSnapshot {
        guard var object = input.objects[bodyID], let figure = object.figure,
              figure.face[.lashes] > -0.99, input.grooms[bodyID] == nil,
              var data = object.kind.meshData, let mesh = input.meshes[data.meshID],
              let brow = data.materialSlots.compactMap({ $0.flatMap { input.materials[$0] } }).first(where: {
                  $0.name == object.name + " " + CharacterBody.Part.brows.title
              }),
              let lashes = try lashGroom(mesh: mesh, figure: figure, skin: skin, eyeSlots: eyeSlots,
                                         slot: UInt32(data.materialSlots.count), study: study),
              let joined = try appendLashes(lashes, on: mesh, data: &data) else { return input }
        let material = MaterialResource(name: object.name + " Lid lashes", baseColorFactor: brow.baseColorFactor,
                                        metallicFactor: 0, roughnessFactor: 0.64)
        var scene = input
        scene.materials[material.id] = material
        data.materialSlots.append(material.id)
        object.kind = .mesh(data)
        scene.objects[bodyID] = object
        scene.meshes[data.meshID] = joined
        return scene
    }

    // The guides are temporary sampling data. A body groom would change
    // when fitted clothing clips the body. Extend only the native skin and
    // morph streams for the new points, leaving the original cage intact.
    private static func appendLashes(_ groom: GroomResource, on mesh: MeshHandle, data: inout MeshObjectData) throws
        -> MeshHandle?
    {
        guard var binding = data.skinBinding, data.shapeKeys.allSatisfy({ $0.area == nil }) else { return nil }
        let strands = try groom.deformed(on: mesh, includeChildren: false)
        var positions = [Point]()
        var indices = [UInt32]()
        var spans = [Range<Int>]()
        for strand in strands {
            let start = positions.count
            for (i, p) in strand.points.enumerated() {
                let last = strand.points.count - 1
                let axis = simd_normalize(strand.points[min(i + 1, last)] - strand.points[max(0, i - 1)])
                let side = simd_normalize(simd_cross(axis, Point(0, 1, 0)))
                let up = simd_cross(axis, side)
                let r = strand.radius * (1 - 0.86 * Double(i) / Double(last))
                let base = UInt32(positions.count)
                for k in 0..<3 {
                    let a = Double(k) * 2 * Double.pi / 3
                    positions.append(p + (side * cos(a) + up * sin(a)) * r)
                    if i > 0 {
                        let l = base + UInt32(k)
                        let q = base + UInt32((k + 1) % 3)
                        indices += [l - 3, q - 3, q, l - 3, q, l]
                    }
                }
            }
            spans.append(start..<positions.count)
        }
        let count = indices.count / 3
        let tubes = try MeshHandle.buildFromRaw(
            positions: positions, faceCornerCounts: Array(repeating: 3, count: count), faceVertexIndices: indices,
            faceMaterialSlots: Array(repeating: groom.materialSlot, count: count)
        ).get().mesh
        let joined = try mesh.join(secondary: tubes).get().mesh
        guard joined.vertexCount == mesh.vertexCount + positions.count, joined.faceCount == mesh.faceCount + count,
            joined.vertices.prefix(mesh.vertexCount).elementsEqual(mesh.vertices, by: { $0.id == $1.id })
        else { return nil }
        let ids = joined.vertices.dropFirst(mesh.vertexCount).map(\.id)
        var keys = data.shapeKeys
        for (guide, range) in zip(groom.guides, spans) {
            let v = guide.root.vertexIDs
            let w = guide.root.barycentric
            // Detailed Studio lids are rigidly weighted to the head.
            guard let joint = binding.vertexWeights[v.x], joint == binding.vertexWeights[v.y],
                joint == binding.vertexWeights[v.z]
            else { return nil }
            for i in range { binding.vertexWeights[ids[i]] = joint }
            for k in keys.indices {
                let d = keys[k].vertexDeltas
                var delta = Point.zero
                for j in 0..<3 { delta += (d[v[j]] ?? .zero) * w[j] }
                if delta == .zero { continue }
                let blink = keys[k].name.hasPrefix("eyeBlink")
                for i in range {
                    let vector = positions[i] - guide.root.restPoint
                    // Leave the lid forward first, then curl downward. A
                    // rigid rotation buries the roots behind the lower lid.
                    let t = Double((i - range.lowerBound) / 3) / 5
                    let fold = simd_quatd(angle: 0.38 + 0.68 * t, axis: Point(1, 0, 0))
                    keys[k].vertexDeltas[ids[i]] = blink ? delta + fold.act(vector) - vector : delta
                }
            }
        }
        data.skinBinding = binding
        data.shapeKeys = keys
        return joined
    }

    private static func lashGroom(mesh: MeshHandle, figure: FigureShape, skin: UInt32, eyeSlots: Set<UInt32>, slot: UInt32, study: Bool)
        throws -> GroomResource?
    {
        let index = try mesh.makeSurfaceIndex().get()
        let material = Dictionary(uniqueKeysWithValues: mesh.faces.map { ($0.id, $0.materialSlot) })
        let unit = figure.height * figure.head
        let marks = FaceLandmarks.project(figure.face, height: 1)
        guard let inner = marks.innerEye, let outer = marks.outerEye else { return nil }
        var hits = [SurfaceHit]()
        var tips = [Point]()
        for side in [-1.0, 1.0] {
            let count = hits.count
            for k in 0..<56 {
                let u = (Double(k) + 0.5) / 56
                let f = 0.088 + 0.84 * u
                let mark = inner + (outer - inner) * f
                let x = side * (study ? (mark.x - 0.642) * 1.18 + 0.133 : mark.x - 0.5) * unit
                let y = figure.height - mark.y * unit
                func cast(_ offset: Double) -> SurfaceHit? {
                    index.raycast(origin: [x, y + offset * unit, 0.55 * unit], direction: [0, 0, -1])
                }
                // Bracket the real skin/eye boundary of the edited rest mesh.
                guard let start = cast(0), let first = material[start.faceID], eyeSlots.contains(first) else {
                    continue
                }
                var lo = 0.0
                var hi = 0.065
                for _ in 0..<11 {
                    let m = (lo + hi) * 0.5
                    if let hit = cast(m), material[hit.faceID] == skin { hi = m } else { lo = m }
                }
                let wave = sin(Double(k) * 2.39 + side)
                guard let root = cast(hi + 0.0018 + 0.00065 * wave), material[root.faceID] == skin else { continue }
                let span = sin(Double.pi * (0.08 + 0.84 * u))
                let length =
                    unit * (0.010 + 0.011 * span + 0.003 * wave + 0.006 * u)
                    * (study ? 1.47 : 1) * (1 + 0.38 * figure.face[.lashes] + 0.16 * figure.face[.lashTips])
                hits.append(root)
                tips.append(root.point)
                for j in 1...5 {
                    let t = Double(j) / 5
                    let fan = side * (0.74 * u - 0.20 + 0.12 * wave)
                    tips.append(root.point + Point(fan, -0.03 + 0.66 * t, 1.0 - 0.31 * t) * length * t)
                }
            }
            guard hits.count - count > 24 else { return nil }
        }
        let groom = try GroomResource.empty(on: mesh, materialSlot: slot).planting(
            on: mesh, hits: hits, length: 0.004, radius: unit * (study ? 0.00050 : 0.00039), segments: 5)
        return try groom.applyingSolvedGuides(tips, on: mesh)
    }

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

// All distances in the head frame are fractions of chin-to-crown height.
// Keep the existing cage, facial keys, skin weights and corner IDs.
struct NaturalStudy {
  typealias V = SIMD3<Double>
  let amount: Double
  let bare: Bool
  let fine: Bool

  @inline(__always) func ramp(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
  }
  @inline(__always) func bell(_ x: Double) -> Double { exp(-x * x) }

  func point(_ q: V, brow: Bool, ball: Bool) -> V {
    let s = q.x < 0 ? -1.0 : 1.0
    let x = abs(q.x)
    let y = q.y
    let z = q.z
    guard y > -0.03, y < 0.85, z > -0.04, x < 0.37 else { return q }
    func hill(_ a: Double, _ b: Double, _ w: Double, _ h: Double) -> Double {
      bell((x - a) / w) * bell((y - b) / h)
    }
    let mask =
      ramp(-0.03, 0.065, y) * ramp(0.85, 0.68, y) * ramp(-0.04, 0.2, z) * ramp(0.37, 0.28, x)
    let lateral = ramp(0, 0.135, x)
    var dx = 0.0
    var dy = 0.0
    var dz = 0.0
    // Mandible, mental pad, cheek plane and the hollow below the zygomatic arch.
    dx -= 0.001 * hill(0.215, 0.197, 0.126, 0.129) * lateral
    dx -= 0.002 * hill(0.19, 0.069, 0.136, 0.075) * lateral
    dy += 0.050 * hill(0, 0.009, 0.219, 0.127)
    dz -= 0.002 * hill(0, 0.074, 0.075, 0.055)
    dz -= 0.012 * hill(0, 0.150, 0.058, 0.023)
    let malar = hill(0.177, 0.379, 0.094, 0.076)
    dz += 0.012 * malar + 0.006 * hill(0.212, 0.283, 0.068, 0.059)
    dz += 0.005 * hill(0.104, 0.312, 0.042, 0.074)
    dz -= 0.002 * hill(0.112 - 0.56 * (y - 0.249), 0.305, 0.018, 0.055)
    // Muzzle, philtrum, cupid's bow, central tubercle and tapered commissures.
    let a = x / 0.096
    let lip = hill(0, 0.222, 0.109, 0.063)
    dx += 0.205 * x * lip
    dy +=
      lip
      * (0.305 * (y - 0.222) + ramp(0.213, 0.245, y)
        * (0.005 * bell((a - 0.29) / 0.25) - 0.002 * bell(a / 0.2)))
    dy -= 0.0035 * hill(0, 0.222, 0.022, 0.013)
    dy += 0.003 * hill(0.087, 0.226, 0.042, 0.043)
    dz += 0.014 * lip + 0.013 * hill(0, 0.207, 0.057, 0.015)
    dz += 0.008 * hill(0.015, 0.238, 0.042, 0.013)
    dz -= 0.003 * hill(0.09, 0.223, 0.018, 0.012)
    dz += 0.003 * hill(0.018, 0.278, 0.009, 0.036) - 0.004 * hill(0, 0.283, 0.011, 0.035)
    // Bridge and radix. Carve the nares into the underside and retain a raised alar rim.
    dz -= 0.024 * hill(0, 0.507, 0.055, 0.077)
    dz -= 0.011 * hill(0.05, 0.439, 0.028, 0.061)
    dz -= 0.018 * hill(0, 0.387, 0.053, 0.052)
    let wing = hill(0.050, 0.363, 0.025, 0.024)
    dx += 0.009 * wing
    dz += 0.016 * wing - 0.009 * hill(0.072, 0.361, 0.015, 0.029)
    let nostril = hill(0.029, 0.346 + 0.15 * (x - 0.029), 0.015, 0.010)
    dz -= 0.014 * nostril
    dy += 0.004 * nostril + 0.003 * hill(0, 0.376, 0.049, 0.031)
    dy -= 0.004 * hill(0, 0.343, 0.015, 0.019)
    // A single warp moves the eye and its rim together. Preserve the moving lid boundary.
    let orbital = hill(0.142, 0.499, 0.096, 0.077)
    let e = (x - 0.142) / 0.055
    dx += (0.31 * (x - 0.142) - 0.009) * orbital
    dy += (0.008 * e + 0.048 * (y - 0.5)) * orbital
    dz += 0.024 * orbital
    let v = y - 0.500
    let h = sqrt(max(0, 1 - 0.93 * e * e))
    if ball {
      // Separate the optical disc from the margins of the eyelids.
      let rim = ramp(0.052, 0.033, hypot(x - 0.141, y - 0.50))
      dx -= 0.396 * (x - 0.141) * rim
      dy -= (0.08 * v + 0.008 * e - 0.002) * rim
      dz += (0.002 - 0.003 * e) * rim
    } else {
      let edge = ramp(1.15, 0.83, abs(e))
      let outer = max(0, e)
      let arc = 0.023 * h + 0.004
      dz +=
        edge
        * (0.005 * bell((v - arc) / 0.006) - 0.007 * bell((v - arc - 0.012) / 0.006) + 0.004
          * bell((v + 0.025 * h) / 0.006) - 0.002 * bell((v + 0.038 * h) / 0.006))
      dy +=
        edge * (0.0005 - 0.004 * e) * bell((v - 0.020) / 0.017) - 0.002 * outer
        * bell((v + 0.018) / 0.015) * edge
    }
    dz -= 0.006 * hill(0.138, 0.553, 0.066, 0.020)
    dz -= 0.003 * hill(0.146, 0.440, 0.066, 0.014)
    dz -= 0.008 * hill(0.081, 0.470, 0.034, 0.034)
    dz -= 0.016 * hill(0.112, 0.593, 0.129, 0.047)
    if brow {
      dz += 0.006
      let t = min(1, max(0, (x - 0.063) / 0.18))
      let center = 0.604 + 0.017 * sin(2.7 * t) - 0.010 * t * t
      dy += 0.006 * sin(t * 3.25) - 0.019 * t * t - 0.034 - 0.1 * (y - center)
    }
    let result = V(s * dx, dy, dz) * amount
    return q + result * mask
  }

  func shaped(_ points: [V], on mesh: MeshHandle, chin: Double, unit: Double) -> [V] {
    let origin = V(0, chin, 0)
    var brow = Set<UInt64>()
    var ball = Set<UInt64>()
    let corners = mesh.corners
    for f in mesh.faces where f.materialSlot == 10 || [5, 8, 9].contains(f.materialSlot) {
      for j in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
        if f.materialSlot == 10 {
          brow.insert(corners[j].vertexID)
        } else {
          ball.insert(corners[j].vertexID)
        }
      }
    }
    let records = mesh.vertices
    var shaped = points.indices.map { i -> V in
      guard points[i].y > chin - 0.03 * unit else { return points[i] }
      let q = (points[i] - origin) / unit
      let id = records[i].id
      var value = point(q, brow: brow.contains(id), ball: ball.contains(id))
      if abs(q.x) > 0.285 && q.z < 0.10 && q.z > -0.13 {
        let gate =
          ramp(0.285, 0.345, abs(q.x)) * ramp(0.29, 0.405, q.y) * ramp(0.63, 0.538, q.y)
          * ramp(-0.13, -0.085, q.z) * ramp(0.1, 0.04, q.z)
        let sign = q.x < 0 ? -1.0 : 1
        let lift = 0.014 * bell((q.y - 0.475) / 0.04) * bell((q.z + 0.023) / 0.03)
        value +=
          V(
            sign * (-0.019 + 0.06 * (q.y - 0.45) + 0.4 * lift), 0.010 + 0.12 * (q.y - 0.456),
            0.009 + 0.11 * q.z) * gate
      }
      if bare {
        let c = V(0, 0.625, -0.045)
        let r = V(0.325, 0.372, 0.425)
        let v = (q - c) / r
        let l = simd_length(v)
        let blend =
          amount * max(ramp(0.584, 0.73, q.y), ramp(-0.045, -0.26, q.z) * ramp(0.20, 0.43, q.y))
        if l > 1 { value -= (q - c) * ((1 - 1 / l) * blend) }
      }
      return value == q ? points[i] : value * unit + origin
    }
    let indices = Dictionary(
      uniqueKeysWithValues: records.enumerated().map { ($0.element.id, $0.offset) })
    var ring = [[Int]](repeating: [], count: records.count)
    for f in mesh.faces where f.materialSlot < 2 {
      let b = Int(f.cornerStart)
      let n = Int(f.cornerCount)
      for j in 0..<n {
        let k = indices[corners[b + j].vertexID]!
        if points[k].y > chin - 0.05 * unit {
          ring[k].append(indices[corners[b + (j + 1) % n].vertexID]!)
        }
      }
    }
    var strengths = [(Int, Double)]()
    for i in points.indices where ring[i].count >= 3 {
      let p = (points[i] - origin) / unit
      let x = abs(p.x)
      let y = p.y
      let protect =
        ramp(0.216, 0.283, x) + ramp(0.595, 0.69, y) + ramp(0.20, 0.135, y) + ramp(0.136, 0.21, x)
        * ramp(0.48, 0.390, y)
      let t =
        ramp(-0.04, 0.075, y)
        * min(1, protect + 0.083 * bell((y - 0.371) / 0.043) * bell(x / 0.092)) * amount
      if t > 0 { strengths.append((i, t * 0.43)) }
    }
    // Halving the edge spacing needs roughly four times as many relaxation passes.
    // Over-relaxing the coarse ring collapses the narrow inner ear.
    for _ in 0..<(fine ? 10 : 3) {
      let from = shaped
      for (i, t) in strengths {
        let mean = ring[i].reduce(V.zero) { $0 + from[$1] } / Double(ring[i].count)
        shaped[i] += t * (mean - from[i])
      }
    }
    return shaped
  }
}
enum StudioPaint {
  typealias V = SIMD3<Double>
  static let palette = Result { try layers() }
  static func paint(
    _ scene: inout DocumentSnapshot, data: MeshObjectData, mesh: MeshHandle, origin: V,
    unit: Double, bare: Bool
  ) throws {
    // The natural cage has a stable part order, including the painted cap.
    guard data.materialSlots.count > 10, let sid = data.materialSlots[0],
      var skin = scene.materials[sid], let layer = skin.baseColorTexture?.uvLayerID,
      var uv = mesh.uvCoordinates(layerID: layer)
    else { throw PolyCoreError.invalidOperation("Missing complexion.") }
    let positions = Dictionary(
      uniqueKeysWithValues: mesh.vertices.map { ($0.id, (V(pgVec3d: $0.position) - origin) / unit) }
    )
    let corners = mesh.corners
    for f in mesh.faces where f.materialSlot == 0 || f.materialSlot == 6 {
      for j in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
        guard let p = positions[corners[j].vertexID] else { continue }
        uv[j] = SIMD2<Float>(Float(0.5 + p.x / 0.8), Float(1 - max(0, min(p.y, p.z * 6)) / 0.8))
      }
    }
    scene.meshes[data.meshID] = try mesh.replacingUVLayer(layer, coordinates: uv)
    let (tint, bump, gloss) = try palette.get()
    for m in [tint, bump, gloss] { scene.images[m.id] = m }
    func bind(_ m: ImageResource) -> TextureBinding {
      TextureBinding(imageID: m.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: layer)
    }
    skin.baseColorTexture = bind(tint)
    skin.normalTexture = bind(bump)
    skin.metallicRoughnessTexture = bind(gloss)
    skin.roughnessFactor = 0.60
    skin.normalScale = 0.54
    skin.baseColorFactor *= SIMD4(0.94, 0.95, 1.15, 1)
    scene.materials[sid] = skin
    if bare, let k = data.materialSlots[1], let name = scene.materials[k]?.name {
      var scalp = skin.copied(id: k, name: name)
      scalp.normalTexture = nil
      scalp.baseColorTexture = nil
      scalp.metallicRoughnessTexture = nil
      scene.materials[k] = scalp
    }
    // The natural sculpt uses fine pigments on the deforming skin instead
    // of the coarse arc. Keep the old selectable mesh and all of its keys.
    if let k = data.materialSlots[10] {
      scene.materials[k]?.baseColorFactor.w = 0
      scene.materials[k]?.alphaMode = .mask(cutoff: 0.5)
    }
    if let k = data.materialSlots[6], var lip = scene.materials[k] {
      lip.baseColorFactor = skin.baseColorFactor
      lip.baseColorTexture = bind(tint)
      lip.normalTexture = bind(bump)
      lip.normalScale = 0.59
      lip.roughnessFactor = 0.32
      lip.clearcoatFactor = 0.09
      lip.clearcoatRoughness = 0.28
      scene.materials[k] = lip
    }
    if let k = data.materialSlots[8] {
      scene.materials[k]?.baseColorFactor *= SIMD4(0.43, 0.42, 0.45, 1)
    }
    for slot in [5, 9] {
      if let k = data.materialSlots[slot] {
        scene.materials[k]?.roughnessFactor = 0.078
        scene.materials[k]?.clearcoatRoughness = 0.036
      }
    }
    if let k = data.materialSlots[5] {
      scene.materials[k]?.baseColorFactor *= SIMD4(1.3, 0.53, 0.69, 1)
    }
  }
  // The portrait atlas is immutable and shared between drafts.
  static func layers() throws -> (ImageResource, ImageResource, ImageResource) {
    let n = 1024
    var rgba = Array(repeating: UInt8(255), count: n * n * 4)
    var normal = rgba
    var spec = rgba
    var rng: UInt64 = 730121
    func rnd() -> Double {
      rng = rng &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Double(rng >> 40) / 16_777_216
    }
    func b(_ x: Double) -> Double { exp(-x * x) }
    func smooth(_ a: Double, _ t: Double, _ x: Double) -> Double {
      let f = min(1, max(0, (x - a) / (t - a)))
      return f * f * (3 - 2 * f)
    }
    func byte(_ c: Double) -> UInt8 { UInt8(max(0, min(255, c))) }
    func color(_ c: Double) -> UInt8 { byte(255 * sqrt(max(0, c))) }
    var stain = Array(repeating: 0.0, count: n * n)
    func dot(_ x: Double, _ y: Double, _ rad: Double, _ value: Double) {
      let px = (x / 0.8 + 0.5) * Double(n) - 0.5
      let py = (1 - y / 0.8) * Double(n) - 0.5
      let radius = rad * Double(n) / 0.8
      let r = Int(2 * radius) + 1
      for j in Int(py) - r...Int(py) + r where j >= 0 && j < n {
        for i in Int(px) - r...Int(px) + r where i >= 0 && i < n {
          let t = value * b((Double(i) - px) / radius) * b((Double(j) - py) / radius)
          stain[j * n + i] = 1 - (1 - stain[j * n + i]) * (1 - t)
        }
      }
    }
    for _ in 0..<3900 {
      let x = 0.56 * (rnd() - 0.5)
      let y = 0.42 + (rnd() + rnd() - 1) * 0.146
      dot(x, y, 0.00036 + pow(rnd(), 3) * 0.00145, 0.03 + 0.255 * rnd())
    }
    for side in [-1.0, 1.0] {
      for _ in 0..<540 {
        let t = rnd()
        let d = rnd()
        let slope = rnd()
        let x = 0.061 + 0.163 * t + 0.017 * (rnd() - 0.5)
        let arch = 0.571 + 0.023 * sin(t * 3.27) - 0.014 * t * t
        let y = arch - (0.009 + 0.013 * d) * (1 - 0.68 * t)
        let end = arch + 0.014 * (1 - t) - 0.021 * t * t + 0.012 * (rnd() - 0.5)
        let len = 0.003 + 0.03 * t + 0.017 * slope
        for j in 0...40 {
          let f = Double(j) / 40
          dot(
            side * (x + len * f), y + (end - y) * f + 0.005 * sin(f * 3.14), 0.00068 - 0.00032 * f,
            0.28 * (1 - 0.62 * f))
        }
      }
    }
    for j in 0..<n {
      let y = 0.8 * (1 - (Double(j) + 0.5) / Double(n))
      for i in 0..<n {
        let x = abs((Double(i) + 0.5) / Double(n) - 0.5) * 0.8
        let k = 4 * (j * n + i)
        normal[k] = 128
        normal[k + 1] = 128
        guard x < 0.316, y > 0.038, y < 0.79 else { continue }
        func patch(_ a: Double, _ d: Double, _ w: Double, _ h: Double) -> Double {
          b((x - a) / w) * b((y - d) / h)
        }
        let fade = smooth(0.315, 0.244, x) * smooth(0.039, 0.12, y) * smooth(0.79, 0.68, y)
        let e = (x - 0.133) / 0.069
        let h = sqrt(max(0, 1 - e * e))
        let mask = smooth(1.12, 0.80, abs(e))
        let middle = 0.5 + 0.007 * e
        let socket = patch(0.132, 0.509, 0.095, 0.054)
        let crease = b((y - middle - 0.032 * h - 0.009) / 0.004) * mask
        let lower = b((y - middle + 0.022 * h + 0.014) / 0.004) * mask
        let water = b((y - middle + 0.021 * h) / 0.005) * mask
        let lash = b((y - middle - 0.021 * h) / 0.006) * mask
        let tear = patch(0.08, 0.49, 0.020, 0.012)
        let cheek = patch(0.192, 0.378, 0.083, 0.059)
        let wing = patch(0.042, 0.364, 0.044, 0.035)
        let ala = patch(0.071, 0.36, 0.009, 0.022)
        let hole = patch(0.030, 0.35 + 0.12 * (x - 0.030), 0.016, 0.0075)
        let a = x / 0.103
        let al = sqrt(max(0, 1 - a * a))
        let line = 0.224 + 0.004 * a * a - 0.004 * b(x / 0.020)
        let high = 0.249 + 0.007 * b((a - 0.31) / 0.25) - 0.022 * a * a * a
        let low = 0.226 - 0.039 * al
        let vermilion =
          smooth(0.112, 0.090, x) * smooth(high + 0.011, high - 0.006, y)
          * smooth(low - 0.010, low + 0.006, y)
        let seam = patch(0.037, line, 0.064, 0.006)
        let corner = patch(0.099, 0.228, 0.017, 0.010)
        let ridge = sin(1960 * x + 1.9 * sin(489 * x) + 160 * y)
        let mottle = 0.036 * sin(x * 521 + sin(y * 249) * 3) * cos(y * 601 + sin(x * 122) * 2)
        let grain = rnd() - 0.5
        var tone =
          0.94 + 0.135 * grain + mottle - 0.205 * socket - 0.17 * crease - 0.045 * lower - 0.12
          * water
        tone *= (1 - 0.58 * lash) * (1 - 0.95 * hole) * (1 - 0.25 * ala) * (1 - 0.47 * corner)
        let flush =
          0.22 * cheek + 0.14 * wing + 0.20 * socket + 0.11 * water + 0.06 * tear + 0.10
          * patch(0.084, 0.22, 0.069, 0.055)
        var base = V(1, 1 - flush, 1 - flush * 0.64) * tone
        let rose =
          V(0.78, 0.355, 0.46)
          * (0.87 + 0.14 * grain + 0.032 * ridge - 0.09 * smooth(0.222, 0.235, y))
        base += (rose - base) * vermilion
        base *= 1 - 0.64 * seam
        let mark = stain[k / 4]
        let brow = patch(0.14, 0.581, 0.083, 0.021)
        base *= 1 - 0.70 * brow
        base = base * (1 - mark) + V(0.028, 0.012, 0.009) * mark
        let col = V(repeating: 1) + (base - V(repeating: 1)) * fade
        rgba[k] = color(col.x)
        rgba[k + 1] = color(col.y)
        rgba[k + 2] = color(col.z)
        normal[k] = byte(128 + (42 * grain + 10 * ridge * vermilion) * fade)
        normal[k + 1] = byte(128 + 40 * (rnd() - 0.5) * fade)
        spec[k + 1] = byte(255 * (1 - fade * (0.21 + 0.24 * wing + 0.25 * water + 0.1 * grain)))
      }
    }
    func map(_ bytes: [UInt8], _ name: String, _ srgb: Bool) throws -> ImageResource {
      let png = try MeshHandle.encodeRGBA8ToPNG(
        rgba8: Data(bytes), width: n, height: n, isSRGB: srgb
      ).get()
      return ImageResource(name: name, format: .png, width: n, height: n, encodedBytes: png)
    }
    return (
      try map(rgba, "Rose and umber", true), try map(normal, "Pores", false),
      try map(spec, "Moisture", false)
    )
  }
}

/// Depth of the bare rest mesh across the brow band. Recovering it from the
/// mesh keeps Save As, undo and legacy packages independent of editor state.
public struct StudioCranialDepth: Sendable {
    public static let range = 184.0...210.0
    public let millimeters: Double
    private let rear: Double
    fileprivate let chin: Double
    private let body: ObjectID
    fileprivate let hair: ObjectID

    public init?(in scene: DocumentSnapshot, person: ObjectID) {
        // The field is calibrated for the Iona portrait and its fitted ribbon
        // topology. Never guess from an object's display name or move a garment.
        guard let actor = scene.objects[person], let figure = actor.figure,
              abs(figure.height * figure.head - 0.2408) < 0.000001,
              let data = actor.kind.meshData, let binding = data.skinBinding,
              scene.skeletons[binding.skeletonID]?.carrier?.objectID == person,
              let mesh = scene.meshes[data.meshID], Self.supportsDepth(mesh),
              ["Jaw contour", "Nose projection", "Lip projection"].allSatisfy({ label in
                  data.shapeKeys.filter { $0.name == label }.count == 1
              }) else { return nil }
        let caps = scene.objects.values.filter { part in
            guard part.id != person, part.garment == nil, let cap = part.kind.meshData,
                  let skin = cap.skinBinding, skin.skeletonID == binding.skeletonID,
                  skin.vertexWeights.count == 791996 else { return false }
            return scene.meshes[cap.meshID]?.vertexCount == skin.vertexWeights.count
        }
        guard caps.count == 1, let cap = caps.first else { return nil }
        let origin = figure.height * (1 - figure.head)
        var back = -Double.infinity, front = -Double.infinity
        for v in mesh.vertices where abs((v.position.y - origin) * 1000 - 140) < 10 {
            back = max(back, -v.position.z * 1000)
            front = max(front, v.position.z * 1000)
        }
        let depth = back + front
        guard (82...120).contains(back), (94...100).contains(front),
              (Self.range.lowerBound - 1e-8...Self.range.upperBound + 1e-8).contains(depth) else { return nil }
        millimeters = min(Self.range.upperBound, max(Self.range.lowerBound, depth))
        rear = back
        chin = origin
        body = person
        hair = cap.id
    }

    /// Temporary inspection overlays. Keep the animated head, brow hairs,
    /// optics, light rig and shot intact. Never replace a shared material.
    public static func inspection(in scene: DocumentSnapshot, person: ObjectID,
                                  hideHair: Bool, clay: Bool) throws -> DocumentSnapshot {
        guard hideHair || clay else { return scene }
        guard let portrait = Self(in: scene, person: person), var actor = scene.objects[person],
              var body = actor.kind.meshData else {
            throw PolyCoreError.invalidOperation("Choose a fitted scene portrait with its own hair.")
        }
        var copy = scene
        if hideHair {
            copy.objects[portrait.hair]?.renderVisible = false
            copy.objects[portrait.hair]?.viewportVisible = false
        }
        if clay {
            // Bind only the calibrated skin, scalp and lip slots on this body.
            // The original materials and any other users remain unchanged.
            guard body.materialSlots.indices.contains(6), [0, 1, 6].allSatisfy({ body.materialSlots[$0] != nil }) else {
                throw PolyCoreError.invalidOperation("This head is missing its skin, scalp or lip material.")
            }
            let surface = MaterialResource(name: "Portrait inspection", baseColorFactor: [0.48, 0.42, 0.36, 1],
                                           roughnessFactor: 0.84)
            copy.materials[surface.id] = surface
            for slot in [0, 1, 6] { body.materialSlots[slot] = surface.id }
            actor.kind = .mesh(body)
            copy.objects[person] = actor
        }
        return copy
    }

    // The calibrated head can carry the strand brows alone, or brows and
    // two cornea/tear pairs. Reject any cross-group faces or attachments
    // inside the rear cranial displacement field.
    private static func supportsDepth(_ mesh: MeshHandle) -> Bool {
        let original = 39_170
        if mesh.vertexCount == original { return true }
        let brows = 960 * 18, browFaces = 960 * 30
        let cap = 1 + 72 * 12, capFaces = 72 * 23
        let optics = mesh.vertexCount - original - brows
        // Support both the original lower strip and the continuous lid rim.
        let tears = optics == 0 ? 0 : optics / 2 - cap
        let tearFaces = (tears - 2) * 2
        guard optics == 0 || (optics.isMultiple(of: 2) && [57*8+2, 58*14+2].contains(tears)) else { return false }
        let count = browFaces + (optics == 0 ? 0 : 2 * (capFaces + tearFaces))
        guard mesh.faceCount > count else { return false }
        let vertices = mesh.vertices
        var group = [UInt64: Int]()
        for (i, v) in vertices.dropFirst(original).enumerated() {
            guard v.position.z > 0 else { return false }
            if i < brows { group[v.id] = 1 }
            else {
                let eye = (i - brows) / (cap + tears)
                let lens = (i - brows) % (cap + tears) < cap
                group[v.id] = 2 + eye * 2 + (lens ? 0 : 1)
            }
        }
        let corners = mesh.corners
        let start = mesh.faceCount - count
        for (i, f) in mesh.faces.enumerated() {
            let j = i - start
            let expected: Int
            if j < 0 { expected = 0 }
            else if j < browFaces {
                guard f.cornerCount == 3, (14...18).contains(f.materialSlot) else { return false }
                expected = 1
            } else {
                let eye = (j - browFaces) / (capFaces + tearFaces)
                let lens = (j - browFaces) % (capFaces + tearFaces) < capFaces
                guard f.cornerCount == 3, f.materialSlot == (lens ? 19 : 20) else { return false }
                expected = 2 + eye * 2 + (lens ? 0 : 1)
            }
            for c in f.cornerStart..<(f.cornerStart + f.cornerCount) {
                if (group[corners[Int(c)].vertexID] ?? 0) != expected { return false }
            }
        }
        return true
    }

    public func edit(in scene: DocumentSnapshot, to target: Double) throws -> DocumentCommand {
        guard Self.range.contains(target), let actual = Self(in: scene, person: body),
              actual.hair == hair, actual.millimeters == millimeters, actual.rear == rear, actual.chin == chin else {
            throw PolyCoreError.invalidOperation("Review the current portrait and choose a cranial depth from 184 to 210 mm.")
        }
        for id in [body, hair] {
            guard !scene.effectiveLocked(objectID: id) else { throw PolyCoreError.objectLocked(id) }
            guard let mesh = scene.objects[id]?.kind.meshData?.meshID, scene.objectsUsingMesh(mesh).count == 1 else {
                throw PolyCoreError.invalidOperation("Make the head and fitted hair meshes unique before changing cranial depth.")
            }
        }
        // Translate in f(r) = r - 30²/r, where r is distance behind the
        // protected region. Its inverse has a smooth join at the boundary,
        // stays monotone and composes without accumulating repeated falloff.
        func coordinate(_ r: Double) -> Double { r - 900 / r }
        let delta = coordinate(rear - 29 + (target - millimeters)) - coordinate(rear - 29)
        func smooth(_ lo: Double, _ hi: Double, _ y: Double) -> Double {
            let t = min(1, max(0, (y - lo) / (hi - lo)))
            return t * t * (3 - 2 * t)
        }
        func moved(_ p: SIMD3<Double>, strands: Bool) -> SIMD3<Double> {
            let y = (p.y - chin) * 1000
            let neck = smooth(33, 97, y)
            let fade = strands ? smooth(-133, 65, y) : neck
            let start = 29 - 46 * smooth(169, 240, y) + (strands ? 41 * (1 - neck) : 0)
            let r = -p.z * 1000 - start
            guard fade > 0, r > 1e-9 else { return p }
            let s = coordinate(r) + fade * delta
            let h = sqrt(s * s + 3600)
            let moved = s < 0 ? 1800 / (h - s) : (h + s) / 2
            return SIMD3(p.x, p.y, -(start + moved) / 1000)
        }
        let label = "Adjust cranial depth"
        var edits = [DocumentCommand]()
        for id in [body, hair] {
            try Task.checkCancellation()
            guard let key = scene.objects[id]?.kind.meshData?.meshID, let mesh = scene.meshes[key],
                  let next = mesh.deformed(to: mesh.vertices.map { moved(SIMD3(pgVec3d: $0.position), strands: id == hair) }),
                  next.vertexCount == mesh.vertexCount, next.faceCount == mesh.faceCount,
                  next.corners.elementsEqual(mesh.corners, by: { $0.vertexID == $1.vertexID }) else {
                throw PolyCoreError.invalidOperation("Cannot adjust depth without changing the portrait topology.")
            }
            edits.append(.replaceMesh(meshID: key, newMesh: next, label: label))
        }
        return .batch(commands: edits, label: label)
    }
}

/// Relative offsets from a saved Iona portrait, independent of the four photo-fit keys.
/// Values travel with the body. Ordinary mesh, texture and material commands make the
/// result visible even in renderers that know nothing about the portrait editor.
public struct StudioPortraitAppearance: Equatable, Sendable {
    public var age: Double
    public var skinTone: Double
    public var lipTint: Double
    public var lipGloss: Double
    public let hasLipFinish: Bool
    private static let tintKey = "Studio.LipTint"
    private static let glossKey = "Studio.LipGloss"
    /// Linear RGB on the paired iris surfaces. No extra stored appearance property.
    public var irisColor: SIMD3<Double>?

    /// A single editable sRGB multiplier along the V coordinate shared by
    /// the fitted undercoat and the moving guide tubes. White keeps the dye beneath.
    public struct Tint: Equatable, Sendable {
        public var roots = SIMD3<UInt8>(repeating: 255)
        public var tips = SIMD3<UInt8>(repeating: 255)
        public init() {}

        private static let width = 8, height = 256

        private static func id(_ host: ObjectID) -> ImageID {
            var bytes = host.rawValue.uuid
            bytes.0 ^= 0xdb
            bytes.1 ^= 0x5b
            return ImageID(rawValue: UUID(uuid: bytes))
        }

        private static func title(_ hash: String) -> String { "Studio strand tint • " + hash.prefix(16) }

        private static func binding(_ id: ImageID) -> TextureBinding {
            TextureBinding(imageID: id, wrapS: .clampToEdge, wrapT: .clampToEdge)
        }

        fileprivate static func read(_ scene: DocumentSnapshot, host: ObjectID) -> Self? {
            let map = id(host)
            guard let slots = scene.objects[host]?.kind.meshData?.materialSlots, !slots.isEmpty,
                  let first = slots[0], let sample = scene.materials[first] else { return nil }
            let bound = sample.baseColorTexture != nil
            // All layers must still be independent and identically mapped.
            let expected = bound ? binding(map) : nil
            var users = Set<MaterialID>()
            for slot in slots {
                guard let slot, users.insert(slot).inserted, let m = scene.materials[slot],
                      m.hairRoughness > 0, m.shaderGraph == nil, m.realSize == nil,
                      m.baseColorTexture == expected, scene.objectsUsingMaterial(slot) == [host],
                      m.allTextureBindings.filter({ $0.imageID == map }).count == (bound ? 1 : 0),
                      !m.allTextureBindings.contains(where: { $0.udimTiles?.values.contains(map) == true })
                else { return nil }
            }
            guard let image = scene.images[map] else { return bound ? nil : Self() }
            guard image.name == title(image.sha256), !image.isMissingOrCorrupt,
                  image.width == width, image.height == height,
                  Set(scene.materialsUsingImage(map)).isSubset(of: users),
                  scene.environment.hdriImageID != map,
                  !scene.referencePictures.contains(where: { $0.imageID == map }),
                  let decoded = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true),
                  decoded.width == width, decoded.height == height else { return nil }
            let b = decoded.bytes
            var tint = Self()
            tint.roots = SIMD3(b[0], b[1], b[2])
            tint.tips = SIMD3(b[b.count-4], b[b.count-3], b[b.count-2])
            guard b == tint.pixels() else { return nil }
            return bound ? tint : Self()
        }

        private func pixels() -> [UInt8] {
            var bytes = [UInt8]()
            bytes.reserveCapacity(Self.width * Self.height * 4)
            let a = SIMD3<Float>(roots) / 255, b = SIMD3<Float>(tips) / 255
            for row in 0..<Self.height {
                // V is zero at the root. Hold the root color through the
                // part, then blend in linear light for a soft transition.
                let t = min(1, max(0, (Float(row) / Float(Self.height - 1) - 0.04) / 0.82))
                let w = t * t * (3 - 2 * t)
                var rgba: [UInt8] = [0, 0, 0, 255]
                for c in 0..<3 {
                    let x = ColorService.sRGBToLinear(a[c]), y = ColorService.sRGBToLinear(b[c])
                    rgba[c] = ColorService.linearToSRGB8(x + (y - x) * w)
                }
                for _ in 0..<Self.width { bytes.append(contentsOf: rgba) }
            }
            return bytes
        }

        fileprivate func install(in scene: DocumentSnapshot, host: ObjectID,
                                 edits: inout [DocumentCommand]) throws -> TextureBinding? {
            if self == Self() { return nil }
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels()), width: Self.width,
                                                      height: Self.height, isSRGB: true).get()
            let map = Self.id(host), hash = ImageResource.computeSHA256Hex(png)
            let image = ImageResource(id: map, name: Self.title(hash), sha256: hash, format: .png,
                                      width: Self.width, height: Self.height, encodedBytes: png)
            if scene.images[map] == nil { edits.append(.addImage(image: image)) }
            else if scene.images[map]?.sha256 != hash { edits.append(.relinkImage(imageID: map, newImage: image)) }
            return Self.binding(map)
        }
    }

    public struct Strands: Equatable, Sendable {
        public let guideCount: Int
        public let maxChildren: Int
        public var children: Int
        public var clump: Double
        public var flyaways: Double
        public var luster: Double
        public var tint: Tint?

        public var count: Int { guideCount * (1 + children) }
    }
    public var strands: Strands?
    private static let lusterKey = "Studio.HairLuster"
    public static let range = -1.0...1.0
    private static let ageKey = "Studio.Age"
    private static let toneKey = "Studio.SkinTone"

    public init(in scene: DocumentSnapshot, person: ObjectID) {
        func read(_ key: String) -> Double {
            scene.propertyAnimation?.custom.first { $0.path == CustomProperty(objectID: person, key: key, value: 0).path }?.value ?? 0
        }
        age = read(Self.ageKey)
        skinTone = read(Self.toneKey)
        lipTint = read(Self.tintKey)
        lipGloss = read(Self.glossKey)
        hasLipFinish = Self.canFinishLips(in: scene, person: person)
        if let depth = StudioCranialDepth(in: scene, person: person),
           let groom = scene.grooms[depth.hair], groom.segmentCount > 0,
           let data = scene.objects[depth.hair]?.kind.meshData,
           data.materialSlots.indices.contains(Int(groom.materialSlot)),
           let slot = data.materialSlots[Int(groom.materialSlot)],
           let m = scene.materials[slot], m.hairRoughness > 0 {
            let cost = groom.segmentCount / (1 + groom.children)
            strands = Strands(guideCount: groom.guides.count, maxChildren: min(16, 500_000 / cost - 1),
                              children: groom.children, clump: Double(groom.clump),
                              flyaways: Double(groom.shape.frizz), luster: read(Self.lusterKey),
                              tint: Tint.read(scene, host: depth.hair))
        }
        if let material = Self.iris(in: scene, person: person) {
            let color = material.baseColorFactor
            irisColor = SIMD3(color.x, color.y, color.z)
        }
    }

    // The dedicated lip atlas carries the grooves. Leave it bound, even
    // when a complexion edit in the same transaction rebuilds the face.
    private static func canFinishLips(in scene: DocumentSnapshot, person: ObjectID) -> Bool {
        guard let body = scene.objects[person]?.kind.meshData, body.materialSlots.count >= 13,
              let id = body.materialSlots[6], let m = scene.materials[id],
              let skin = body.materialSlots[0], let image = m.baseColorTexture?.imageID,
              image != scene.materials[skin]?.baseColorTexture?.imageID,
              m.shaderGraph == nil, m.normalTexture != nil,
              m.roughnessFactor > 0, m.roughnessFactor < 1,
              (0..<3).allSatisfy({ m.baseColorFactor[$0] > 0 && m.baseColorFactor[$0] < 1 }),
              scene.objectsUsingMaterial(id) == [person], body.materialSlots.filter({ $0 == id }).count == 1
        else { return false }
        let channels: Set<AnimatedChannel> = [.baseRed, .baseGreen, .baseBlue, .roughness]
        func driven(_ path: AnimatedPath) -> Bool { path.owner == id.rawValue && channels.contains(path.channel) }
        guard let animation = scene.propertyAnimation else { return true }
        return !animation.curves.contains { driven($0.target) } && !animation.drivers.contains { driven($0.target) }
    }

    private static func scatter(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        rgb * 0.83 + SIMD3(0.018, 0.018, 0.017)
    }

    // Recognize the optical pass by its paired stroma maps and calibrated response.
    // Never replace a hand-wired emission, animated color or shared eye material.
    private static func iris(in scene: DocumentSnapshot, person: ObjectID) -> MaterialResource? {
        guard let body = scene.objects[person]?.kind.meshData, body.materialSlots.count >= 21,
              body.shapeKeys.contains(where: { $0.name == "Iris scale" }),
              let id = body.materialSlots[5], let m = scene.materials[id],
              m.shaderGraph == nil, m.baseColorTexture != nil, m.baseColorTexture == m.emissiveTexture,
              scene.objectsUsingMaterial(id) == [person], body.materialSlots.filter({ $0 == id }).count == 1
        else { return nil }
        let c = m.baseColorFactor
        guard simd_length(m.emissiveFactor - scatter(SIMD3(c.x, c.y, c.z))) < 1e-7 else { return nil }
        let channels: Set<AnimatedChannel> = [.baseRed, .baseGreen, .baseBlue, .emissionRed, .emissionGreen, .emissionBlue]
        func drivesColor(_ path: AnimatedPath) -> Bool { path.owner == id.rawValue && channels.contains(path.channel) }
        if let animation = scene.propertyAnimation,
           animation.curves.contains(where: { drivesColor($0.target) })
            || animation.drivers.contains(where: { drivesColor($0.target) }) { return nil }
        return m
    }

    public static func reliefID(_ person: ObjectID) -> ShapeKeyID {
        var bytes = person.rawValue.uuid
        bytes.0 ^= 0xd5
        bytes.1 ^= 0xc8
        return ShapeKeyID(rawValue: UUID(uuid: bytes))
    }

    public func edit(in scene: DocumentSnapshot, person: ObjectID) throws -> DocumentCommand {
        let start = Self(in: scene, person: person)
        guard [age, skinTone, start.age, start.skinTone].allSatisfy(Self.range.contains) else {
            throw PolyCoreError.invalidOperation("Age and Skin Tone are relative values between −1 and 1.")
        }
        let lipsChanged = start.lipTint != lipTint || start.lipGloss != lipGloss
        if lipsChanged {
            guard start.hasLipFinish, [lipTint, lipGloss, start.lipTint, start.lipGloss].allSatisfy(Self.range.contains) else {
                throw PolyCoreError.invalidOperation("Use lip tint and gloss from −1 to 1 on an independent mapped lip material without color or roughness animation.")
            }
        }
        guard !scene.isReadOnly, !scene.effectiveLocked(objectID: person),
              let depth = StudioCranialDepth(in: scene, person: person),
              let body = scene.objects[person]?.kind.meshData, body.materialSlots.count >= 13,
              let mesh = scene.meshes[body.meshID], scene.objectsUsingMesh(body.meshID) == [person],
              let hair = scene.objects[depth.hair]?.kind.meshData else {
            throw PolyCoreError.invalidOperation("Choose an unlocked Iona portrait with its own mesh, skin and fitted hair.")
        }
        var edits: [DocumentCommand] = []
        var animation = scene.propertyAnimation ?? PropertyAnimation()
        let shine = strands?.luster ?? 0, priorShine = start.strands?.luster ?? 0
        if strands != start.strands {
            guard !scene.effectiveLocked(objectID: depth.hair) else { throw PolyCoreError.objectLocked(depth.hair) }
            guard let target = strands, let saved = start.strands, let groom = scene.grooms[depth.hair],
                  target.maxChildren == saved.maxChildren, target.guideCount == saved.guideCount,
                  (0...saved.maxChildren).contains(target.children), (0...1).contains(target.clump), (0...1).contains(target.flyaways),
                  Self.range.contains(shine), Self.range.contains(priorShine) else {
                throw PolyCoreError.invalidOperation("Use a supported strand portrait, a whole child count within the guide budget, grouping and flyaways from 0 to 1 and luster from −1 to 1.")
            }
            var form = groom.shape
            form.frizz = Float(target.flyaways)
            let next = try groom.configured(children: target.children, clump: Float(target.clump), materialSlot: groom.materialSlot, shape: form)
            if next != groom { edits.append(.setGroom(objectID: depth.hair, groom: next)) }
        }
        for (key, value, old) in [(Self.ageKey, age, start.age), (Self.toneKey, skinTone, start.skinTone),
                                  (Self.lusterKey, shine, priorShine),
                                  (Self.tintKey, lipTint, start.lipTint), (Self.glossKey, lipGloss, start.lipGloss)] where value != old {
            let property = CustomProperty(objectID: person, key: key, value: value)
            guard !animation.curves.contains(where: { $0.target == property.path }),
                  !animation.drivers.contains(where: { $0.target == property.path || $0.variables.values.contains(property.path) }) else {
                throw PolyCoreError.invalidOperation("Disconnect the keyed or driven appearance property before editing it.")
            }
            animation.custom.removeAll { $0.path == property.path }
            if value != 0 { animation.custom.append(property) }
        }
        if age != start.age || skinTone != start.skinTone || shine != priorShine || lipsChanged {
            edits.append(.setPropertyAnimation(animation.isEmpty ? nil : animation))
        }
        if irisColor != start.irisColor {
            guard let rgb = irisColor, (0..<3).allSatisfy({ (0...1).contains(rgb[$0]) }),
                  var iris = Self.iris(in: scene, person: person) else {
                throw PolyCoreError.invalidOperation("Use three linear color values from 0 to 1 and an independent, unanimated portrait iris with its original maps.")
            }
            iris.baseColorFactor = SIMD4(rgb, iris.baseColorFactor.w)
            iris.emissiveFactor = Self.scatter(rgb)
            edits.append(.updateMaterial(material: iris))
        }

        // Work in log odds, so moving either direction stays in gamut without
        // clipping the original channels or quantizing the material on each edit.
        func shift(_ v: Double, _ distance: Double) -> Double {
            guard distance != 0, v > 0, v < 1 else { return v }
            let u = v * exp(distance)
            return u / (1 - v + u)
        }
        func unique(_ id: MaterialID, _ owner: ObjectID) throws -> MaterialResource {
            guard let m = scene.materials[id], scene.objectsUsingMaterial(id) == [owner],
                  scene.objects[owner]?.kind.meshData?.materialSlots.filter({ $0 == id }).count == 1 else {
                throw PolyCoreError.invalidOperation("Make each portrait material unique before adjusting appearance.")
            }
            return m
        }

        var atlas: (was: ImageID, next: ImageID)?
        if age != start.age {
            guard !scene.effectiveLocked(objectID: depth.hair) else { throw PolyCoreError.objectLocked(depth.hair) }
            let key = Self.reliefID(person)
            let old = body.shapeKeys.first { $0.id == key }
            guard !body.shapeKeys.contains(where: \.isSolo),
                  old?.weight ?? 0 == start.age, old?.isMuted != true,
                  old == nil || (old?.range == Self.range && old?.name == "Portrait age"),
                  !body.faceControls.contains(where: { $0.links.contains { $0.shapeKeyID == key } }),
                  !scene.clips.values.contains(where: { $0.tracks.contains { $0.target == .shapeKeyWeight(person, key) } }),
                  !animation.curves.contains(where: { $0.target.owner == person.rawValue && $0.target.element == key.rawValue }),
                  !animation.drivers.contains(where: { $0.target.owner == person.rawValue && $0.target.element == key.rawValue }) else {
                throw PolyCoreError.invalidOperation("Restore the original Portrait age shape and disconnect animation before adjusting Age.")
            }
            if old != nil {
                edits.append(.setShapeKeyWeight(objectID: person, shapeKeyID: key, weight: age))
            } else {
                let deltas = Self.relief(mesh, chin: depth.chin)
                edits.append(.addShapeKey(objectID: person, shapeKey: ShapeKey(id: key, name: "Portrait age",
                    weight: age, vertexDeltas: deltas, range: Self.range)))
            }
            guard let skin = body.materialSlots[0], let image = scene.materials[skin]?.baseColorTexture?.imageID else {
                throw PolyCoreError.invalidOperation("Age needs the original Iona skin atlas.")
            }
            // Photo fits share their atlas with the lips. The master has a
            // separate lip map with its own UV layout, which stays bound.
            var users: Set<MaterialID> = [skin]
            if let lip = body.materialSlots[6], scene.materials[lip]?.baseColorTexture?.imageID == image {
                users.insert(lip)
            }
            atlas = (image, try skinImage(in: scene, bound: image, original: start.age == 0, users: users, edits: &edits))
        }

        let tintChanged = strands?.tint != start.strands?.tint
        var binding: TextureBinding?
        if tintChanged {
            guard let target = strands?.tint, start.strands?.tint != nil else {
                throw PolyCoreError.invalidOperation("Restore independent strand materials and the unpainted Studio tint before editing the gradient.")
            }
            binding = try target.install(in: scene, host: depth.hair, edits: &edits)
        }
        if age != start.age || shine != priorShine || tintChanged {
            // Independently lift the highlights and the lowlights of the fitted
            // ribbons. A positive offset introduces silver in stages.
            for (slot, id) in hair.materialSlots.enumerated() {
                guard let id else { continue }
                var m = try unique(id, depth.hair)
                if tintChanged { m.baseColorTexture = binding }
                if shine != priorShine {
                    let path = AnimatedPath(id.rawValue, .roughness)
                    guard m.hairRoughness > 0, m.shaderGraph == nil,
                          !animation.curves.contains(where: { $0.target == path }),
                          !animation.drivers.contains(where: { $0.target == path }) else {
                        throw PolyCoreError.invalidOperation("Use independent fiber materials without a custom shader or animated roughness for Luster.")
                    }
                    let delta = shine - priorShine
                    m.hairRoughness = shift(m.hairRoughness, -0.95 * delta)
                    m.roughnessFactor = shift(m.roughnessFactor, -0.85 * delta)
                }
                guard age != start.age else {
                    edits.append(.updateMaterial(material: m))
                    continue
                }
                func silver(_ a: Double) -> Double {
                    let lift = [0.6, 1.3, 3.2, 1.55, 2.45, 1.05, 2.1, 1.25, 0.92][slot % 9]
                    return a >= 0 ? a * lift : a * (slot >= 7 ? 2.9 : 0.66)
                }
                // Scale chroma about the mean in the same space. Lightening
                // alone turns red strands yellow. The ratio is reversible.
                let light = silver(age) - silver(start.age)
                let ratio = exp(-2.3 * (max(age, 0) - max(start.age, 0)))
                let odds = (0..<3).map { i in
                    let v = min(1 - 1e-10, max(1e-10, m.baseColorFactor[i]))
                    return log(v) - log1p(-v)
                }
                let neutral = odds.reduce(0, +) / 3
                for i in 0..<3 {
                    let chroma = (odds[i] - neutral) * (ratio - 1)
                    m.baseColorFactor[i] = shift(m.baseColorFactor[i], light + chroma)
                }
                edits.append(.updateMaterial(material: m))
            }
        }

        let skinChanged = age != start.age || skinTone != start.skinTone
        for slot in [0, 1, 6, 12] where skinChanged || (slot == 6 && lipsChanged) {
            guard let id = body.materialSlots[slot] else { continue }
            var m = try unique(id, person)
            if let atlas, slot == 0 || slot == 6, m.baseColorTexture?.imageID == atlas.was {
                m.baseColorTexture?.imageID = atlas.next
            }
            func pigment(_ t: Double) -> Double { t > 0 ? 0.67 * t : 0.86 * t }
            let tone = (pigment(skinTone) - pigment(start.skinTone)) * (slot == 6 ? 0.62 : 1)
            for i in 0..<3 {
                let offset = tone * [1.84, 1.97, 2.04][i]
                m.baseColorFactor[i] = shift(m.baseColorFactor[i], offset)
                m.subsurfaceColor[i] = shift(m.subsurfaceColor[i], offset * 0.55)
            }
            if slot == 0 {
                m.roughnessFactor = shift(m.roughnessFactor, (age - start.age) * 0.52)
            }
            if slot == 6 && lipsChanged {
                // Concentrate rose pigment without clipping the highlight or
                // baking the underlying skin tone into a second texture.
                let delta = lipTint - start.lipTint
                let strength = SIMD3<Double>(-0.80, -1.74, -0.92)
                for channel in 0..<3 {
                    m.baseColorFactor[channel] = shift(m.baseColorFactor[channel], delta * strength[channel])
                }
                m.roughnessFactor = shift(m.roughnessFactor, -1.12 * (lipGloss - start.lipGloss))
            }
            if scene.materials[id] != m { edits.append(.updateMaterial(material: m)) }
        }
        return .batch(commands: edits, label: "Edit portrait appearance")
    }

    private static func relief(_ mesh: MeshHandle, chin: Double) -> [UInt64: SIMD3<Double>] {
        var skin = Set<UInt64>()
        let corners = mesh.corners
        for f in mesh.faces where f.materialSlot == 0 {
            for k in 0..<Int(f.cornerCount) { skin.insert(corners[Int(f.cornerStart) + k].vertexID) }
        }
        var result: [UInt64: SIMD3<Double>] = [:]
        for v in mesh.vertices where skin.contains(v.id) {
            let x = abs(v.position.x * 1000), y = (v.position.y - chin) * 1000, z = v.position.z * 1000
            guard y > 4, y < 116, z > 18 else { continue }
            func pad(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double) -> Double {
                let u = (x - cx) / w, t = (y - cy) / h
                return exp(-u*u - t*t)
            }
            let cheek = pad(42, 82, 17, 19)
            let lower = pad(46, 38, 13, 17)
            let fold = pad(26 - (y - 58) * 0.34, 58, 5, 15)
            let lid = pad(33, 108, 15, 4.8)
            let trough = pad(32, 101, 15, 4.2)
            let mask = min(1, (116-y)/6, (z-18)/38, (y-4)/15)
            let side = v.position.x < 0 ? -1.0 : 1.0
            let d = SIMD3(side*(1.9*lower - 1.1*cheek), -3.8*lower - 3.1*cheek - 0.68*lid,
                          1.24*lid - 0.97*trough - 1.86*cheek - 1.22*fold + 1.87*lower)
            if simd_length(d) * mask > 0.001 { result[v.id] = d * (0.001 * mask) }
        }
        return result
    }

    // Keep the source immutable and reuse one working atlas. Returning to zero
    // rebinds the source pixels directly, avoiding successive blurs on reopen.
    private func skinImage(in scene: DocumentSnapshot, bound: ImageID, original: Bool, users: Set<MaterialID>,
                           edits: inout [DocumentCommand]) throws -> ImageID {
        func paired(_ id: ImageID) -> ImageID {
            var bytes = id.rawValue.uuid
            bytes.0 ^= 0xa7
            bytes.1 ^= 0x35
            return ImageID(rawValue: UUID(uuid: bytes))
        }
        let source = original ? bound : paired(bound)
        let work = paired(source)
        func title(_ sha: String) -> String { "Portrait detail • " + sha.prefix(16) }
        if let prior = scene.images[work] {
            guard prior.name == title(prior.sha256), Set(scene.materialsUsingImage(work)).isSubset(of: users),
                  !scene.referencePictures.contains(where: { $0.imageID == work }), scene.environment.hdriImageID != work else {
                throw PolyCoreError.invalidOperation("The portrait detail image was painted, renamed or shared. Restore it before changing Age.")
            }
        }
        guard let image = scene.images[source], !image.isMissingOrCorrupt,
              image.width == image.height, (512...4096).contains(image.width) else {
            throw PolyCoreError.invalidOperation("Restore the original square Iona skin atlas before adjusting Age.")
        }
        if age == 0 { return source }
        guard let map = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true), map.width == image.width,
              map.height == image.height else { throw PolyCoreError.invalidOperation("Cannot decode the portrait skin.") }
        let bytes = try Self.detail(map.bytes, width: map.width, age: age)
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: map.width, height: map.height, isSRGB: true).get()
        let sha = ImageResource.computeSHA256Hex(png)
        let atlas = ImageResource(id: work, name: title(sha), sha256: sha, format: .png, width: map.width,
                                  height: map.height, encodedBytes: png)
        if scene.images[work] == nil { edits.append(.addImage(image: atlas)) }
        else if scene.images[work]?.sha256 != sha { edits.append(.relinkImage(imageID: work, newImage: atlas)) }
        return work
    }

    private static func detail(_ pixels: [UInt8], width n: Int, age: Double) throws -> [UInt8] {
        var output = pixels
        let radius = max(2, n / 180)
        let older = max(age, 0)
        func bell(_ x: Double) -> Double { exp(-x*x) }
        func line(_ distance: Double, _ width: Double) -> Double {
            let t = distance / width
            return bell(t) - 0.38 * bell(t - 1.67)
        }
        // The Iona atlas spans 0.8 head units. Use the neutral UV coordinates
        // for stable skin markings that travel with the smile and blink.
        for j in n/10 ..< 7*n/8 {
            if j.isMultiple(of: 32) { try Task.checkCancellation() }
            let y = 0.8 * (1 - (Double(j)+0.5)/Double(n))
            for i in n/5 ..< 4*n/5 {
                let u = 0.8 * ((Double(i)+0.5)/Double(n)-0.5)
                let x = abs(u)
                var shade = 0.0
                if older > 0 {
                    if y > 0.596 {
                        let bend = 0.008 * sin(27*u+0.4) + 0.004 * sin(67*u)
                        let h = y + 0.023 * bell(x/0.12)
                        let forehead = line(h-0.647-bend*0.29, 0.0021) + 0.76*line(h-0.674+bend*0.15, 0.002)
                        shade += 23 * forehead * bell(x/0.124)
                    }
                    if y > 0.38 && y < 0.57 {
                        let d = x-0.133
                        let rim = y-0.449-3.9*d*d-0.003*sin(45*u)
                        shade += 29 * line(rim, 0.0037) * bell(d/0.053)
                        shade += 16 * line(rim+0.014, 0.003) * bell(d/0.039)
                        if x > 0.175 {
                            let q = x-0.19
                            let rays = line(y-0.493-0.24*q,0.0023) + line(y-0.49+0.51*q,0.0024) + 0.81*line(y-0.482+0.98*q,0.002)
                            shade += 23 * rays * bell((q-0.018)/0.018)
                        }
                    }
                    let groove = x-0.077-0.049*tanh((0.321-y)*11)
                    shade += 32 * line(groove,0.006) * bell((y-0.273)/0.062)
                    shade += 20 * line(x-0.11+(y-0.204)*0.32,0.005) * bell((y-0.192)/0.034)
                }
                let k = 4*(j*n+i)
                let mouth = min(1, pow(x/0.116, 4) + pow((y-0.222)/0.053, 4))
                let mask = min(1, (0.24-x)*25, (y-0.1)*25, (0.72-y)*25, mouth)
                for c in 0..<3 {
                    let p = k+c
                    let v = Double(pixels[p])
                    let h = Int(pixels[p-4*radius]) + Int(pixels[p+4*radius])
                    let b = Int(pixels[p-4*radius*n]) + Int(pixels[p+4*radius*n])
                    let smooth = Double(h+b)*0.25
                    // Skin smoothing must not erase the brows or lighten lash roots.
                    let brow = min(1, max(0, abs(y - 0.565) - 0.037) * 36)
                    let blend = age < 0 ? brow : 1
                    let amount = blend * ((v-smooth)*(age < 0 ? 0.47 : 0.31) + (v-240)*(age < 0 ? 0.14 : 0.23))
                    let next = v + mask*(age*amount - older*shade)
                    output[p] = UInt8(max(0,min(255,next.rounded())))
                }
            }
        }
        return output
    }
}

// Expression relief is an opt-in layer on the fitted Iona UV layout. The
// document retains the neutral maps. Derive both maps from that source on
// every change of pose, never from a previously deformed frame.
final class PortraitCreases: Sendable {
    private struct Stamp: Sendable {
        let pixel: Int
        let band: Int
        let shade, dx, dy: Double
    }
    private struct Source: Sendable {
        let color, normal: String
        let phase: Double
        let pigment, surface: [UInt8]
        let stamps: [Stamp]
    }
    private struct Last: Sendable {
        let source: Source
        let weights: [Double]
        let color, normal: Data
    }
    // A single-entry cache, private to the evaluator. No actor or material
    // identifiers in the cached pixels. Playback order cannot change a pose.
    private let cache = OSAllocatedUnfairLock<Last?>(initialState: nil)
    func clear() { cache.withLock { $0 = nil } }

    private static func unit(_ v: Double) -> Double { v.isFinite ? max(0, min(1, v)) : 0 }
    private static func activation(_ v: Double) -> Double {
        let t = unit(v)
        return t * (2 - t)
    }

    func project(_ scene: DocumentSnapshot, pose: EvaluatedPose,
                 skeletons: [SkeletonID: EvaluatedSkeleton], reuse: Bool) -> [ImageID: ImageResource] {
        guard let custom = scene.propertyAnimation?.custom, !custom.isEmpty else { return scene.images }
        var result = scene.images
        for control in custom where control.path.key == "Studio.ExpressionWrinkles" {
            let id = ObjectID(rawValue: control.path.owner)
            let strength = Self.unit(pose.propertyValues[control.path] ?? control.value)
            func setting(_ name: String) -> Double? {
                let key = CustomProperty(objectID: id, key: name, value: 0).path
                return pose.propertyValues[key] ?? custom.first(where: { $0.path == key })?.value
            }
            guard strength > 0, let phase = setting("Studio.CreasePhase"), (0...6.29).contains(phase),
                  let maturity = setting("Studio.CreaseDetail"),
                  let body = scene.objects[id]?.kind.meshData, let binding = body.skinBinding,
                  body.materialSlots.count >= 7, let skin = body.materialSlots[0], let lips = body.materialSlots[6],
                  let m = scene.materials[skin], let diffuse = m.baseColorTexture, let normal = m.normalTexture,
                  diffuse.uvLayerID == normal.uvLayerID, diffuse.imageID != normal.imageID,
                  let source = scene.images[diffuse.imageID], let bump = scene.images[normal.imageID],
                  source.width == 2048, source.height == 2048, bump.width == 2048, bump.height == 2048,
                  !source.isMissingOrCorrupt, !bump.isMissingOrCorrupt,
                  scene.objectsUsingMaterial(skin) == [id], scene.objectsUsingMaterial(lips) == [id],
                  Set(scene.materialsUsingImage(source.id)).isSubset(of: [skin, lips]),
                  scene.materialsUsingImage(bump.id) == [skin] else { continue }
            let weights = SkinningEvaluator.correctedWeights(
                shapeKeys: body.shapeKeys, skeleton: scene.skeletons[binding.skeletonID],
                evaluated: skeletons[binding.skeletonID], pose: pose)
            func key(_ name: String) -> Double {
                guard let i = body.shapeKeys.firstIndex(where: { $0.name == name }) else { return 0 }
                return Self.unit(weights[i])
            }
            let age = Self.unit(maturity + (setting("Studio.Age") ?? 0) * 0.55)
            let amount = strength * (0.50 + 0.64 * age)
            var bands: [Double] = []
            for side in ["Left", "Right"] {
                let lift = 0.62 * key("browInnerUp") + 0.75 * key("browOuterUp" + side)
                let lower = key("browDown" + side)
                let smile = key("mouthSmile" + side)
                let blink = key("eyeBlink" + side)
                let squint = key("eyeSquint" + side)
                // Closing the lids gently compresses the lower rim. Squinting
                // and lifting the cheek pinch the outer canthus much more.
                bands += [Self.activation(lift * 2.8 - lower),
                          Self.activation(lower - lift),
                          Self.activation(0.23 * blink + 0.87 * squint + 1.27 * smile),
                          Self.activation(0.52 * blink + 0.76 * squint + 0.92 * smile),
                          Self.activation(smile * 1.55)]
            }
            let drives = bands.map { $0 * amount }
            guard drives.contains(where: { $0 > 0.0001 }),
                  let maps = resolve(source, bump, phase: phase, weights: drives, reuse: reuse) else { continue }
            func image(_ base: ImageResource, _ bytes: Data) -> ImageResource {
                ImageResource(id: base.id, name: base.name, format: .png, width: 2048, height: 2048, encodedBytes: bytes)
            }
            result[source.id] = image(source, maps.color)
            result[bump.id] = image(bump, maps.normal)
        }
        return result
    }

    private func resolve(_ pigment: ImageResource, _ surface: ImageResource, phase: Double,
                         weights: [Double], reuse: Bool) -> Last? {
        let base: Source
        if reuse, let last = cache.withLock({ $0 }), last.source.phase == phase,
           last.source.color == pigment.sha256, last.source.normal == surface.sha256 {
            if last.weights == weights { return last }
            base = last.source
        } else {
            guard let color = ColorService.decodeRGBA8(data: pigment.encodedBytes, isSRGB: true),
                  let normal = ColorService.decodeRGBA8(data: surface.encodedBytes, isSRGB: false),
                  color.width == 2048, color.height == 2048, normal.width == 2048, normal.height == 2048 else { return nil }
            base = Source(color: pigment.sha256, normal: surface.sha256, phase: phase, pigment: color.bytes,
                          surface: normal.bytes, stamps: Self.stencil(phase))
        }
        var rgb = base.pigment, n = base.surface
        for s in base.stamps {
            let power = weights[s.band]
            if power == 0 { continue }
            let i = s.pixel
            let shade = s.shade * power
            rgb[i] = UInt8(clamping: Int((Double(rgb[i]) * (1 - 0.79 * shade)).rounded()))
            rgb[i+1] = UInt8(clamping: Int((Double(rgb[i+1]) * (1 - shade)).rounded()))
            rgb[i+2] = UInt8(clamping: Int((Double(rgb[i+2]) * (1 - 1.08 * shade)).rounded()))
            let x = Double(n[i]) - 127.5 + s.dx * power
            let y = Double(n[i+1]) - 127.5 + s.dy * power
            let z = max(1, Double(n[i+2]) - 127.5)
            let scale = 127.5 / sqrt(x*x + y*y + z*z)
            n[i] = UInt8(clamping: Int((127.5 + x*scale).rounded()))
            n[i+1] = UInt8(clamping: Int((127.5 + y*scale).rounded()))
            n[i+2] = UInt8(clamping: Int((127.5 + z*scale).rounded()))
        }
        guard let c = try? MeshHandle.encodeRGBA8ToPNG(rgba8: Data(rgb), width: 2048, height: 2048).get(),
              let b = try? MeshHandle.encodeRGBA8ToPNG(rgba8: Data(n), width: 2048, height: 2048, isSRGB: false).get()
        else { return nil }
        let next = Last(source: base, weights: weights, color: c, normal: b)
        if reuse { cache.withLock { $0 = next } }
        return next
    }

    // Trace curved folds in rest-space millimetres. Differentiate across
    // the crease to tilt the tangent normal, with a low ridge on each bank.
    // Left on the character is +X. V increases toward the forehead.
    private static func stencil(_ phase: Double) -> [Stamp] {
        let pitch = 192.64 / 2048.0
        var marks: [Stamp] = []
        for side in [1.0, -1.0] {
            let offset = side > 0 ? 0 : 5
            let p = phase + (side > 0 ? 0 : 0.8)
            func line(_ zone: Int, _ start: Double, _ end: Double, _ width: Double, _ depth: Double,
                      vertical: Bool = false, center: (Double) -> Double) {
                for k in Int(start / pitch)...Int(end / pitch) {
                    let a = (Double(k) + 0.5) * pitch
                    let u = Self.unit((a-start)/(end-start))
                    let fade = start == 0 ? 1 - u*u : pow(max(0, sin(.pi*u)), 0.85)
                    let waviness = 0.053*sin(a*1.71 + p) + 0.024*sin(a*3.31 + p)
                    let line = center(a) + waviness
                    let slope = (center(a+pitch) - center(a-pitch)) / (2*pitch)
                    let r = width * (1 + 0.13*sin(a*0.76 + p))
                    let amount = depth * fade * (0.85 + 0.11*sin(a*0.9+p) + 0.04*cos(3*a))
                    let lo = Int((line-3*r)/pitch), hi = Int((line+3*r)/pitch)
                    for j in lo...hi {
                        let x = vertical ? j : k, y = vertical ? k : j
                        let col = side > 0 ? 1024+x : 1023-x
                        let row = 2047-y
                        guard x >= 0, (0..<2048).contains(col), (0..<2048).contains(row) else { continue }
                        let t = ((Double(j)+0.5)*pitch-line)/r
                        let core = exp(-t*t)
                        let bank = exp(-pow((abs(t)-1.5)/0.66,2))
                        let shade = amount * (0.116*core - 0.014*bank)
                        let tilt = -44.0*amount*(2*t*core + 0.44*(abs(t)-1.5)*bank*(t < 0 ? -1 : 1))
                        let dx = tilt * side * (vertical ? 1 : -slope)
                        let dy = tilt * (vertical ? -slope : 1)
                        marks.append(Stamp(pixel: 4*(row*2048+col), band: offset+zone, shade: shade, dx: dx, dy: dy))
                    }
                }
            }
            func forehead(_ x: Double) -> Double {
                0.0034*x*x - 0.57*sin(0.155*side*x+phase)
            }
            line(0, 0, 39, 0.35, 0.75) { 152.3 + forehead($0) }
            line(0, 0, 44, 0.39, 0.88) { 158.1 + forehead($0) + 0.52*sin(0.27*side*$0) }
            line(0, 0, 34, 0.28, 0.50) { 164.5 + forehead($0) - 0.83*cos(0.17*side*$0) }
            line(1, 125, 148, 0.42, 0.70, vertical: true) { 4.2 + 0.019*pow($0-134,2) }
            func canthus(_ x: Double) -> Double { 118 - 0.6*sin(p+0.38*(x-46)) }
            line(2, 45, 58, 0.24, 0.75) { canthus($0) + 0.25*($0-46) }
            line(2, 44, 62, 0.31, 0.87) { canthus($0) - 0.16*($0-46) - 0.8 }
            line(2, 45, 61, 0.26, 0.70) { canthus($0) - 0.53*($0-46) - 1.6 }
            line(2, 48, 59, 0.21, 0.52) { canthus($0) - 0.92*($0-46) - 2.8 }
            func lower(_ x: Double) -> Double {
                107 + 0.019*pow(x-33,2) + 0.14*(x-33) + 0.21*sin(0.41*side*x+p)
            }
            line(3, 19, 48, 0.39, 0.70, center: lower)
            line(3, 23, 46, 0.25, 0.47) { lower($0)-2.1-0.13*($0-33) }
            func smile(_ y: Double) -> Double {
                let h = 78-y
                return 16 + 0.73*h - 0.0087*h*h + 0.19*sin(h*0.29+p)
            }
            line(4, 48, 80, 1.05, 0.90, vertical: true, center: smile)
            line(4, 54, 72, 0.36, 0.24, vertical: true) { smile($0)+2.25 }
            line(4, 42, 54, 0.55, 0.36, vertical: true) { 27-0.27*($0-49) }
        }
        return marks
    }
}

// An analytic studio reflection on the fitted corneas. Metal samples mesh
// emitters stochastically, so a bright card placed next to a lamp also adds
// noise to skin. Use the existing catch lamp and both evaluated optical axes
// instead. Only the transparent cornea receives this small texture.
enum PortraitReflection {
    // The paired high-resolution map is a transparent carrier. A painted
    // texture must survive evaluation even if it has the same dimensions.
    private static let blank = [UInt8](repeating: 0, count: 1024 * 512 * 4)

    private static func isClearPanel(_ map: ImageResource) -> Bool {
        guard map.width == 1024, map.height == 512, !map.isMissingOrCorrupt,
              let decoded = ColorService.decodeRGBA8(data: map.encodedBytes, isSRGB: false)
        else { return false }
        return decoded.width == 1024 && decoded.height == 512 && decoded.bytes == blank
    }

    // Project the existing softbox onto the central corneal tangent frame.
    // Leave the pupil dark outside the aperture. Keep the reflection in the
    // lens material so lid coverage, gaze and view angle still govern it.
    private static func panel(_ points: [SIMD3<Double>], _ camera: EvaluatedCamera,
                              _ light: EvaluatedLight, _ strength: Double,
                              _ eye: Int, _ pixels: inout [UInt8]) {
        let p = points[0]
        guard let right = (points[1] - points[3]).normalized(),
              let axis = simd_cross(right, points[2] - points[4]).normalized(),
              let view = (camera.position - p).normalized(),
              let toward = (light.worldPosition - p).normalized(),
              let half = (view + toward).normalized() else { return }
        let up = simd_cross(axis, right)
        let incidence = simd_dot(axis, half)
        let facing = simd_dot(axis, view)
        guard incidence > 0.55, facing > 0 else { return }
        let distance = max(0.01, simd_distance(light.worldPosition, p))
        let gain = min(1, strength) * min(1, light.intensity / 0.55) * pow(min(1, facing / 0.84), 3)
        // Each eye occupies 512 square texels with a two-texel inset.
        let radial = 1 - 0.11 * pow(incidence, 8)
        let cx = 256 + 254 * simd_dot(half, right) * radial
        let cy = 256 - 254 * simd_dot(half, up) * radial
        // Half the angular width of the source, halved again by reflection.
        let w = min(76, max(2, 254 * 0.238 * light.areaWidth / distance))
        let h = min(76, max(2, 254 * 0.238 * light.areaHeight / distance))
        let x0 = max(0, Int(cx - 2*w)), x1 = min(512, Int(cx + 2*w) + 1)
        let y0 = max(0, Int(cy - 2*h)), y1 = min(512, Int(cy + 2*h) + 1)
        guard x1 > x0, y1 > y0 else { return }
        for j in y0..<y1 {
            for i in x0..<x1 {
                let x = (Double(i) + 0.5 - cx) / w, y = (Double(j) + 0.5 - cy) / h
                let r2 = x*x + y*y
                let d = 0.65*r2*r2 + 0.35*(x*x*x*x + y*y*y*y)
                let aperture = exp(-1.5*d*d)
                let rim = exp(-26*(r2 - 0.68)*(r2 - 0.68))
                let center = exp(-4*(x*x + (y - 0.18)*(y - 0.18)))
                let pane = aperture * (0.57 + 0.14*y) * (1 - 0.948*center)
                let value = gain * (pane + rim*0.38 + 0.006*exp(-2*r2))
                let k = 4 * (j*1024 + eye*512 + i)
                for c in 0..<3 {
                    let linear = max(0, min(1, light.linearColor[c] * value))
                    pixels[k+c] = ColorService.linearToSRGB8(Float(linear), shift: 0)
                }
            }
        }
    }

    static func project(_ images: [ImageID: ImageResource], scene: DocumentSnapshot,
                        pose: EvaluatedPose, instances: [RenderInstance], meshes: [String: EvaluatedRenderMesh],
                        camera: EvaluatedCamera, lights: [EvaluatedLight], full: Bool) -> [ImageID: ImageResource] {
        guard let controls = scene.propertyAnimation?.custom,
              let source = controls.first(where: { $0.path.key == "Studio.ReflectionSource" }),
              (pose.propertyValues[source.path] ?? source.value) > 0,
              let light = lights.first(where: { $0.objectID.rawValue == source.path.owner }),
              full ? light.renderVisible : light.viewportVisible,
              light.intensity > 0, light.areaWidth > 0, light.areaHeight > 0 else { return images }
        var result = images
        for control in controls where control.path.key == "Studio.CornealReflection" {
            let id = ObjectID(rawValue: control.path.owner)
            let strength = pose.propertyValues[control.path] ?? control.value
            guard strength > 0, let body = scene.objects[id]?.kind.meshData,
                  body.materialSlots.count == 21, let lens = body.materialSlots[19],
                  let key = scene.materials[lens]?.emissiveTexture?.imageID,
                  let base = images[key],
                  scene.objectsUsingMaterial(lens) == [id], scene.materialsUsingImage(key) == [lens],
                  let actor = instances.first(where: { $0.objectID == id }),
                  let original = scene.meshes[body.meshID], [59_096, 59_808].contains(original.vertexCount),
                  let mesh = meshes[actor.contentKey]?.meshHandle else { continue }
            // The clothing Hide modifier removes covered torso vertices and
            // compacts the evaluated buffer. Match the optical samples by ID.
            let rest = original.vertices
            let detailed = isClearPanel(base)
            guard detailed || (base.width == 512 && base.height == 256) else { continue }
            // The upper lid can change the slope of the outer cap. Use
            // the central ring for the small, high-contrast reflection.
            let samples = detailed ? [0, 73, 91, 109, 127] : [0,361,379,397,415]
            let eyeStride = (original.vertexCount - 56_450) / 2
            let ids = (0..<2).map { eye in samples.map { rest[56_450 + eye * eyeStride + $0].id } }
            let needed = Set(ids.joined())
            var positions = [UInt64: SIMD3<Double>]()
            for v in mesh.vertices where needed.contains(v.id) {
                positions[v.id] = actor.worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v.position))
            }
            var pixels = [UInt8](repeating: 0, count: base.width * base.height * 4)
            for i in stride(from: 3, to: pixels.count, by: 4) { pixels[i] = 255 }
            for eye in 0..<2 {
                let points = ids[eye].compactMap { positions[$0] }
                guard points.count == 5 else { continue }
                if detailed {
                    panel(points, camera, light, strength, eye, &pixels)
                    continue
                }
                let p = points[0]
                // Opposite points on the half-radius ring define the cap frame.
                guard let right = (points[1] - points[3]).normalized(),
                      let axis = simd_cross(right, points[2] - points[4]).normalized(),
                      let view = (camera.position - p).normalized(),
                      let incident = (light.worldPosition - p).normalized(),
                      let half = (incident + view).normalized() else { continue }
                let up = simd_cross(axis, right)
                let facing = simd_dot(half, axis)
                guard facing > 0.65 else { continue }
                let distance = max(0.01,simd_distance(light.worldPosition, p))
                let gain = min(1, strength) * min(1, light.intensity / 0.55)
                let cx = 128 + 128 * simd_dot(half,right)
                let cy = 128 - 128 * simd_dot(half,up)
                let w = min(30,max(1,134*light.areaWidth/distance))
                let h = min(25,max(1,117*light.areaHeight/distance))
                for j in max(0,Int(cy-3*h))...min(255,Int(cy+3*h)) {
                    for i in max(0,Int(cx-3*w))...min(255,Int(cx+3*w)) {
                        let x = (Double(i)+0.5-cx)/w, y = (Double(j)+0.5-cy)/h
                        let pane = exp(-1.7*(x*x*x*x+y*y*y*y))
                        let edge = exp(-11*((x-1.44)*(x-1.44)+0.38*y*y))
                        let bloom = exp(-0.45*(x*x+y*y))
                        let luminance = gain * (0.82*pane + 0.35*edge + 0.17*bloom)
                        let k = 4*(j*512+eye*256+i)
                        for c in 0..<3 {
                            let value = max(0,min(1,light.linearColor[c]*luminance))
                            pixels[k+c] = ColorService.linearToSRGB8(Float(value),shift:0)
                        }
                    }
                }
            }
            if let png = try? MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: base.width, height: base.height).get() {
                result[key] = ImageResource(id: key, name: base.name, format: .png,
                                            width: base.width, height: base.height, encodedBytes: png)
            }
        }
        return result
    }
}

/// Borrow only the authored lamp intensities from the portrait studies.
/// Switching the active clip instead would also replace the gaze, expression
/// and camera move that the artist is trying to compare.
public enum StudioPortraitLighting: String, CaseIterable, Sendable {
    case studio, sun, side

    public var label: String {
        switch self {
        case .studio: "Studio"
        case .sun: "Sun"
        case .side: "Side"
        }
    }

    private static func levels(_ clip: AnimationClip, in scene: DocumentSnapshot) -> [ObjectID: Double]? {
        guard clip.action?.layers.isEmpty != false else { return nil }
        var values = [ObjectID: Double]()
        for track in clip.tracks {
            guard case .lightIntensity(let lamp) = track.target else { continue }
            guard scene.objects[lamp]?.kind.lightData != nil, values[lamp] == nil,
                  track.keyframes.count == 1, let first = track.keyframes.first,
                  case .scalar(let gain) = first.value, gain.isFinite, gain >= 0,
                  clip.action?.channels.contains(where: { $0.trackID == track.id && !$0.modifiers.isEmpty }) != true
            else { return nil }
            values[lamp] = gain
        }
        guard !values.isEmpty, values.values.contains(where: { $0 > 0 }) else { return nil }
        return values
    }

    private func intensities(in scene: DocumentSnapshot, target: AnimationClip) -> [ObjectID: Double]? {
        let matches = scene.clips.values.filter { $0.name == "Light • " + label }
        guard matches.count == 1, let source = matches.first,
              let levels = Self.levels(source, in: scene), let current = Self.levels(target, in: scene),
              levels.keys == current.keys else { return nil }
        return levels
    }

    public static func available(in scene: DocumentSnapshot, clip: AnimationClip) -> Bool {
        allCases.allSatisfy { $0.intensities(in: scene, target: clip) != nil }
    }

    public func preview(in scene: DocumentSnapshot, clipID: ClipID) throws -> DocumentSnapshot {
        guard var clip = scene.clips[clipID], Self.available(in: scene, clip: clip),
              let values = intensities(in: scene, target: clip) else {
            throw PolyCoreError.invalidOperation("Use a portrait with matching static lamp keys in Studio, Sun, Side and the selected take.")
        }
        for i in clip.tracks.indices {
            if case .lightIntensity(let lamp) = clip.tracks[i].target, let gain = values[lamp] {
                clip.tracks[i].keyframes[0].value = .scalar(gain)
            }
        }
        var copy = scene
        copy.clips[clipID] = clip
        return copy
    }
}

/// Orbit a fitted study from its two perpendicular, static authored cameras.
/// The front and side rays locate the target in their shared coordinate frame.
/// Only the temporary front camera is moved. The authored take is never edited.
public struct StudioPortraitOrbit: Sendable, Equatable {
    public var yaw: Double
    public var pitch: Double
    public var zoom: Double

    public init(yaw: Double = 0, pitch: Double = 0, zoom: Double = 1) {
        self.yaw = yaw
        self.pitch = pitch
        self.zoom = zoom
    }

    public func preview(in scene: DocumentSnapshot, camera: ObjectID, clipID: ClipID) throws -> DocumentSnapshot {
        guard (-180...180).contains(yaw), (-50...50).contains(pitch), (0.65...2.5).contains(zoom),
              let clip = scene.clips[clipID], clip.action?.layers.isEmpty != false else {
            throw PolyCoreError.invalidOperation("Use yaw from –180° to 180°, elevation from –50° to 50° and zoom from 0.65 to 2.5.")
        }
        func fixed(_ obj: SceneObject) -> Bool {
            guard obj.constraints.isEmpty, obj.transform.isValid, abs(obj.transform.rotation.length - 1) < 1e-8,
                  !clip.tracks.contains(where: { $0.target.objectID == obj.id }) else { return false }
            // Component curves or drivers can replace a transform even without
            // ordinary camera keys. This applies to the mount as well.
            if let properties = scene.propertyAnimation {
                func affectsCamera(_ path: AnimatedPath) -> Bool {
                    path.owner == obj.id.rawValue && path.channel != .custom
                }
                if properties.curves.contains(where: { $0.clipID == clipID && affectsCamera($0.target) })
                    || properties.drivers.contains(where: { affectsCamera($0.target) }) { return false }
            }
            return true
        }
        let stage: SceneObject?
        if scene.objects[camera]?.name == "Front" {
            guard let id = scene.objects[camera]?.parentID, let mount = scene.objects[id],
                  mount.name == "Portrait stage", case .empty = mount.kind, mount.parentID == nil,
                  fixed(mount), mount.transform.scale.x > 0,
                  mount.transform.scale == SIMD3(repeating: mount.transform.scale.x) else {
                throw PolyCoreError.invalidOperation("Use the original static portrait stage with uniform positive scale.")
            }
            stage = mount
        } else {
            stage = nil
        }
        func shot(_ label: String) -> SceneObject? {
            let matches = scene.objects.values.filter { $0.name == label && $0.kind.cameraData != nil }
            guard matches.count == 1, let obj = matches.first, obj.parentID == stage?.id,
                  fixed(obj), obj.transform.scale == SIMD3(repeating: 1),
                  !scene.objects.values.contains(where: { $0.parentID == obj.id }) else { return nil }
            return obj
        }
        guard let front = shot(stage == nil ? "11   Gaze front" : "Front"),
              let side = shot(stage == nil ? "13   Gaze profile" : "Profile"), front.id == camera else {
            throw PolyCoreError.invalidOperation("Choose the front portrait camera with its matching static profile.")
        }
        let eye = front.transform.translation
        let other = side.transform.translation
        let z = front.transform.rotation.rotate([0, 0, 1])
        let r = side.transform.rotation.rotate([0, 0, 1])
        let separation = eye - other
        let dot = simd_dot(z, r)
        guard abs(dot) < 0.10 else { throw PolyCoreError.invalidOperation("The two portrait cameras must be nearly perpendicular.") }
        let radius = (simd_dot(separation, z) - dot * simd_dot(separation, r)) / (1 - dot * dot)
        let center = eye - z * radius
        let sideDistance = simd_dot(other - center, r)
        guard (0.3...(stage == nil ? 1.2 : 1.3)).contains(radius),
              abs(sideDistance - radius) < 0.01,
              simd_distance(center, other - r * sideDistance) < 0.002 else {
            throw PolyCoreError.invalidOperation("The cameras no longer share a portrait target.")
        }
        // The mounted rig turns around stage Y. Its three cameras retain the
        // same slight elevation above the target, including at 90 degrees.
        let up = stage == nil ? front.transform.rotation.rotate([0, 1, 0]) : SIMD3<Double>(0, 1, 0)
        if let stage {
            let distance = radius * stage.transform.scale.x / zoom
            func aligned(_ shot: SceneObject, at degrees: Double) -> Bool {
                let expected = Quatd(axis: up, angleDegrees: degrees).rotate(z)
                let actual = shot.transform.rotation
                guard let lens = shot.kind.cameraData, case .perspective(let focal) = lens.projection,
                      focal.isFinite, focal > 0, lens.projection == front.kind.cameraData?.projection,
                      lens.optics == front.kind.cameraData?.optics, lens.nearClip < distance, distance < lens.farClip,
                      let right = simd_cross(up, expected).normalized() else { return false }
                return simd_distance(shot.transform.translation, center + radius * expected) < 0.002 &&
                    simd_distance(actual.rotate([0, 0, 1]), expected) < 0.001 &&
                    simd_distance(actual.rotate([1, 0, 0]), right) < 0.001
            }
            guard let quarter = shot("Three-quarter"), aligned(front, at: 0),
                  aligned(quarter, at: 45), aligned(side, at: 90) else {
                throw PolyCoreError.invalidOperation("Restore the matching Front, Three-quarter and Profile cameras on the portrait stage.")
            }
        }
        if self == Self() { return scene }
        let right = simd_normalize(simd_cross(up, z))
        let b = pitch * .pi / 180
        let direction: SIMD3<Double>
        if stage != nil {
            let raised = cos(b) * z + sin(b) * simd_cross(z, right)
            direction = Quatd(axis: up, angleDegrees: yaw).rotate(raised)
        } else {
            let a = yaw * .pi / 180
            direction = (cos(a) * z + sin(a) * right) * cos(b) + sin(b) * up
        }
        var copy = scene
        copy.objects[camera]?.transform = CameraMath.cameraWorldTransform(
            eye: center + direction * (radius / zoom), target: center, up: up)
        return copy
    }
}

/// The editable Iona portrait family. Order is part of the pin and comparison UI.
/// Only advertise complete passes, so partial older projects never gain a
/// control for geometry they lack. Photo and expression keys stay independent.
public enum StudioPortraitFoundation {
    public static let required = ["Jaw contour", "Nose projection", "Lip projection"]
    public static let passes = [
        ["Lid contour", "Orbital fold", "Iris scale", "Lash curl"],
        ["Canthal tilt", "Orbital support"],
        ["Nasal contour", "Cheek contour"],
        ["Nostril roll", "Upper cheek blend"],
        ["Eye alignment", "Brow relief", "Forehead arc"],
        ["Upper lid drape"],
        ["Lower lid contour", "Inner corner taper"],
        ["Tip projection", "Nostril rims", "Nose to cheek"],
        ["Upper lid fold"],
        ["Outer corner softness"],
        ["Upper lid cushion", "Lower lid to cheek"]
    ]
    public static let names = required + passes.flatMap { $0 }

    // A study can also be bound to a Studio body. Require its complete independent controls
    // so ordinary meshes with a Smile or a Nose projection are never adopted.
    private static let signedStudyControls = [
        "Skull depth", "Crown", "Temple width", "Cheek plane", "Jaw width", "Chin projection",
        "Chin breadth", "Lower face length", "Nose projection", "Bridge arch", "Alar width",
        "Brow ridge", "Eye spacing", "Eye size", "Lid opening", "Eye tilt", "Orbital depth",
        "Mouth width", "Lip fullness", "Nasal length", "Malar volume", "Neck width", "Photo contours"
    ]
    private static let studyRefinements = [
        "Brow contour", "Orbital shape", "Cheeks and folds", "Alar structure", "Lip contour",
        "Jaw and pinna", "Profile relief", "Nose planes", "Ear anatomy", "Lid softness",
        "Nostril rims", "Inner ear folds", "Cheekbone arc", "Midface volume", "Mouth surround",
        "Lip anatomy", "Dental character", "Skin transitions", "Skin relief", "Lower lid roll",
        "Cheek compression lines", "Helix span"
    ]

    public static func studyControls(in keys: [ShapeKey]) -> [ShapeKey] {
        let groups = Dictionary(grouping: keys, by: \.name)
        var result: [ShapeKey] = []
        for (i, name) in (signedStudyControls + studyRefinements).enumerated() {
            let range: ClosedRange<Double> = i < signedStudyControls.count ? -1...1 : 0...1
            guard let matches = groups[name], matches.count == 1,
                  matches[0].range == range, range.contains(matches[0].weight) else { return [] }
            result.append(matches[0])
        }
        return result
    }

    /// Later Head II studies can carry extra sculpt passes. Keep them outside
    /// the required landmark set so they don't change fitting or class detection.
    /// Never claim control of a key already driven by a take, pad or property.
    public static func studyFinishControls(in scene: DocumentSnapshot, person: ObjectID) -> [ShapeKey] {
        guard let head = scene.objects[person]?.kind.meshData,
              !studyControls(in: head.shapeKeys).isEmpty else { return [] }
        let names = ["Brow finesse", "Eye • rest", "Surface • volume", "Surface • contour", "Scan relief"]
        return independentSculpts(in: scene, person: person, head: head, names: names, signed: false)
    }

    /// Let an artist opt an unbound sculpt into Scene portrait without claiming
    /// that its vertices are compatible with Head II photo fitting or body attachment.
    public static let sculptPrefix = "Portrait • "

    public static func authoredSculpts(in scene: DocumentSnapshot, person: ObjectID) -> [ShapeKey] {
        guard let head = scene.objects[person]?.kind.meshData, head.skinBinding == nil,
              !head.shapeKeys.contains(where: \.isSolo),
              studyControls(in: head.shapeKeys).isEmpty else { return [] }
        let names = head.shapeKeys.compactMap { key -> String? in
            guard key.name.hasPrefix(sculptPrefix) else { return nil }
            let label = String(key.name.dropFirst(sculptPrefix.count))
            guard !label.isEmpty, label == label.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
            return key.name
        }
        guard !names.isEmpty else { return [] }
        return independentSculpts(in: scene, person: person, head: head, names: names, signed: true)
    }

    private static func independentSculpts(in scene: DocumentSnapshot, person: ObjectID, head: MeshObjectData,
                                          names: [String], signed: Bool) -> [ShapeKey] {
        let groups = Dictionary(grouping: head.shapeKeys, by: \.name)
        var driven = Set(head.faceControls.flatMap { $0.links.map(\.shapeKeyID) })
        for clip in scene.clips.values {
            for track in clip.tracks {
                if case let .shapeKeyWeight(owner, key) = track.target, owner == person {
                    driven.insert(key)
                }
            }
        }
        let properties = (scene.propertyAnimation?.curves.map(\.target) ?? []) +
            (scene.propertyAnimation?.drivers.map(\.target) ?? [])
        return names.compactMap { name in
            guard let matches = groups[name], matches.count == 1, let key = matches.first,
                  (key.range == 0...1 || (signed && key.range == -1...1)),
                  key.range.contains(key.weight), !key.vertexDeltas.isEmpty,
                  key.basis == nil, key.area == nil, !key.isMuted, !key.isSolo,
                  !driven.contains(key.id), !properties.contains(where: {
                      $0.channel == .shapeWeight && $0.owner == person.rawValue && $0.element == key.id.rawValue
                  }) else { return nil }
            return key
        }
    }

    public enum Region: String, CaseIterable, Sendable {
        case all = "All", eyes = "Eyes", nose = "Nose", cheeks = "Cheeks", mouth = "Mouth", profile = "Profile"

        public static func of(_ name: String) -> Self {
            switch name {
            case "Mouth width", "Lip fullness", "Lip contour", "Mouth surround", "Lip anatomy", "Dental character": .mouth
            case "Cheek plane", "Malar volume", "Cheeks and folds", "Cheekbone arc", "Midface volume",
                 "Cheek compression lines", "Skin relief", "Skin transitions", "Surface • volume", "Scan relief": .cheeks
            case "Nasal length", "Alar width", "Bridge arch", "Alar structure", "Nose planes": .nose
            case "Eye spacing", "Eye size", "Lid opening", "Eye tilt", "Orbital depth", "Brow ridge",
                 "Brow contour", "Orbital shape", "Lid softness", "Lower lid roll", "Eye • rest", "Brow finesse": .eyes
            case "Lid contour", "Orbital fold", "Iris scale", "Lash curl", "Canthal tilt", "Orbital support",
                 "Eye alignment", "Brow relief", "Upper lid drape", "Lower lid contour", "Inner corner taper",
                 "Upper lid fold", "Outer corner softness", "Upper lid cushion": .eyes
            case "Nose projection", "Nasal contour", "Nostril roll", "Tip projection", "Nostril rims": .nose
            case "Cheek contour", "Upper cheek blend", "Nose to cheek", "Lower lid to cheek": .cheeks
            default: .profile
            }
        }
    }

    public static func controls(in keys: [ShapeKey]) -> [ShapeKey] {
        let groups = Dictionary(grouping: keys, by: \.name)
        func unique(_ name: String) -> ShapeKey? {
            guard let matches = groups[name], matches.count == 1 else { return nil }
            return matches[0]
        }
        var result = required.compactMap(unique)
        guard result.count == required.count else { return [] }
        for pass in passes {
            let members = pass.compactMap(unique)
            if members.count == pass.count { result += members }
        }
        return result
    }
}
