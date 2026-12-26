import Foundation
import simd
import PolyCore

public extension ShaderGraphCompiler {
    /// Bake in the graph's UV plane. Unlike projection from a mesh, this has no
    /// cage or second coordinate set. Reject an ambiguous binding before work.
    static func bakeMaterial(_ material: MaterialResource, images: [ImageID: ImageResource],
                             width: Int = 256, height: Int = 256) throws -> BakedShaderTextures {
        let ir = try MaterialIR.compile(material: material)
        return try bake(material, ir: ir, images: images, width: width, height: height, repeats: nil)
    }

    /// Higher resolution for fine patterns, without spending a full evaluation
    /// per texel on repeating checks. Unrecognized graphs retain the normal
    /// budget, and the cached map always covers the whole UV square.
    static func previewMaterial(_ material: MaterialResource, images: [ImageID: ImageResource]) throws
            -> (side: Int, textures: BakedShaderTextures) {
        let ir = try MaterialIR.compile(material: material)
        let pattern = UVPattern(ir)
        var side = pattern.preferredSide
        var lines = pattern.lines(at: side)
        while side > 16 && side * (lines?.count ?? side) * ir.instructions.count > 512_000 {
            side = side > 128 ? max(128, side / 2) : side / 2
            lines = pattern.lines(at: side)
        }
        let plan = lines.map { RepeatedLines(columns: pattern.columns, groups: $0) }
        return try (side, bake(material, ir: ir, images: images, width: side, height: side, repeats: plan))
    }

    private static func bake(_ material: MaterialResource, ir: MaterialIR, images: [ImageID: ImageResource],
                             width: Int, height: Int, repeats: RepeatedLines?) throws -> BakedShaderTextures {
        guard ir.rayPortal == nil else {
            throw PolyCoreError.invalidOperation("Ray Portal needs a traced ray. Render a frame instead of baking maps.")
        }
        guard (1...4096).contains(width), (1...4096).contains(height),
              width * height * ir.instructions.count <= 128_000_000 else {
            throw PolyCoreError.invalidOperation("Reduce shader complexity or map resolution before baking.")
        }
        var maps: [ImageID: MaterialMap] = [:]
        var bytes = 0
        for binding in material.shaderGraph?.program?.textures ?? [] {
            guard binding.uvLayerID == nil, binding.udimTiles?.isEmpty != false else {
                throw PolyCoreError.invalidOperation("A UV-plane bake needs one render map and one tile. Use mesh baking for additional maps.")
            }
            if maps[binding.imageID] != nil { continue }
            guard let image = images[binding.imageID], !image.isMissingOrCorrupt,
                  image.format != .hdr, (1...8192).contains(image.width), (1...8192).contains(image.height),
                  image.width * image.height * 4 <= 268_435_456 - bytes,
                  let rgba = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false),
                  rgba.width == image.width, rgba.height == image.height else {
                throw PolyCoreError.invalidOperation("Relink the shader images and keep the decoded inputs below 256 MiB.")
            }
            bytes += rgba.bytes.count
            maps[binding.imageID] = MaterialMap(width: rgba.width, height: rgba.height, pixels: rgba.bytes)
        }
        // Each worker owns its rows (or columns on a row-repeating square)
        // and register file. Check cancellation between bands on large bakes.
        let base = NodePixels(count: width * height * 4)
        let packed = NodePixels(count: width * height * 4)
        let samples = repeats?.groups.count ?? width
        let chunk = 8, band = 128
        for start in stride(from: 0, to: height, by: band) {
            try Task.checkCancellation()
            let end = min(start + band, height)
            DispatchQueue.concurrentPerform(iterations: (end - start + chunk - 1) / chunk) { [maps] part in
                var registers: [MaterialIR.Register] = []
                registers.reserveCapacity(ir.instructions.count)
                let row = start + part * chunk
                for outer in row..<min(row + chunk, end) {
                    for inner in 0..<samples {
                        let x: Int, y: Int
                        if let repeats {
                            let line = repeats.groups[inner][0]
                            x = repeats.columns ? line : outer
                            y = repeats.columns ? outer : line
                        } else {
                            x = inner
                            y = outer
                        }
                        let uv = SIMD2((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height))
                        let c = ir.evaluate(uv: uv, position: SIMD3(uv.x * 2 - 1, uv.y * 2 - 1, 0),
                            normal: SIMD3(0, 0, 1),
                            sample: { binding, uv in maps[binding.imageID]?.sample(uv, binding) ?? .one },
                            registers: &registers)
                        let pixel = x + y * width
                        base.set(pixel, ColorService.linearToSRGB8(Float(c.baseColor.x)),
                                 ColorService.linearToSRGB8(Float(c.baseColor.y)),
                                 ColorService.linearToSRGB8(Float(c.baseColor.z)),
                                 ColorService.linearToUInt8(Float(c.opacity)))
                        packed.set(pixel, 255, ColorService.linearToUInt8(Float(c.roughness)),
                                   ColorService.linearToUInt8(Float(c.metallic)), 255)
                        if let repeats, repeats.columns {
                            for i in repeats.groups[inner].dropFirst() {
                                let copy = i + y * width
                                base.duplicate(pixel, to: copy, count: 1)
                                packed.duplicate(pixel, to: copy, count: 1)
                            }
                        }
                    }
                }
            }
        }
        if let repeats, !repeats.columns {
            // Repeated rows can be expanded with one contiguous copy each.
            for group in repeats.groups {
                for y in group.dropFirst() {
                    base.duplicate(group[0] * width, to: y * width, count: width)
                    packed.duplicate(group[0] * width, to: y * width, count: width)
                }
            }
        }
        try Task.checkCancellation()
        let color = try base.png(width: width, height: height, srgb: true, alpha: true)
        let orm = try packed.png(width: width, height: height, srgb: false, alpha: false)
        return BakedShaderTextures(baseColorPNG: color, metallicRoughnessPNG: orm, compiledMSL: "",
                                   defaultMetallic: 1, defaultRoughness: 1)
    }
}

