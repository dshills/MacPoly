import Foundation
import PolyCore
import simd

/// Projection returns pixel coordinates and positive depth in the units of
/// the supplied Z pass. Screen-space points can also carry an explicit depth.
public typealias DrawingProjection = (SIMD3<Double>) throws -> SIMD3<Double>

public enum DrawingRenderer {
    /// Output retains source passes and adds a premultiplied ViewLayer.Drawing
    /// pass. Compositing and the viewer both consume ViewLayer.Combined.
    public static func render(_ drawing: DrawingProject, frame: Int, plate: LinearFilm? = nil,
                              matte: LinearFilm? = nil, depth: LinearFilm? = nil,
                              project: DrawingProjection? = nil, onion: Bool = false) throws -> LinearFilm {
        try drawing.validate()
        let w = drawing.width, h = drawing.height, n = w * h
        for input in [plate, matte, depth].compactMap({ $0 }) {
            guard input.width == w, input.height == h else { throw DrawingError("Match plate, depth and matte sizes to the drawing.") }
        }
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: n * 104))
        defer { lease.release() }
        func channel(_ film: LinearFilm?, _ name: String) throws -> [Float]? {
            guard let plane = film?.channels[name] else { return nil }
            let values: [Float]
            switch plane {
            case .float(let samples): values = samples
            case .half(let samples): values = samples.map(Float.init)
            case .uint: throw DrawingError("Use a floating-point film channel for \(name).")
            }
            guard values.count == n else { throw DrawingError("Incomplete drawing channel \(name).") }
            return values
        }
        let z = try channel(depth ?? plate, "ViewLayer.Depth.Z")
        if depth != nil && z == nil { throw DrawingError("Supply ViewLayer.Depth.Z for occlusion.") }
        let mask = try channel(matte,"ViewLayer.Combined.A") ?? channel(matte,"ViewLayer.Combined.R")
        if matte != nil && mask == nil { throw DrawingError("Supply a combined alpha or red channel for the matte.") }
        let materials = Dictionary(uniqueKeysWithValues: drawing.materials.map { ($0.id,$0) })
        var canvas = StrokeCanvas(width: w, height: h, depth: z)
        if (drawing.start...drawing.end).contains(frame) {
            for layer in drawing.layers where layer.visible && layer.opacity > 0 {
                try Task.checkCancellation()
                if layer.mask != .none && mask == nil { throw DrawingError("Layer '\(layer.name)' requires a tracked matte.") }
                func draw(_ strokes: [DrawingStroke], tint: SIMD4<Float>? = nil) throws {
                    for stroke in strokes {
                        try Task.checkCancellation()
                        let material = materials[stroke.material]!
                        try canvas.stroke(stroke, material: material, effects: layer.effects,
                                          project: project, tint: tint)
                    }
                    canvas.merge(layer: layer, mask: mask)
                }
                if onion {
                    if let previous = layer.exposures.last(where: { $0.frame < frame }) {
                        try draw(previous.strokes, tint: [0.05,0.72,1,0.25])
                    }
                    if let next = layer.exposures.first(where: { $0.frame > frame }) {
                        try draw(next.strokes, tint: [1,0.19,0.1,0.25])
                    }
                }
                try draw(layer.strokes(at: frame))
            }
        }
        var result = plate ?? LinearFilm(width: w, height: h)
        result.setRGBA("ViewLayer.Drawing", canvas.output)
        if let plate {
            guard plate.metadata["macpoly/workingSpace"] ?? "Linear Rec.709" == "Linear Rec.709",
                  ["premultiplied","straight"].contains(plate.metadata["macpoly/alpha"] ?? "premultiplied"),
                  let r = try channel(plate,"ViewLayer.Combined.R"),
                  let g = try channel(plate,"ViewLayer.Combined.G"),
                  let b = try channel(plate,"ViewLayer.Combined.B") else {
                throw DrawingError("Use a linear Rec.709 plate with a combined RGB pass.")
            }
            let alpha = try channel(plate,"ViewLayer.Combined.A")
            let straight = plate.metadata["macpoly/alpha"] == "straight"
            for i in 0..<n {
                let a = alpha?[i] ?? 1, scale: Float = straight ? a : 1
                let background = SIMD4<Float>(r[i]*scale,g[i]*scale,b[i]*scale,a)
                let foreground = canvas.output[i]
                canvas.output[i] = foreground + background * (1 - foreground.w)
            }
        }
        result.setRGBA("ViewLayer.Combined", canvas.output)
        result.metadata["macpoly/workingSpace"] = "Linear Rec.709"
        result.metadata["macpoly/alpha"] = "premultiplied"
        return result
    }
}

