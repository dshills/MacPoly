import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

/// A sampling target, never a substitute for tracing the ray. CPU hits use
/// world coordinates. Metal hits use camera-relative coordinates.
struct WindowTarget: Sendable {
    let center, x, y: SIMD3<Float>
    let area: Float

    static func largest(in packet: RenderPacket, forRender: Bool, cameraRelative: Bool) -> WindowTarget? {
        var area: Float = 0
        var best: WindowTarget?
        for instance in packet.instances where forRender ? instance.renderVisible : instance.viewportVisible {
            guard instance.materialSlots.count == 1, let id = instance.materialSlots[0],
                  let glass = packet.materials[id], !glass.isWater, glass.transmissionFactor >= 0.65, glass.roughnessFactor <= 0.25,
                  let box = packet.meshes[instance.contentKey]?.localBounds, box.isValid else { continue }
            let w = instance.worldMatrix
            let m = cameraRelative ? instance.cameraRelativeModelMatrix
                : simd_float4x4(SIMD4<Float>(w[0]), SIMD4<Float>(w[1]), SIMD4<Float>(w[2]), SIMD4<Float>(w[3]))
            let extent = SIMD3<Float>(box.extents)
            let sides = (0..<3).map { m[$0].xyz * extent[$0] }.sorted { simd_length_squared($0) > simd_length_squared($1) }
            let x = sides[0], y = sides[1], width = simd_length(x), height = simd_length(y)
            let a = width * height
            guard a > area, a.isFinite, height >= 0.15, simd_length(sides[2]) <= 0.12 * height,
                  abs(simd_dot(x,y)) < 1e-5 * a else { continue }
            let center = (m * SIMD4(SIMD3<Float>(box.center), 1)).xyz
            guard center.x.isFinite, center.y.isFinite, center.z.isFinite else { continue }
            area = a
            best = WindowTarget(center: center, x: x, y: y, area: area)
        }
        return best
    }

    /// Mix a uniform point on the pane with the ordinary visible-normal draw.
    /// Keep at least a quarter of the draws for light outside the rectangle.
    func glossShare(at point: SIMD3<Float>, normal: SIMD3<Float>, alpha: Float) -> Float {
        guard alpha > 0.04 else { return 0 }
        let offset = center - point
        guard simd_dot(offset, normal) > 0 else { return 0 }
        let depth = abs(simd_dot(offset, simd_normalize(simd_cross(x, y))))
        guard depth > 1e-4 else { return 0 }
        let r2 = simd_length_squared(offset)
        let solidAngle = area * depth / (r2 * sqrt(r2))
        func ramp(_ t: Float) -> Float {
            let u = min(1, max(0, t))
            return u*u*(3-2*u)
        }
        return (0.75 - 0.25*ramp((solidAngle-0.1)/0.5))*ramp((alpha-0.04)/0.16)
    }

    /// Area density converted to solid angle. For a draw from the pane
    /// the point is known to be inside, even at a rounded boundary.
    func density(from point: SIMD3<Float>, along ray: SIMD3<Float>, sampledPane: Bool) -> Float {
        let axis = simd_normalize(simd_cross(x, y))
        let projection = simd_dot(axis, ray)
        let offset = center - point
        let depth = simd_dot(axis, offset)
        guard depth * projection > 0 else { return 0 }
        let distance = depth / projection
        if !sampledPane {
            let delta = distance * ray - offset
            guard abs(simd_dot(delta, x)) <= 0.5 * simd_length_squared(x),
                  abs(simd_dot(delta, y)) <= 0.5 * simd_length_squared(y) else { return 0 }
        }
        return distance * distance / (area * abs(projection))
    }
}

/// Where the bright parts of a sky are, so that the ray tracer can aim at them instead of meeting them by chance.
/// It changes only where rays go. What each ray counts for makes up for that, so the brightness stays the same.
final class SkyAim: @unchecked Sendable {
    /// Matches the reading in `ptSkyDraw`: a header of 8 words, one running sum over the rows, and one along each row.
    let buffer: any MTLBuffer
    let width: Int, height: Int
    /// The part of all light that is far above the average.
    let share: Float

    /// Skies with less than this in bright parts are left to chance, which finds them well enough.
    private static let leastShare: Float = 0.05
    private static let mostColumns = 1024

    /// Use the largest clear window as a sampling target, even under an overcast sky.
    /// The actual rays still trace through the pane, its frame and anything outside.
    /// All points are relative to the acceleration structure's anchor, just like hits.
    init?(windowIn packet: RenderPacket, forRender: Bool, device: any MTLDevice) {
        guard let target = WindowTarget.largest(in: packet, forRender: forRender, cameraRelative: true) else { return nil }
        let center = target.center, x = target.x, y = target.y
        // Word 7 selects the aperture proposal. Words 8 and 9 form a valid 1x1 CDF.
        let words: [Float] = [1, 1, 0, 1, 0, 0, 0, target.area, 1, 1, center.x, center.y, center.z,
                              x.x, x.y, x.z, y.x, y.y, y.z]
        guard let made = device.makeBuffer(bytes: words, length: words.count * 4, options: .storageModeShared) else { return nil }
        made.label = "Window light"
        (buffer, width, height, share) = (made, 1, 1, 0)
    }

