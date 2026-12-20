import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import simd
import UniformTypeIdentifiers

/// Object-local CPU Gaussian splatting for accurate inspection of an imported
/// source. This is independent of the scene's mesh shading and lighting.
public struct SplatPreview: Sendable {
    public let width: Int
    public let height: Int
    public let drawn: Int
    public let rgba: Data  // sRGB, premultiplied

    private static let factors: [Float] = {
        var table = [Float](repeating: 0, count: 25)
        for l in 0...4 {
            var ratio: Float = 1
            for m in 0...l {
                if m > 0 { ratio /= Float((l - m + 1) * (l + m)) }
                let factor = Float((2*l + 1) * (m == 0 ? 1 : 2)) / (4 * .pi)
                table[l*l + l + m] = sqrt(factor * ratio)
            }
        }
        return table
    }()

    /// Real SH ordered by degree then signed order. The complex powers
    /// include (1-z²)^(m/2), so no longitude or pole division is necessary.
    static func radiance(_ cloud: GaussianCloud, index: Int, sample: GaussianSplat,
                         direction d: SIMD3<Float>) -> SIMD3<Float> {
        var color = 0.5 + sample.dc * factors[0]
        let degree = cloud.info.degree
        if degree == 0 { return simd_max(.zero, color) }
        var power = SIMD2<Float>(1, 0)
        for m in 0...degree {
            if m != 0 {
                power = (power*d.x + SIMD2(-power.y, power.x)*d.y) * Float(1-2*m)
            }
            var prev: Float = 0, p: Float = 1
            for l in m...degree {
                if l != 0 {
                    let k = l*l + l
                    let weight = power * (factors[k + m] * p)
                    color += cloud.coefficient(k + m - 1, at: index)! * weight.x
                    if m != 0 { color += cloud.coefficient(k - m - 1, at: index)! * weight.y }
                }
                let next = (Float(2*l+1)*d.z*p - Float(l+m)*prev) / Float(l+1-m)
                prev = p
                p = next
            }
        }
        return simd_max(.zero, color)
    }

    public init(cloud: GaussianCloud, width: Int = 768, height: Int = 512,
                yaw: Float = 0, pitch: Float = 15, zoom: Float = 1) throws {
        guard (16...2048).contains(width), (16...2048).contains(height),
              (-360...360).contains(yaw), (-89...89).contains(pitch), (0.05...20).contains(zoom) else {
            throw ExchangeError.invalidInput("Use 16–2048 pixels per side, yaw ±360°, pitch ±89°, zoom 0.05–20.")
        }
        let info = cloud.info
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: width*height*20 + info.count*32))
        defer { lease.release() }
        let focus = cloud.framing
        let rotation = simd_quatf(angle: yaw * .pi / 180, axis: [0,1,0]) *
                       simd_quatf(angle: -pitch * .pi / 180, axis: [1,0,0])
        let camera = simd_float3x3(rotation)
        let eye = focus.center + camera[2] * (2.8 * focus.radius / zoom)
        let focal = Float(min(width, height)) * 1.1
        let center = SIMD2(Float(width) / 2, Float(height) / 2)
        struct Item { let depth: Float, index: Int }
        var order = [Item]()
        order.reserveCapacity(info.count)
        for i in 0..<info.count {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            let sample = cloud.sample(i)!
            let depth = simd_dot(eye - sample.center, camera[2])
            if depth > focus.radius * 0.001 && sample.opacity > 0 {
                order.append(.init(depth: depth, index: i))
            }
        }
        order.sort { $0.depth == $1.depth ? $0.index < $1.index : $0.depth > $1.depth }
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        var budget = 256_000_000
        var drawn = 0
        for (k,item) in order.enumerated() {
            if k.isMultiple(of: 512) { try Task.checkCancellation() }
            let sample = cloud.sample(item.index)!
            let d = sample.center - eye
            let u = simd_dot(d, camera[0]) / item.depth
            let v = simd_dot(d, camera[1]) / item.depth
            let mu = center + SIMD2(u,-v)*focal
            // Project the oriented 3D covariance by the perspective Jacobian.
            // Clamp only its slope to bound near-plane off-axis growth.
            let basis = simd_float3x3(sample.rotation).transpose
            let dx = camera[0] + camera[2] * max(-2,min(2,u))
            let dy = -camera[1] - camera[2] * max(-2,min(2,v))
            let scaled = sample.sigma * (focal / item.depth)
            let a = (basis * dx) * scaled, b = (basis * dy) * scaled
            let xx = simd_dot(a,a), xy = simd_dot(a,b), yy = simd_dot(b,b)
            let sx = xx + 0.3, sy = yy + 0.3
            let det = sx * sy - xy * xy
            guard det.isFinite, det > 0 else { continue }
            let alpha = sample.opacity * (info.antialiased ? sqrt(max(0,(xx*yy-xy*xy) / det)) : 1)
            if alpha < 1/255 { continue }
            let radius = SIMD2(sqrt(sx),sqrt(sy)) * 3
            let lo = simd_max(.zero, mu - radius)
            let hi = simd_min(SIMD2(Float(width),Float(height)), mu + radius)
            guard hi.x > lo.x && hi.y > lo.y else { continue }
            let x0 = Int(lo.x), x1 = Int(ceil(hi.x)), y0 = Int(lo.y), y1 = Int(ceil(hi.y))
            budget -= (x1-x0)*(y1-y0)
            guard budget >= 0 else {
                throw ExchangeError.invalidInput("Projected splats exceed 256 million pixel visits. Zoom out or reduce resolution.")
            }
            drawn += 1
            let rgb = Self.radiance(cloud, index: item.index, sample: sample, direction: simd_normalize(d))
            let color = SIMD4(rgb, 1)
            let inv = SIMD3(sy,-2*xy,sx) / det
            for y in y0..<y1 {
                let yOffset = Float(y) + 0.5 - mu.y
                let row = y * width
                for x in x0..<x1 {
                    let xOffset = Float(x) + 0.5 - mu.x
                    let distance = (inv.x*xOffset + inv.y*yOffset)*xOffset + inv.z*yOffset*yOffset
                    if distance > 9 { continue }
                    let opacity = min(0.99, alpha * exp(-0.5 * distance))
                    pixels[row+x] = color * opacity + pixels[row+x] * (1-opacity)
                }
            }
        }
        var output = Data(count: pixels.count*4)
        output.withUnsafeMutableBytes { (ptr: UnsafeMutableRawBufferPointer) in
            let words = ptr.bindMemory(to: UInt8.self)
            for (i,p) in pixels.enumerated() {
                let v = simd_clamp(p, .zero, SIMD4(repeating: min(1,p.w))) * 255
                for j in 0..<4 { words[4*i+j] = UInt8(clamping: Int(v[j].rounded())) }
            }
        }
        self.drawn = drawn
        self.width = width
        self.height = height
        self.rgba = output
    }

    public func image() throws -> CGImage {
        guard let provider = CGDataProvider(data: rgba as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: 4*width, space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw ExchangeError.ioFailure("Could not create the splat image.")
        }
        return image
    }

    public func writePNG(to url: URL, overwrite: Bool = false) throws {
        let bytes = NSMutableData()
        guard url.pathExtension.lowercased() == "png",
              let writer = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw ExchangeError.invalidInput("Choose a local .png file.")
        }
        CGImageDestinationAddImage(writer, try image(), nil)
        guard CGImageDestinationFinalize(writer) else { throw ExchangeError.ioFailure("PNG encoding failed.") }
        try ExchangeFiles(url).publish(bytes as Data, overwrite: overwrite)
    }
}