private struct StrokeCanvas {
    let width, height: Int
    let depth: [Float]?
    var output: [SIMD4<Float>]
    private var group: [SIMD4<Float>]
    private var opacity: [Float]
    private var touched = [Int]()
    private var covered = [Int]()
    private var remaining: Int

    init(width: Int, height: Int, depth: [Float]?) {
        self.width = width
        self.height = height
        self.depth = depth
        output = .init(repeating: .zero, count: width*height)
        group = .init(repeating: .zero, count: width*height)
        opacity = .init(repeating: 0, count: width*height)
        remaining = max(16_000_000, width * height * 96)
    }

    mutating func merge(layer: DrawingLayer, mask: [Float]?) {
        for i in covered {
            var alpha = layer.opacity
            if layer.mask != .none, let mask {
                let weight = min(1, max(0, mask[i]))
                alpha *= layer.mask == .inside ? weight : 1 - weight
            }
            let over = group[i] * alpha
            output[i] = over + output[i] * (1 - over.w)
            group[i] = .zero
        }
        covered.removeAll(keepingCapacity: true)
    }

    private enum Coverage { case stroke, fill }

    /// Even-odd spans cover disjoint fractions of a pixel, so their visible
    /// widths add. Overlapping brush segments keep the strongest coverage
    /// to avoid darkening translucent joins. Paint applies ink opacity once.
    private mutating func sample(x: Int, y: Int, z: Double, amount: Float, coverage: Coverage) {
        let index = y * width + x
        if z > 0, let depth, depth[index] > 0, Double(depth[index]) + 1e-5 < z { return }
        let previous = opacity[index]
        let next = coverage == .fill ? min(1, previous + amount) : max(previous, amount)
        if next == previous { return }
        if previous == 0 { touched.append(index) }
        opacity[index] = next
    }

    private mutating func paint(_ color: SIMD4<Float>) {
        for i in touched {
            let alpha = opacity[i] * color.w
            if alpha > 0 {
                if group[i].w == 0 { covered.append(i) }
                let ink = SIMD4<Float>(color.x,color.y,color.z,1) * alpha
                group[i] = ink + group[i] * (1-alpha)
            }
            opacity[i] = 0
        }
        touched.removeAll(keepingCapacity: true)
    }

    mutating func stroke(_ stroke: DrawingStroke, material: DrawingMaterial, effects: DrawingEffects,
                         project: DrawingProjection?, tint: SIMD4<Float>?) throws {
        guard effects.trim > 0 else { return }
        var p = stroke.points
        if stroke.space == .world {
            guard let project else { throw DrawingError("World strokes require a solved camera.") }
            for i in p.indices {
                let point = try project(p[i].position)
                guard point.z > 0, abs(point.x) <= 1e9, abs(point.y) <= 1e9, point.z.isFinite else {
                    throw DrawingError("Stroke projects outside the valid camera range.")
                }
                p[i].position = point
            }
        }
        for i in p.indices { p[i].position += SIMD3<Double>(effects.offset,0) }
        if p.count > 2 {
            for _ in 0..<effects.smoothing {
                var next = p
                for i in p.indices where stroke.closed || (i > 0 && i < p.count-1) {
                    let a = p[(i+p.count-1)%p.count], b = p[(i+1)%p.count]
                    next[i].position = p[i].position * 0.5 + (a.position + b.position) * 0.25
                }
                p = next
            }
        }
        if stroke.closed && effects.trim == 1, let fill = material.fill {
            try polygon(p)
            paint(tint ?? fill)
        }
        let radius = 0.5 * material.width * effects.thickness
        guard radius > 0 else { return }
        if stroke.closed { p.append(p[0]) }
        if p.count == 1 { p.append(p[0]) }
        let end = Double(p.count - 1) * effects.trim
        for i in 0..<Int(ceil(end)) {
            let a = p[i]
            var b = p[i+1]
            let f = min(1, end - Double(i))
            if f < 1 {
                b.position = a.position + (b.position-a.position) * f
                b.pressure = a.pressure + (b.pressure-a.pressure) * f
            }
            try segment(a,b,radius)
        }
        paint(tint ?? material.color)
    }

    private mutating func reserve(_ count: Int) throws {
        remaining -= count
        if remaining < 0 { throw DrawingError("Reduce stroke overlap, smoothing or canvas dimensions.") }
    }

