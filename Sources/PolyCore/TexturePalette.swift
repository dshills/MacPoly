import Foundation
import simd

/// Finds out whether a material's color picture is a palette, which gives every part of a low-poly model one flat color, and
/// which colors cover the most surface.
private struct SheetReader {
    /// One color of the picture and where it is used.
    struct Tone {
        /// sRGB, from 0 to 1.
        var color: SIMD3<Double>
        /// Square meters on each object.
        var areas: [ObjectID: Double]
        var area: Double

        var linear: SIMD3<Double> { SIMD3(Self.linear(color.x), Self.linear(color.y), Self.linear(color.z)) }
        private static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    }

    /// More colors than this are a painted picture. More tones than rows would each cost time in every pixel.
    static let maximumColors = 48, maximumTones = 12
    /// Shapes with more faces are not low-poly, and reading them would take long.
    static let maximumFaces = 60_000
    private static let flat = 24, smooth = 12

    /// Several materials often share one picture, and many objects one shape.
    private var pictures = [ImageID: TexturePaintCanvas?]()
    private struct Place: Hashable { let mesh: MeshID, slot: Int, image: ImageID }
    /// Area of each color, before the object's scale. Nil where a face shows more than one color.
    private var shapes = [Place: [Int: (sum: SIMD3<Double>, area: Double)]?]()

    /// Whether the only picture is one of colors, so that it could be a palette.
    static func mayBePalette(_ material: MaterialResource) -> Bool {
        guard let binding = material.baseColorTexture, binding.udimTiles == nil, material.realSize == nil, binding.wrapS == .repeat, binding.wrapT == .repeat, material.shaderGraph == nil, material.surfacePattern == .none else { return false }
        var plain = material
        plain.baseColorTexture = nil
        return plain.referencedImageIDs.isEmpty
    }

    /// The tones from the largest area to the smallest, or nil when the picture is no palette on these objects.
    mutating func tones(of material: MaterialResource, uses: [(object: ObjectID, slot: Int)], in snapshot: DocumentSnapshot) throws -> [Tone]? {
        guard Self.mayBePalette(material), let binding = material.baseColorTexture, let image = snapshot.images[binding.imageID] else { return nil }
        if pictures[image.id] == nil {
            var canvas: TexturePaintCanvas?
            if image.width <= 4096, image.height <= 4096 { canvas = try? TexturePaintCanvas(decoding: image) }
            pictures[image.id] = .some(canvas)
        }
        guard let canvas = pictures[image.id] ?? nil else { return nil }
        var colors = [Int: (sum: SIMD3<Double>, areas: [ObjectID: Double], area: Double)]()
        for use in uses {
            try Task.checkCancellation()
            guard let object = snapshot.objects[use.object], let data = object.kind.meshData, let mesh = snapshot.meshes[data.meshID] else { continue }
            guard (binding.uvLayerID ?? mesh.renderUVLayerID) == mesh.activeUVLayerID else { return nil }
            let place = Place(mesh: data.meshID, slot: use.slot, image: image.id)
            if shapes[place] == nil { shapes[place] = .some(Self.read(mesh, slot: use.slot, slots: data.materialSlots.count, canvas)) }
            guard let found = shapes[place] ?? nil else { return nil }
            let scale = pow(abs(simd_determinant(snapshot.worldMatrix(objectID: use.object).upperLeft3x3)), 2.0 / 3)
            guard scale.isFinite, scale > 0 else { continue }
            for (color, part) in found {
                var known = colors[color] ?? (.zero, [:], 0)
                known.sum += part.sum * scale
                known.areas[use.object, default: 0] += part.area * scale
                known.area += part.area * scale
                colors[color] = known
            }
        }
        let sorted = colors.sorted { ($0.value.area, $1.key) > ($1.value.area, $0.key) }, whole = sorted.reduce(0) { $0 + $1.value.area }
        guard whole > 0 else { return nil }
        var covered = 0.0, needed = 0
        for one in sorted where covered < whole * 0.97 { covered += one.value.area; needed += 1 }
        guard needed <= Self.maximumColors else { return nil }
        return Self.merged(sorted.map { Tone(color: $0.value.sum / $0.value.area, areas: $0.value.areas, area: $0.value.area) })
    }

    /// Joins colors that look nearly alike, and then the smallest ones, until there are few enough.
    static func merged(_ colors: [Tone]) -> [Tone] {
        func join(_ small: Tone, into large: inout Tone) {
            let whole = large.area + small.area
            large.color = (large.color * large.area + small.color * small.area) / whole
            large.areas.merge(small.areas, uniquingKeysWith: +)
            large.area = whole
        }
        func closest(to color: SIMD3<Double>, in tones: [Tone]) -> (index: Int, distance: Double)? {
            tones.indices.map { ($0, simd_distance(tones[$0].color, color)) }.min { $0.1 < $1.1 }
        }
        var tones = [Tone]()
        for color in colors {
            if let near = closest(to: color.color, in: tones), near.distance < 0.1 || tones.count == maximumTones { join(color, into: &tones[near.index]) } else { tones.append(color) }
        }
        return tones.enumerated().sorted { ($0.element.area, $1.offset) > ($1.element.area, $0.offset) }.map(\.element)
    }