private extension NodePixels {
    func duplicate(_ pixel: Int, to other: Int, count: Int) {
        let p = bytes.baseAddress!
        (p + other * 4).update(from: p + pixel * 4, count: count * 4)
    }
}

private struct RepeatedLines: Sendable {
    let columns: Bool
    let groups: [[Int]]
}

/// An affine mapping preserves axis independence. With a constant checker scale,
/// the parity of floor(v * scale) completely specifies that row's contribution.
/// Color ramps, arithmetic and surface mixing consume the same scalar values in
/// equivalent rows. A Y gradient can use the same trick on columns instead.
private struct UVPattern {
    private struct Check {
        let scale: Double
        let stretch: SIMD3<Double>
        let offset: SIMD3<Double>
    }

    private var checks = [Check]()
    private var frequency = 0.0
    private(set) var columns = false
    private var reusable = true

    init(_ ir: MaterialIR) {
        let code = ir.instructions
        var active: Set<Int> = [ir.output]
        for i in code.indices.reversed() where active.contains(i) {
            active.formUnion(code[i].operands)
        }
        var x = false, y = false
        for i in code.indices where active.contains(i) {
            let entry = code[i]
            switch entry.op {
            case .checker:
                guard case .float(let scale) = code[entry.operands[1]].value,
                      code[entry.operands[1]].op == .constant else { reusable = false; continue }
                let input = code[entry.operands[0]]
                var stretch = SIMD3<Double>.one, offset = SIMD3<Double>.zero
                if input.op == .mapping,
                   code[input.operands[0]].op == .uv,
                   code[input.operands[1]].op == .constant,
                   code[input.operands[2]].op == .constant,
                   case .vec3(let s) = code[input.operands[1]].value,
                   case .vec3(let t) = code[input.operands[2]].value {
                    stretch = s
                    offset = t
                } else if input.op != .uv { reusable = false; continue }
                frequency = max(frequency, abs(scale) * max(abs(stretch.x), abs(stretch.y)))
                checks.append(Check(scale: scale, stretch: stretch, offset: offset))
            case .x: x = true
            case .y: y = true
            case .constant, .uv, .mapping, .add, .subtract, .multiply, .divide, .ramp, .alpha,
                 .principled, .glass, .emission, .world, .layer, .anisotropic, .subsurface,
                 .volume, .hair, .displacement: break
            default: reusable = false
            }
        }
        columns = y
        reusable = reusable && !(x && y) && checks.count <= 64
    }

    var preferredSide: Int {
        let limit = frequency > 32 ? 512 : frequency > 16 ? 256 : 128
        // Put check boundaries between texels when an unshifted integer
        // repeat allows it. Otherwise a few rows or columns look wider.
        if limit > 128, checks.count == 1, checks[0].offset == .zero, checks[0].stretch == .one,
           let cells = Int(exactly: frequency), cells <= limit / 2 {
            return limit / cells * cells
        }
        return limit
    }

    func lines(at side: Int) -> [[Int]]? {
        guard reusable else { return nil }
        let axis = columns ? 0 : 1
        var groups: [UInt64: [Int]] = [:]
        for i in 0..<side {
            let t = (Double(i) + 0.5) / Double(side)
            var key: UInt64 = 0
            for check in checks {
                // Match the per-instruction clamp in MaterialIR.evaluate.
                let v = min(1e6, max(-1e6, t * check.stretch[axis] + check.offset[axis]))
                key = (key << 1) | UInt64(Int64(floor(v * check.scale)) & 1)
            }
            groups[key, default: []].append(i)
        }
        return groups.count < side ? Array(groups.values) : nil
    }
}

struct MaterialMap: Sendable {
    let width: Int
    let height: Int
    let pixels: [UInt8]
    /// Color images filter in linear light, as Metal does.
    var srgb = false
    static let linear: [Double] = (0..<256).map { Double(ColorService.sRGBToLinear(Float($0) / 255)) }

    func sample(_ uv: SIMD2<Double>, _ binding: TextureBinding) -> SIMD4<Double> {
        func index(_ n: Int, _ size: Int, _ wrap: SamplerWrap) -> Int {
            switch wrap {
            case .clampToEdge: return min(size - 1, max(0, n))
            case .repeat: return (n % size + size) % size
            case .mirroredRepeat:
                let t = (n % (2 * size) + 2 * size) % (2 * size)
                return t < size ? t : 2 * size - t - 1
            }
        }
        func pixel(_ x: Int, _ y: Int) -> SIMD4<Double> {
            let i = (index(x, width, binding.wrapS) + index(y, height, binding.wrapT) * width) * 4
            if srgb {
                return SIMD4(Self.linear[Int(pixels[i])], Self.linear[Int(pixels[i + 1])], Self.linear[Int(pixels[i + 2])],
                             Double(pixels[i + 3]) / 255)
            }
            return SIMD4(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]), Double(pixels[i + 3])) / 255
        }
        let x = uv.x * Double(width) - 0.5, y = uv.y * Double(height) - 0.5
        if binding.magFilter == .nearest { return pixel(Int(floor(x + 0.5)), Int(floor(y + 0.5))) }
        let u = Int(floor(x)), v = Int(floor(y))
        let fx = x - floor(x), fy = y - floor(y)
        let a = pixel(u, v) * (1 - fx) + pixel(u + 1, v) * fx
        let b = pixel(u, v + 1) * (1 - fx) + pixel(u + 1, v + 1) * fx
        return a * (1 - fy) + b * fy
    }
}