    private mutating func segment(_ a: DrawingPoint, _ b: DrawingPoint, _ radius: Double) throws {
        let aa = SIMD2(a.position.x,a.position.y)
        let bb = SIMD2(b.position.x,b.position.y)
        let delta = bb - aa
        let extent = max(a.pressure,b.pressure) * radius + 0.5
        let minY = max(0,Int(floor(min(aa.y,bb.y) - extent)))
        let maxY = min(height-1,Int(ceil(max(aa.y,bb.y) + extent)))
        guard minY <= maxY else { return }
        // Maximize radius(t) - distance(t) over the sweep of round dabs.
        // When one end contains the other, the larger dab covers the sweep.
        // Otherwise the tangent to both circles shifts the nearest point
        // toward the wider end by the perpendicular distance times slope.
        let length2 = simd_length_squared(delta)
        let growth = radius * (b.pressure - a.pressure)
        let tangent2 = length2 - growth * growth
        let slope = growth != 0 && tangent2 > 0 ? growth / sqrt(tangent2) : 0
        let dz = b.position.z - a.position.z
        for y in minY...maxY {
            let py = Double(y)+0.5
            var left = min(aa.x,bb.x) - extent, right = max(aa.x,bb.x) + extent
            // Restrict work to a scanline through the capsule. Long diagonal
            // lines visit a narrow strip instead of their entire bounding box.
            if abs(delta.y) > 1e-8 {
                let centre = aa.x + (py - aa.y) * delta.x / delta.y
                let span = extent * (1 + abs(delta.x/delta.y))
                left = max(left, centre-span)
                right = min(right, centre+span)
            }
            if left > right { continue }
            let minX = max(0,Int(floor(left))), maxX = min(width-1,Int(ceil(right)))
            guard minX <= maxX else { continue }
            try reserve(maxX-minX+1)
            for x in minX...maxX {
                let distance = SIMD2(Double(x)+0.5,py) - aa
                var f: Double
                if tangent2 <= 0 {
                    f = growth > 0 || (growth == 0 && dz < 0) ? 1 : 0
                } else {
                    let across = abs(distance.x * delta.y - distance.y * delta.x)
                    f = min(1, max(0, (simd_dot(distance, delta) + slope * across) / length2))
                }
                var z = a.position.z + dz * f
                // A hidden wide end must not erase the visible part of a ramp.
                // Coverage is concave, so clamp the optimum to the depth cut.
                if growth != 0, dz != 0, let depth, depth[y * width + x] > 0 {
                    let limit = Double(depth[y * width + x]) + 1e-5
                    if z > limit {
                        if min(a.position.z, b.position.z) > limit { continue }
                        f = (limit - a.position.z) / dz
                        z = limit
                    }
                }
                let r = radius * (a.pressure + (b.pressure-a.pressure)*f)
                if r <= 0 { continue }
                let amount = Float(min(1, r + 0.5 - simd_length(distance - delta*f)))
                if amount > 0 { sample(x: x, y: y, z: z, amount: amount, coverage: .stroke) }
            }
        }
    }

    /// Even-odd fill with interpolated depth for each scanline span.
    private mutating func polygon(_ points: [DrawingPoint]) throws {
        var intersections = [SIMD2<Double>]()
        let top = max(0,Int(floor(points.map { $0.position.y }.min()!)))
        let bottom = min(height-1,Int(ceil(points.map { $0.position.y }.max()!)))
        guard top <= bottom else { return }
        for y in top...bottom {
            try reserve(points.count)
            let py = Double(y) + 0.5
            intersections.removeAll(keepingCapacity: true)
            for i in points.indices {
                let a = points[i].position, b = points[(i+1)%points.count].position
                if (a.y > py) == (b.y > py) { continue }
                let p = a + (b-a) * ((py-a.y)/(b.y-a.y))
                intersections.append([p.x,p.z])
            }
            intersections.sort { $0.x < $1.x }
            for pair in stride(from: 0, to: intersections.count-1, by: 2) {
                let a = intersections[pair], b = intersections[pair+1]
                let left = max(0,Int(floor(a.x))), right = min(width-1,Int(ceil(b.x)))
                guard left <= right && b.x > a.x else { continue }
                try reserve(right-left+1)
                for x in left...right {
                    let px = Double(x)
                    let amount = Float(min(px+1,b.x)-max(px,a.x))
                    let f = max(0, min(1, (px + 0.5 - a.x) / (b.x - a.x)))
                    if amount > 0 { sample(x: x, y: y, z: a.y + (b.y-a.y)*f, amount: amount, coverage: .fill) }
                }
            }
        }
    }
}
