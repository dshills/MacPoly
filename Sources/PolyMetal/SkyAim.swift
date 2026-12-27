import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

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
        var area: Float = 0
        var words: [Float] = []
        for instance in packet.instances where forRender ? instance.renderVisible : instance.viewportVisible {
            guard instance.materialSlots.count == 1, let id = instance.materialSlots[0],
                  let glass = packet.materials[id], !glass.isWater, glass.transmissionFactor >= 0.65, glass.roughnessFactor <= 0.25,
                  let box = packet.meshes[instance.contentKey]?.localBounds, box.isValid else { continue }
            let m = instance.cameraRelativeModelMatrix
            let extent = SIMD3<Float>(box.extents)
            let sides = (0..<3).map { m[$0].xyz * extent[$0] }.sorted { simd_length_squared($0) > simd_length_squared($1) }
            let x = sides[0], y = sides[1], width = simd_length(x), height = simd_length(y)
            let a = width * height
            guard a > area, a.isFinite, height >= 0.15, simd_length(sides[2]) <= 0.12 * height,
                  abs(simd_dot(x,y)) < 1e-5 * a else { continue }
            let center = (m * SIMD4(SIMD3<Float>(box.center), 1)).xyz
            guard center.x.isFinite, center.y.isFinite, center.z.isFinite else { continue }
            area = a
            // A zero sky weight disables HDR sampling. Word 7 selects the
            // aperture proposal for diffuse and rough glossy rays. Words 8 and 9 form a valid 1x1 CDF.
            words = [1, 1, 0, 1, 0, 0, 0, a, 1, 1, center.x, center.y, center.z,
                     x.x, x.y, x.z, y.x, y.y, y.z]
        }
        guard area > 0, let made = device.makeBuffer(bytes: words, length: words.count * 4, options: .storageModeShared) else { return nil }
        made.label = "Window light"
        (buffer, width, height, share) = (made, 1, 1, 0)
    }

    /// Nil for a sky without bright parts.
    init?(_ texture: any MTLTexture, device: any MTLDevice) {
        guard texture.pixelFormat == .rgba16Float, texture.storageMode == .shared, texture.width > 1, texture.height > 1 else { return nil }
        let step = max(1, (texture.width + Self.mostColumns - 1) / Self.mostColumns)
        let w = texture.width / step, h = max(1, texture.height / step)
        var light = [Float](repeating: 0, count: w * h)
        var rows = [Float16](repeating: 0, count: texture.width * 4 * step)
        for y in 0..<h {
            let actualRows = min(step, texture.height - y * step)
            guard actualRows > 0 else { continue }
            rows.withUnsafeMutableBytes { raw in
                texture.getBytes(raw.baseAddress!, bytesPerRow: texture.width * 8,
                                 from: MTLRegionMake2D(0, y * step, texture.width, actualRows), mipmapLevel: 0)
            }
            let invArea = 1.0 / Float(actualRows * step)
            rows.withUnsafeBufferPointer { cells in
                for x in 0..<w {
                    var sum: Float = 0
                    for row in 0..<actualRows {
                        for column in 0..<step {
                            let i = (row * texture.width + x * step + column) * 4
                            let value = 0.2126 * Float(cells[i]) + 0.7152 * Float(cells[i + 1]) + 0.0722 * Float(cells[i + 2])
                            if value.isFinite { sum += max(0, value) }
                        }
                    }
                    light[y * w + x] = sum * invArea
                }
            }
        }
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

    /// Weights 1, 6, 1 in both directions: the average of a straight blend between points. Rows end, columns go around.
    private static func spread(_ light: [Float], _ w: Int, _ h: Int) -> [Float] {
        var across = light, both = light
        for y in 0..<h { for x in 0..<w { across[y * w + x] = (light[y * w + (x + w - 1) % w] + 6 * light[y * w + x] + light[y * w + (x + 1) % w]) / 8 } }
        for y in 0..<h { for x in 0..<w { both[y * w + x] = (across[max(0, y - 1) * w + x] + 6 * across[y * w + x] + across[min(h - 1, y + 1) * w + x]) / 8 } }
        return both
    }
}
