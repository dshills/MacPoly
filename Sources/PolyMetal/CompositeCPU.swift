import Foundation
import PolyCore
import simd

private typealias Pixel = SIMD4<Float>
private typealias Point = SIMD2<Float>
private typealias RGB = SIMD3<Float>

private extension SIMD4 where Scalar == Float {
    var rgb: RGB { RGB(x, y, z) }
    var straight: Self { w > 0 ? Pixel(rgb / w, w) : .zero }
    var associated: Self { Pixel(rgb * w, w) }
    func over(_ back: Self) -> Self { self + (1 - w) * back }
}

private func unit(_ x: Float) -> Float { min(1, max(x, 0)) }

private extension CompositeTile {
    @inline(__always)
    func at(_ x: Int, _ y: Int, _ edge: CompositeEdge = .clamp) -> Pixel {
        let i = x - region.x, j = y - region.y
        if i >= 0 && j >= 0 && i < region.width && j < region.height {
            return pixels[j * region.width + i]
        }
        if edge == .transparent { return .zero }
        return pixels[max(0, min(region.height-1, j)) * region.width + max(0, min(region.width-1, i))]
    }

    func sample(_ point: Point, _ edge: CompositeEdge) -> Pixel {
        guard point.x.isFinite, point.y.isFinite else { return .zero }
        let p = simd_clamp(point, Point(repeating: -1), Point(repeating: 16384))
        let x = Int(floorf(p.x)), y = Int(floorf(p.y))
        let fx = p.x - Float(x), fy = p.y - Float(y)
        let a = at(x,y,edge), b = at(x+1,y,edge), c = at(x,y+1,edge), d = at(x+1,y+1,edge)
        return (a + (b-a) * fx) * (1-fy) + (c + (d-c) * fx) * fy
    }
}

/// Float reference implementation. Spatial filters read from a halo, so each
/// tile uses the same source coordinates and support as a full-frame render.
public struct CompositeCPUKernel: CompositeKernel {
    public init() {}

