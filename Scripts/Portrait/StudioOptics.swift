import Foundation
import PolyCore
import simd

/// Run on a freshly generated natural portrait before making it editable.
/// No second eye mesh. The original pupil and iris stay on the gaze morphs.
enum StudioOptics {
    typealias Point = SIMD3<Double>

    static func apply(to input: DocumentSnapshot, bodyID: ObjectID) throws -> DocumentSnapshot {
        guard let object = input.objects[bodyID], let figure = object.figure, figure.face.style == .natural,
            let data = object.kind.meshData
        else {
            throw PolyCoreError.invalidOperation("Expected a generated natural Studio body")
        }
        func slot(_ part: CharacterBody.Part) throws -> (UInt32, MaterialResource) {
            for (i, id) in data.materialSlots.enumerated() {
                if let id, let material = input.materials[id], material.name == object.name + " " + part.title {
                    return (UInt32(i), material)
                }
            }
            throw PolyCoreError.invalidOperation("Missing generated surface " + part.title)
        }
        let (_, iris) = try slot(.eyes)
        let (_, dark) = try slot(.pupils)
        let (_, sclera) = try slot(.eyeWhites)
        let (_, face) = try slot(.skin)
        guard let binding = iris.baseColorTexture, let texture = input.images[binding.imageID],
            texture.name == "Studio iris fibers", iris.normalTexture == nil,
            let base = face.baseColorTexture, let pigment = input.images[base.imageID],
            pigment.name == "Studio complexion",
            let packed = face.metallicRoughnessTexture, let wet = input.images[packed.imageID],
            wet.name == "Studio lid moisture",
            let whites = sclera.baseColorTexture, input.images[whites.imageID]?.name == "Studio scleral tint",
            dark.baseColorTexture == nil
        else { return input }
        var scene = input
        let (fibers, relief) = try irisMaps.get()
        scene.images[fibers.id] = fibers
        scene.images[relief.id] = relief
        var color = binding
        var normal = binding
        color.imageID = fibers.id
        normal.imageID = relief.id
        scene.materials[iris.id]?.baseColorTexture = color
        scene.materials[iris.id]?.normalTexture = normal
        scene.materials[iris.id]?.normalScale = 1
        // Gloss belongs to the moving globe. Do not bake a fixed highlight into the iris.
        for surface in [iris, dark, sclera] {
            let lens = surface.id != sclera.id
            scene.materials[surface.id]?.roughnessFactor = lens ? 0.162 : 0.26
            scene.materials[surface.id]?.ior = 1.376
            scene.materials[surface.id]?.clearcoatFactor = lens ? 1 : 0.7
            scene.materials[surface.id]?.clearcoatRoughness = lens ? 0.068 : 0.14
        }
        let (lid, margin) = try lidMaps(pigment, wet)
        scene.images[lid.id] = lid
        scene.images[margin.id] = margin
        scene.materials[face.id]?.baseColorTexture?.imageID = lid.id
        scene.materials[face.id]?.metallicRoughnessTexture?.imageID = margin.id

        return try applyLashes(to: scene, bodyID: bodyID)
    }

    /// v7 already supplies the atlas and optics. Call only this step.
    static func applyLashes(to input: DocumentSnapshot, bodyID: ObjectID) throws -> DocumentSnapshot {
        guard var object = input.objects[bodyID], let figure = object.figure, figure.face.style == .natural,
            var data = object.kind.meshData, let mesh = input.meshes[data.meshID]
        else {
            throw PolyCoreError.invalidOperation("Expected a generated natural Studio body")
        }
        func slot(_ part: CharacterBody.Part) throws -> (UInt32, MaterialResource) {
            for (i, id) in data.materialSlots.enumerated() {
                if let id, let material = input.materials[id], material.name == object.name + " " + part.title {
                    return (UInt32(i), material)
                }
            }
            throw PolyCoreError.invalidOperation("Missing generated surface " + part.title)
        }
        let (eye, _) = try slot(.eyes)
        let (pupil, _) = try slot(.pupils)
        let (white, _) = try slot(.eyeWhites)
        let (skin, _) = try slot(.skin)
        let (_, brow) = try slot(.brows)
        var scene = input
        guard
            !data.materialSlots.contains(where: {
                $0.flatMap { input.materials[$0]?.name } == object.name + " Lid lashes"
            })
        else { return input }
        // A fitted body may already carry brush work. Never replace it.
        if scene.grooms[bodyID] == nil, figure.face[.lashes] > -0.99 {
            guard
                let lashes = try lashGroom(
                    mesh: mesh, figure: figure, skin: skin, eyeSlots: [eye, pupil, white],
                    slot: UInt32(data.materialSlots.count))
            else { return scene }
            guard let joined = try appendLashes(lashes, on: mesh, data: &data) else { return scene }
            let material = MaterialResource(
                name: object.name + " Lid lashes", baseColorFactor: brow.baseColorFactor, metallicFactor: 0,
                roughnessFactor: 0.64)
            scene.materials[material.id] = material
            data.materialSlots.append(material.id)
            object.kind = .mesh(data)
            scene.objects[bodyID] = object
            scene.meshes[data.meshID] = joined
        }
        return scene
    }

    private static func image(_ name: String, _ pixels: [UInt8], _ side: Int, _ color: Bool) throws -> ImageResource
    {
        let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: side, height: side, isSRGB: color)
            .get()
        return ImageResource(name: name, format: .png, width: side, height: side, encodedBytes: bytes)
    }

    private static let irisMaps = Result { try makeIris() }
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
    private static func lidMaps(_ pigment: ImageResource, _ moisture: ImageResource) throws -> (
        ImageResource, ImageResource
    ) {
        guard let a = ColorService.decodeRGBA8(data: pigment.encodedBytes, isSRGB: true),
            let b = ColorService.decodeRGBA8(data: moisture.encodedBytes, isSRGB: false),
            a.width == a.height, a.width == b.width, a.height == b.height
        else {
            throw PolyCoreError.invalidOperation("Expected matching portrait atlases")
        }
        var tint = a.bytes
        var wet = b.bytes
        let n = a.width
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
        return try (image("Lid folds", tint, n, true), image("Wet lid margins", wet, n, false))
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
    static func lashGroom(mesh: MeshHandle, figure: FigureShape, skin: UInt32, eyeSlots: Set<UInt32>, slot: UInt32)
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
                let x = side * (mark.x - 0.5) * unit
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
                    * (1 + 0.38 * figure.face[.lashes] + 0.16 * figure.face[.lashTips])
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
            on: mesh, hits: hits, length: 0.004, radius: unit * 0.00039, segments: 5)
        return try groom.applyingSolvedGuides(tips, on: mesh)
    }
}
