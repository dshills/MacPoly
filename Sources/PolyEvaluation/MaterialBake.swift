import Foundation
import simd
import PolyCore

public extension ShaderGraphCompiler {
    /// Bake in the graph's UV plane. Unlike projection from a mesh, this has no
    /// cage or second coordinate set. Reject an ambiguous binding before work.
    static func bakeMaterial(_ material: MaterialResource, images: [ImageID: ImageResource],
                             width: Int = 256, height: Int = 256) throws -> BakedShaderTextures {
        let ir = try MaterialIR.compile(material: material)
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
        // Each worker owns its rows and register file. Keep cancellation
        // responsive on large manual bakes as well as small live previews.
        let base = NodePixels(count: width * height * 4)
        let packed = NodePixels(count: width * height * 4)
        let chunk = 8, band = 128
        for start in stride(from: 0, to: height, by: band) {
            try Task.checkCancellation()
            let end = min(start + band, height)
            DispatchQueue.concurrentPerform(iterations: (end - start + chunk - 1) / chunk) { [maps] part in
                var registers: [MaterialIR.Register] = []
                registers.reserveCapacity(ir.instructions.count)
                let row = start + part * chunk
                for y in row..<min(row + chunk, end) {
                    for x in 0..<width {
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
                    }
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