    public func process(operation: CompositeOperation, inputs: [CompositeTile], region: FilmRegion,
                        canvas: CompositeCanvas, frame: Int) throws -> [SIMD4<Float>]? {
        try operation.validate()
        guard (1...16384).contains(canvas.width), (1...16384).contains(canvas.height),
              region.fits(canvas.width, canvas.height), inputs.count == operation.ports.count,
              inputs.allSatisfy({ $0.region.fits(canvas.width, canvas.height)
                                  && $0.pixels.count == $0.region.width * $0.region.height }) else {
            throw CompositeError("Invalid compositor region or inputs.")
        }
        let count = region.width * region.height
        let center = Point(Float(canvas.width-1), Float(canvas.height-1)) * 0.5
        let aspect = Point(Float(canvas.pixelAspect), 1)
        func map(_ body: (Int, Int) -> Pixel) -> [Pixel] {
            var result = [Pixel]()
            result.reserveCapacity(count)
            for y in region.y..<(region.y + region.height) {
                for x in region.x..<(region.x + region.width) { result.append(body(x,y)) }
            }
            return result
        }
        func unary(_ body: (Pixel) -> Pixel) -> [Pixel] {
            map { body(inputs[0].at($0,$1)) }
        }
        switch operation {
        case .input: return nil
        case .solid(let color): return [Pixel](repeating: color.associated, count: count)
        case .ellipse(let origin, let radii, let feather, let velocity):
            let c = origin + velocity * Float(frame)
            return map { x, y in
                let d = simd_length((Point(Float(x)+0.5, Float(y)+0.5) - c) / radii)
                return Pixel(repeating: feather > 0 ? unit((1-d) / feather) : (d <= 1 ? 1 : 0))
            }
        case .alpha: return unary { Pixel(repeating: $0.w) }
        case .matte(let id): return unary { Pixel(repeating: $0.x.bitPattern == id ? 1 : 0) }
        case .crypto(let name):
            var bits = FilmMatteManifest.identifier(name)
            let exponent = bits >> 23 & 255
            if exponent == 0 || exponent == 255 { bits ^= 1 << 23 }
            let target = bits
            return unary { p in
                Pixel(repeating: unit((p.x.bitPattern == target ? p.y : 0) + (p.z.bitPattern == target ? p.w : 0)))
            }
        case .mask: return map { inputs[0].at($0,$1) * unit(inputs[1].at($0,$1).x) }
        case .invert: return unary { Pixel(repeating: 1 - unit($0.x)) }
        case .over: return map { inputs[0].at($0,$1).over(inputs[1].at($0,$1)) }
        case .depthCombine:
            return map { x,y in
                let a = inputs[0].at(x,y), b = inputs[2].at(x,y)
                return inputs[1].at(x,y).x <= inputs[3].at(x,y).x ? a.over(b) : b.over(a)
            }
        case .mix(let factor):
            return map { x,y in
                let a = inputs[0].at(x,y)
                return a + (inputs[1].at(x,y) - a) * factor
            }
        case .exposure(let stops):
            let scale = exp2f(stops)
            return unary { Pixel($0.rgb * scale, $0.w) }
        case .grade(let gain, let offset, let saturation):
            return unary { p in
                let c = p.rgb * gain + offset * p.w
                let luma = RGB(repeating: simd_dot(c, RGB(0.2126,0.7152,0.0722)))
                return Pixel(luma + (c - luma) * saturation, p.w)
            }
        case .key(let key, let tolerance, let softness):
            return unary { p in
                let d = simd_distance(p.straight.rgb, key)
                return p * (softness > 0 ? unit((d - tolerance) / softness) : (d > tolerance ? 1 : 0))
            }
        case .despill(let strength):
            return unary { p in
                let green = p.y - max(p.y - max(p.x, p.z), 0) * strength
                return Pixel(p.x, green, p.z, p.w)
            }
        case .blur(let radius, let edge):
            return box(inputs[0], region, radius, edge, nil)
        case .glare(let radius, let threshold, let intensity):
            let glow = box(inputs[0], region, radius, .clamp, threshold)
            return map { x,y in
                let p = inputs[0].at(x,y)
                let extra = glow[(y-region.y)*region.width + x-region.x].rgb
                return Pixel(p.rgb + extra * intensity, p.w)
            }
        case .denoise(let radius, let strength, let guidance):
            for input in inputs {
                let r = input.region
                guard r.x <= max(0,region.x-radius), r.y <= max(0,region.y-radius),
                      r.x+r.width >= min(canvas.width,region.x+region.width+radius),
                      r.y+r.height >= min(canvas.height,region.y+region.height+radius) else {
                    throw CompositeError("Denoise needs the full neighborhood on every connected pass.")
                }
            }
            let albedo = guidance.usesAlbedo ? inputs[1] : nil
            let normal = guidance.usesNormal ? inputs[inputs.count-1] : nil
            return map { x, y in
                denoise(inputs[0], albedo: albedo, normal: normal, x: x, y: y,
                        radius: radius, strength: strength, canvas: canvas,
                        suppressOutliers: guidance == .suppressOutliers)
            }
        case .defocus(let focus, let aperture, let radius):
            return map { x,y in
                let distance = abs(inputs[1].at(x,y).x - focus) * aperture
                let r = distance.isFinite ? Int(min(distance, Float(radius))) : radius
                var sum = Pixel.zero
                for j in -r...r { for i in -r...r { sum += inputs[0].at(x+i,y+j) } }
                return sum / Float((2*r+1)*(2*r+1))
            }
        case .vectorBlur(let samples, let shutter, let radius):
            let limit = Point(repeating: Float(radius))
            return map { x,y in
                let vector = inputs[1].at(x,y)
                let motion = simd_clamp(Point(vector.x, vector.y) * shutter, -limit, limit)
                let origin = Point(Float(x), Float(y))
                var sum = Pixel.zero
                for i in 0..<samples {
                    let time = (Float(i) + 0.5) / Float(samples) - 0.5
                    sum += inputs[0].sample(origin + motion * time, .clamp)
                }
                return sum / Float(samples)
            }
        case .transform(let translation, let rotation, let scale, let edge):
            let c = cosf(rotation), s = sinf(rotation)
            return map { x,y in
                let q = (Point(Float(x),Float(y)) - center - translation) * aspect
                let rotated = Point(c*q.x + s*q.y, -s*q.x + c*q.y)
                return inputs[0].sample(rotated / scale / aspect + center, edge)
            }
        case .track(let origin, let velocity):
            let move = origin + velocity * Float(frame)
            return map { inputs[0].sample(Point(Float($0),Float($1)) - move, .transparent) }
        case .distortion(let radial):
            return map { x,y in
                let p = Point(Float(x),Float(y))
                let q = (p - center) * aspect / (Float(canvas.height) * 0.5)
                return inputs[0].sample(p + (p-center) * (radial * simd_length_squared(q)), .transparent)
            }
        case .unpremultiply: return unary { $0.straight }
        case .premultiply: return unary { $0.associated }
        case .straightGrade(let gain, let offset): return unary { Pixel($0.rgb * gain + offset, $0.w) }
        case .group(_, let operations):
            var source = inputs[0]
            for op in operations {
                guard let result = try process(operation: op, inputs: [source], region: source.region,
                                               canvas: canvas, frame: frame) else { return nil }
                source = CompositeTile(region: source.region, pixels: result)
            }
            return map { source.at($0,$1) }
        case .effect(let effect):
            return try CompositeEffectsCPU.render(effect, inputs: inputs, region: region, canvas: canvas, frame: frame)
        case .toDisplay8:
            return unary { p in
                let c = p.straight
                return Pixel(Float(ColorService.linearToSRGB8(c.x)), Float(ColorService.linearToSRGB8(c.y)),
                             Float(ColorService.linearToSRGB8(c.z)), Float(ColorService.linearToUInt8(c.w))) / 255
            }
        case .fromDisplay8:
            return unary { p in
                Pixel(ColorService.sRGBToLinear(p.x), ColorService.sRGBToLinear(p.y),
                      ColorService.sRGBToLinear(p.z), p.w).associated
            }
        case .legacyGrade(let pipeline):
            let src = inputs[0]
            var bytes = [UInt8]()
            bytes.reserveCapacity(src.pixels.count * 4)
            for p in src.pixels { for i in 0..<4 { bytes.append(ColorService.linearToUInt8(p[i])) } }
            let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: src.region.width,
                                                         height: src.region.height, transparentBackground: true)
            let output = try CompositorProcessor.process(pngData: png, pipeline: pipeline)
            return map { x,y in
                let i = ((y-src.region.y)*src.region.width + x-src.region.x) * 4
                return Pixel(Float(output.rgba8[i]), Float(output.rgba8[i+1]), Float(output.rgba8[i+2]), 255) / 255
            }
        }
    }

    // Joint bilateral filter. Compare straight colors in an exposure-relative
    // metric, average covered energy and restore the center's exact coverage.
    private func denoise(_ image: CompositeTile, albedo: CompositeTile?, normal: CompositeTile?,
                         x: Int, y: Int, radius: Int, strength: Float, canvas: CompositeCanvas,
                         suppressOutliers: Bool) -> Pixel {
        func direction(_ v: RGB) -> RGB {
            let n = simd_length_squared(v)
            return n > 1e-8 ? v / sqrtf(n) : .zero
        }
        let p = image.at(x,y)
        if strength == 0 { return p }
        if p.w <= 0 { return .zero }
        if p.w < 1e-8 { return p }
        let c = p.rgb / p.w
        let peak = simd_abs(c).max()
        let a = albedo?.at(x,y).rgb ?? .zero
        let n = direction(normal?.at(x,y).rgb ?? .zero)
        // Only remove a positive spike with no bright neighbor. Require
        // six matching surface samples and never extrapolate across a crop.
        if suppressOutliers, let albedo, let normal, c.max() > 0.15, n != .zero {
            var brightest: Float = 0
            var neighbors = Pixel.zero
            var matches = 0
            for j in max(0,y-1)...min(canvas.height-1,y+1) {
                for i in max(0,x-1)...min(canvas.width-1,x+1) where i != x || j != y {
                    let q = image.at(i,j)
                    guard q.w >= 1e-8 else { continue }
                    brightest = max(brightest, q.rgb.max() / q.w)
                    guard abs(q.w - p.w) < 0.01,
                          simd_distance_squared(albedo.at(i,j).rgb, a) < 0.01,
                          simd_dot(direction(normal.at(i,j).rgb), n) > 0.97 else { continue }
                    neighbors += q
                    matches += 1
                }
            }
            if matches >= 6 && c.max() > 2.5 * brightest + 0.08 {
                let replacement = neighbors.rgb * (p.w / neighbors.w)
                return Pixel(p.rgb * (1-strength) + replacement * strength, p.w)
            }
        }
        let spatial = 2 / Float(radius*radius)
        var sum = p
        for j in max(0,y-radius)...min(canvas.height-1,y+radius) {
            for i in max(0,x-radius)...min(canvas.width-1,x+radius) {
                if i == x && j == y { continue }
                let q = image.at(i,j)
                if q.w < 1e-8 { continue }
                let other = q.rgb / q.w
                // The dimmer pixel sets the scale so an intense emitter
                // cannot wash over adjacent shadows as its radiance rises.
                let delta = (other - c) / max(0.125, min(peak, simd_abs(other).max()))
                let opacity = q.w-p.w
                var distance = spatial * Float((x-i)*(x-i)+(y-j)*(y-j))
                distance += 3 * simd_length_squared(delta) + 8 * opacity * opacity
                if let albedo { distance += 24 * simd_length_squared(albedo.at(i,j).rgb - a) }
                if let normal { distance += 12 * simd_length_squared(direction(normal.at(i,j).rgb) - n) }
                sum += q * expf(-distance)
            }
        }
        let filtered = sum.rgb * (p.w / sum.w)
        return Pixel(p.rgb + (filtered - p.rgb) * strength, p.w)
    }

    // Double sliding sums avoid visible seams from restarting each tile's sums.
    private func box(_ src: CompositeTile, _ out: FilmRegion, _ radius: Int,
                     _ edge: CompositeEdge, _ threshold: Float?) -> [Pixel] {
        let diameter = 2*radius+1, w = out.width
        typealias Sum = SIMD4<Double>
        func read(_ x: Int, _ y: Int) -> Sum {
            let p = src.at(x,y,edge)
            if let threshold, max(p.x,p.y,p.z) <= threshold { return .zero }
            return Sum(p)
        }
        var rows = [Sum](repeating: .zero, count: w * diameter)
        var column = [Sum](repeating: .zero, count: w)
        var result = [Pixel]()
        result.reserveCapacity(w * out.height)
        for row in 0..<(out.height + 2*radius) {
            let y = out.y - radius + row
            let base = row % diameter * w
            var sum = Sum.zero
            for dx in -radius...radius { sum += read(out.x + dx, y) }
            for x in 0..<w {
                if x != 0 {
                    sum -= read(out.x + x - radius - 1, y)
                    sum += read(out.x + x + radius, y)
                }
                column[x] += sum - rows[base + x]
                rows[base + x] = sum
                if row >= 2 * radius { result.append(Pixel(column[x] / Double(diameter * diameter))) }
            }
        }
        return result
    }
}