    /// Nil for a sky without bright parts.
    init?(_ texture: any MTLTexture, device: any MTLDevice) {
        guard texture.pixelFormat == .rgba16Float, texture.storageMode == .shared, texture.width > 1, texture.height > 1 else { return nil }
        let step = max(1, (texture.width + Self.mostColumns - 1) / Self.mostColumns)
        // Rounded up, so that no cell is wider than a step. The shader takes all cells to be equally wide, so where a side is no
        // multiple of the step, the cells end inside points of the picture. Those points count for both cells by the part in each.
        let w = (texture.width + step - 1) / step, h = (texture.height + step - 1) / step
        let columns = Self.places(of: texture.width, in: w), lines = Self.places(of: texture.height, in: h)
        var light = [Float](repeating: 0, count: w * h)
        var rows = [Float16](repeating: 0, count: texture.width * 4 * step)
        for first in stride(from: 0, to: texture.height, by: step) {
            let count = min(step, texture.height - first)
            rows.withUnsafeMutableBytes { raw in
                texture.getBytes(raw.baseAddress!, bytesPerRow: texture.width * 8,
                                 from: MTLRegionMake2D(0, first, texture.width, count), mipmapLevel: 0)
            }
            rows.withUnsafeBufferPointer { cells in
                for row in 0..<count {
                    let line = lines[first + row]
                    for (x, column) in columns.enumerated() {
                        let i = (row * texture.width + x) * 4
                        let value = 0.2126 * Float(cells[i]) + 0.7152 * Float(cells[i + 1]) + 0.0722 * Float(cells[i + 2])
                        guard value.isFinite, value > 0 else { continue }
                        let at = line.cell * w + column.cell
                        light[at] += value * line.part * column.part
                        if column.part < 1 { light[at + 1] += value * line.part * (1 - column.part) }
                        guard line.part < 1 else { continue }
                        light[at + w] += value * (1 - line.part) * column.part
                        if column.part < 1 { light[at + w + 1] += value * (1 - line.part) * (1 - column.part) }
                    }
                }
            }
        }
        let part = Float(Double(w * h) / Double(texture.width * texture.height))
        for i in light.indices { light[i] *= part }
        // The sky is read smoothly between its points, so light reaches a little into the neighbors.
        light = Self.spread(light, w, h)

        let cell = 2 * Float.pi * Float.pi / Float(w * h)
        let sines = (0..<h).map { sin((Float($0) + 0.5) / Float(h) * .pi) }
        var total: Float = 0
        for y in 0..<h { total += light[(y * w)..<((y + 1) * w)].reduce(0, +) * sines[y] * cell }
        let mean = total / (4 * .pi)
        guard mean > 1e-9, mean.isFinite else { return nil }

        var peaks: Float = 0, bright: Float = 0, middle = SIMD3<Float>.zero
        let turns = (0..<w).map { x -> SIMD2<Float> in let a = ((Float(x) + 0.5) / Float(w) - 0.5) * 2 * .pi; return SIMD2(cos(a), sin(a)) }
        var words = [Float](repeating: 0, count: 8 + h + w * h)
        for y in 0..<h {
            let up = cos((Float(y) + 0.5) / Float(h) * .pi), solid = sines[y] * cell
            var row: Float = 0
            for x in 0..<w {
                let value = light[y * w + x], above = max(0, value - mean)
                if value > 4 * mean { peaks += (value - 4 * mean) * solid }
                row += above
                words[8 + h + y * w + x] = row
                middle += SIMD3(sines[y] * turns[x].x, up, sines[y] * turns[x].y) * (above * solid)
            }
            if row > 0 { for x in 0..<w { words[8 + h + y * w + x] /= row } }
            words[8 + h + y * w + w - 1] = 1
            bright += row * solid
            words[8 + y] = bright
        }
        share = peaks / total
        guard share >= Self.leastShare, bright > 0 else { return nil }
        for y in 0..<h { words[8 + y] /= bright }
        words[8 + h - 1] = 1
        middle /= bright
        words[0] = Float(w); words[1] = Float(h)
        words[2] = bright; words[3] = max(0, total - bright) / (4 * .pi)
        words[4] = middle.x; words[5] = middle.y; words[6] = middle.z
        guard let made = device.makeBuffer(bytes: words, length: words.count * 4, options: .storageModeShared) else { return nil }
        made.label = "Bright parts of the sky"
        (buffer, width, height) = (made, w, h)
    }

    /// The cell in which each point along one side begins, and the part of the point that lies in it. The rest lies in the next cell.
    /// There are at least as many points as cells, so none reaches further. The last one ends with the last cell.
    private static func places(of points: Int, in cells: Int) -> [(cell: Int, part: Float)] {
        (0..<points).map { i in
            let cell = i * cells / points
            return (cell, min(1, Float((cell + 1) * points - i * cells) / Float(cells)))
        }
    }

    /// Weights 1, 6, 1 in both directions: the average of a straight blend between points. Rows end, columns go around.
    private static func spread(_ light: [Float], _ w: Int, _ h: Int) -> [Float] {
        var across = light, both = light
        for y in 0..<h { for x in 0..<w { across[y * w + x] = (light[y * w + (x + w - 1) % w] + 6 * light[y * w + x] + light[y * w + (x + 1) % w]) / 8 } }
        for y in 0..<h { for x in 0..<w { both[y * w + x] = (across[max(0, y - 1) * w + x] + 6 * across[y * w + x] + across[min(h - 1, y + 1) * w + x]) / 8 } }
        return both
    }
}