    /// Samples the center, inset vertices and edge midpoints. In a palette, each face lies in one flat color.
    private static func read(_ mesh: MeshHandle, slot: Int, slots: Int, _ canvas: TexturePaintCanvas) -> [Int: (sum: SIMD3<Double>, area: Double)]? {
        guard mesh.faceCount <= maximumFaces else { return nil }
        let corners = mesh.corners, vertices = mesh.vertices, width = canvas.width, height = canvas.height
        // The points of a mesh are found by their number, not by their place in the list.
        let places = Dictionary(vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) }, uniquingKeysWith: { a, _ in a })
        func pixel(_ x: Int, _ y: Int) -> SIMD4<Int> {
            let at = (((y % height) + height) % height * width + ((x % width) + width) % width) * 4
            return SIMD4(Int(canvas.rgba8[at]), Int(canvas.rgba8[at + 1]), Int(canvas.rgba8[at + 2]), Int(canvas.rgba8[at + 3]))
        }
        var found = [Int: (sum: SIMD3<Double>, area: Double)](), whole = 0.0, plain = 0.0
        for face in mesh.faces {
            let count = Int(face.cornerCount), first = Int(face.cornerStart)
            guard count >= 3, first + count <= corners.count, slots <= 1 || Int(face.materialSlot) == slot else { continue }
            let ring = (first..<first + count).map { corners[$0] }, points = ring.compactMap { places[$0.vertexID] }
            guard points.count == count else { continue }
            var normal = SIMD3<Double>.zero
            for i in 1..<count - 1 { normal += simd_cross(points[i] - points[0], points[i + 1] - points[0]) }
            let area = simd_length(normal) / 2
            guard area > 0, area.isFinite else { continue }
            whole += area
            let uvs = ring.map { SIMD2(Double($0.uv.x), Double($0.uv.y)) }
            guard uvs.allSatisfy({ abs($0.x) < 1e4 && abs($0.y) < 1e4 }) else { continue }
            let middle = uvs.reduce(.zero, +) / Double(count)
            // Slightly inside, because a face may reach exactly to the edge of its color.
            var looks = [middle]
            for i in 0..<count {
                looks.append(middle + (uvs[i] - middle) * 0.9)
                looks.append(middle + ((uvs[i] + uvs[(i + 1) % count]) / 2 - middle) * 0.9)
            }
            var low = SIMD4(repeating: 255), high = SIMD4(repeating: 0), sum = SIMD4(repeating: 0), isSmooth = true
            for uv in looks {
                let x = Int((uv.x * Double(width)).rounded(.down)), y = Int((uv.y * Double(height)).rounded(.down)), here = pixel(x, y)
                low = pointwiseMin(low, here)
                high = pointwiseMax(high, here)
                sum &+= here
                // Painted pictures are never quite even. A tiny palette may have a single pixel for each color.
                if width > 64, height > 64 {
                    for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                        let away = pixel(x + dx, y + dy) &- here
                        if max(abs(away.x), abs(away.y), abs(away.z)) > smooth { isSmooth = false }
                    }
                }
            }
            let range = high &- low
            guard isSmooth, low.w > 250, max(range.x, range.y, range.z) <= flat else { continue }
            plain += area
            let color = SIMD3(Double(sum.x), Double(sum.y), Double(sum.z)) / Double(looks.count) / 255
            let bin = min(Int(color.x * 32), 31) << 10 | min(Int(color.y * 32), 31) << 5 | min(Int(color.z * 32), 31)
            var known = found[bin] ?? (.zero, 0)
            known.sum += color * area
            known.area += area
            found[bin] = known
        }
        return whole > 0 && plain >= whole * 0.92 ? found : whole > 0 ? nil : [:]
    }
}

public extension DocumentSnapshot {
    /// Reads flat texture colors in descending order of approximate surface area.
    /// Keeps the original picture and UVs intact. Use PaletteSheet.images() for export.
    func texturePalette(for materialID: MaterialID) throws -> PaletteSheet? {
        guard let material = materials[materialID] else { return nil }
        var uses = [(object: ObjectID, slot: Int)]()
        for id in objectOrder {
            guard let slots = objects[id]?.kind.meshData?.materialSlots else { continue }
            for i in slots.indices where slots[i] == materialID { uses.append((id, i)) }
        }
        guard !uses.isEmpty else { return nil }
        var reader = SheetReader()
        guard let tones = try reader.tones(of: material, uses: uses, in: self) else { return nil }
        return PaletteSheet(tones.map { .init(color: $0.linear, roughness: material.roughnessFactor, metallic: material.metallicFactor) })
    }
}
