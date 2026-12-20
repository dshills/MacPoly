import CoreGraphics
import Foundation
import PolyCore

/// Static vector frames use the drawing's upper-left canvas, with 96 pixels per inch.
/// Animation, cameras, and effects remain editable in the source drawing.
public enum DrawingVectors {
    public typealias Projection = (Int, SIMD3<Double>) throws -> SIMD3<Double>

    public static func readSVG(_ url: URL) throws -> DrawingProject {
        try decodeSVG(ExchangeFiles.read(url, limit: 8 << 20))
    }

    public static func publish(_ data: Data, to url: URL, overwrite: Bool = false) throws {
        try ExchangeFiles(url).publish(data, overwrite: overwrite)
    }

    /// Import into an existing drawing without resizing it or touching existing exposures.
    public static func adding(_ artwork: DrawingProject, to source: DrawingProject, at frame: Int) throws -> DrawingProject {
        try source.validate()
        try artwork.validate()
        guard artwork.start == artwork.end, (source.start...source.end).contains(frame) else {
            throw DrawingError("Choose a single SVG frame and a destination in the drawing range.")
        }
        let scale = min(Double(source.width)/Double(artwork.width), Double(source.height)/Double(artwork.height))
        let offset = SIMD3(Double(source.width) - Double(artwork.width)*scale,
                           Double(source.height) - Double(artwork.height)*scale, 0) * 0.5
        var result = source
        var ids = [UUID:UUID]()
        for var material in artwork.materials {
            let id = UUID()
            ids[material.id] = id
            material.id = id
            material.width *= scale
            result.materials.append(material)
        }
        for var layer in artwork.layers {
            layer.id = UUID()
            for i in layer.exposures.indices {
                layer.exposures[i].frame = frame
                for j in layer.exposures[i].strokes.indices {
                    var stroke = layer.exposures[i].strokes[j]
                    guard stroke.space == .screen else { throw DrawingError("Only screen-space artwork can be fitted.") }
                    stroke.material = ids[stroke.material]!
                    stroke.points = stroke.points.map { DrawingPoint($0.position * scale + offset, pressure: $0.pressure) }
                    layer.exposures[i].strokes[j] = stroke
                }
            }
            result.layers.append(layer)
        }
        _ = try result.encoded()
        return result
    }

    public static func svg(_ drawing: DrawingProject, frame: Int, projection: Projection? = nil) throws -> Data {
        try drawing.validate()
        let w = drawing.width, h = drawing.height
        var data = Data()
        var budget = 250_000
        var nodes = 0
        func emit(_ line: String) throws {
            data.append(contentsOf: line.utf8)
            data.append(10)
            guard data.count <= 8 << 20 else { throw DrawingError("SVG exceeds 8 MiB. Simplify this frame.") }
        }
        try emit(#"<svg xmlns="http://www.w3.org/2000/svg" width="\#(w)" height="\#(h)" viewBox="0 0 \#(w) \#(h)">"#)
        var ids = Set<String>()
        for layer in try evaluate(drawing, frame, projection, &budget) {
            var id = layer.name.unicodeScalars.map {
                $0.isASCII && CharacterSet.alphanumerics.contains($0) ? String($0) : "_"
            }.joined()
            if id.first?.isNumber == true { id = "Layer_" + id }
            while !ids.insert(id).inserted { id += "_" }
            let name = layer.name.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
            guard !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw DrawingError("Remove control characters from the layer name.")
            }
            try emit(#"<g id="\#(id)" data-layer="\#(name)" opacity="\#(layer.opacity)">"#)
            nodes += 1
            for run in layer.runs {
                if run.opacity < 1 {
                    try emit(#"<g opacity="\#(run.opacity)">"#)
                    nodes += 1
                }
                for path in run.paths {
                    nodes += 1
                    guard nodes < 50_000 else { throw DrawingError("Too many SVG paths. Simplify this frame.") }
                    try emit(path.svg)
                }
                if run.opacity < 1 { try emit("</g>") }
            }
            try emit("</g>")
        }
        try emit("</svg>")
        return data
    }

    public static func pdf(_ drawing: DrawingProject, frames: [Int], projection: Projection? = nil) throws -> Data {
        try drawing.validate()
        var box = CGRect(x: 0, y: 0, width: Double(drawing.width)*0.75, height: Double(drawing.height)*0.75)
        guard (1...240).contains(frames.count), let data = CFDataCreateMutable(nil, 0),
              let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw DrawingError("Create a PDF of 1 to 240 pages.")
        }
        var closed = false
        defer { if !closed { context.closePDF() } }
        var budget = 1_000_000
        for frame in frames {
            let layers = try evaluate(drawing, frame, projection, &budget)
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: box.height)
            context.scaleBy(x: 0.75, y: -0.75)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            func group(_ opacity: Float, _ body: () -> Void) {
                if opacity >= 1 { return body() }
                context.saveGState()
                context.setAlpha(CGFloat(opacity))
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                body()
                context.endTransparencyLayer()
                context.restoreGState()
            }
            for layer in layers {
                group(layer.opacity) {
                    for run in layer.runs {
                        group(run.opacity) {
                            for path in run.paths { path.draw(context) }
                        }
                    }
                }
            }
            context.endPDFPage()
            guard CFDataGetLength(data) <= 64 << 20 else { throw DrawingError("PDF exceeds 64 MiB. Export fewer pages.") }
        }
        context.closePDF()
        closed = true
        guard CFDataGetLength(data) <= 64 << 20 else { throw DrawingError("PDF exceeds 64 MiB. Export fewer pages.") }
        return data as Data
    }
}

private typealias RGBA = SIMD4<Float>
private typealias XY = SIMD2<Double>

private extension DrawingVectors {
    struct Layer {
        var name: String
        var opacity: Float
        var runs = [Run]()
    }

    struct Run {
        var opacity: Float = 1
        var paths: [Path]
    }

    struct Path {
        var points: [XY]
        var closed: Bool
        var stroke: RGBA
        var width: Double
        var fill: RGBA?

        var svg: String {
            func color(_ c: RGBA) -> String {
                String(format: "#%02X%02X%02X", ColorService.linearToSRGB8(c.x),
                       ColorService.linearToSRGB8(c.y), ColorService.linearToSRGB8(c.z))
            }
            if points.count == 1 {
                let p = points[0]
                return #"<circle cx="\#(p.x)" cy="\#(p.y)" r="\#(width/2)" fill="\#(color(stroke))" fill-opacity="\#(stroke.w)" stroke="none"/>"#
            }
            let d = "M " + points.map { "\($0.x) \($0.y)" }.joined(separator: " L ") + (closed ? " Z" : "")
            let ink = width > 0 && stroke.w > 0 ? color(stroke) : "none"
            let paint = fill.map(color) ?? "none"
            return #"<path d="\#(d)" fill="\#(paint)" fill-opacity="\#(fill?.w ?? 1)" fill-rule="evenodd" stroke="\#(ink)" stroke-opacity="\#(stroke.w)" stroke-width="\#(width)" stroke-linecap="round" stroke-linejoin="round"/>"#
        }

        func draw(_ context: CGContext) {
            func color(_ c: RGBA) -> CGColor {
                CGColor(srgbRed: CGFloat(ColorService.linearToSRGB8(c.x))/255,
                        green: CGFloat(ColorService.linearToSRGB8(c.y))/255,
                        blue: CGFloat(ColorService.linearToSRGB8(c.z))/255, alpha: CGFloat(c.w))
            }
            let a = points[0]
            if points.count == 1 {
                context.setFillColor(color(stroke))
                context.fillEllipse(in: CGRect(x: a.x-width/2, y: a.y-width/2, width: width, height: width))
                return
            }
            context.beginPath()
            context.move(to: CGPoint(x: a.x, y: a.y))
            for p in points.dropFirst() { context.addLine(to: CGPoint(x: p.x, y: p.y)) }
            if closed { context.closePath() }
            if let fill { context.setFillColor(color(fill)) }
            if stroke.w > 0 && width > 0 {
                context.setStrokeColor(color(stroke))
                context.setLineWidth(width)
                context.drawPath(using: fill == nil ? .stroke : .eoFillStroke)
            } else { context.drawPath(using: .eoFill) }
        }
    }

    /// Match DrawingRenderer's evaluated knots. Bounds include pressure tessellation and all PDF pages.
    static func evaluate(_ drawing: DrawingProject, _ frame: Int, _ projection: Projection?,
                         _ budget: inout Int) throws -> [Layer] {
        guard (drawing.start...drawing.end).contains(frame) else { throw DrawingError("Frame outside drawing.") }
        let materials = Dictionary(uniqueKeysWithValues: drawing.materials.map { ($0.id,$0) })
        var result = [Layer]()
        for layer in drawing.layers where layer.visible && layer.opacity > 0 && layer.effects.trim > 0 {
            try Task.checkCancellation()
            guard layer.mask == .none else { throw DrawingError("Layer '\(layer.name)' needs a tracked matte. Use PNG or EXR.") }
            let fx = layer.effects
            var output = Layer(name: layer.name, opacity: layer.opacity)
            for stroke in layer.strokes(at: frame) {
                var p = stroke.points
                budget -= p.count
                guard budget >= 0 else { throw DrawingError("Vector point budget exceeded. Simplify or export fewer pages.") }
                for i in p.indices {
                    if stroke.space == .world {
                        guard let projection else { throw DrawingError("World strokes require a camera projection.") }
                        let v = try projection(frame,p[i].position)
                        guard v.z > 0, v.z.isFinite, abs(v.x) <= 1e9, abs(v.y) <= 1e9 else {
                            throw DrawingError("Stroke projects outside the camera range.")
                        }
                        p[i].position = v
                    }
                    p[i].position += SIMD3(fx.offset,0)
                }
                if p.count > 2 {
                    for _ in 0..<fx.smoothing {
                        var next = p
                        for i in p.indices where stroke.closed || (i > 0 && i < p.count-1) {
                            let a = p[(i+p.count-1)%p.count], b = p[(i+1)%p.count]
                            next[i].position = p[i].position * 0.5 + (a.position + b.position) * 0.25
                        }
                        p = next
                    }
                }
                let closed = stroke.closed && fx.trim == 1
                if fx.trim < 1 && p.count > 1 {
                    if stroke.closed { p.append(p[0]) }
                    let end = Double(p.count-1)*fx.trim
                    let i = Int(ceil(end)), a = p[i-1], b = p[i], t = end-Double(i-1)
                    p = Array(p.prefix(i))
                    p.append(.init(a.position + (b.position-a.position)*t, pressure: a.pressure + (b.pressure-a.pressure)*t))
                }
                let ink = materials[stroke.material]!
                let width = ink.width * fx.thickness
                let fill = closed ? ink.fill : nil
                let xy = p.map { XY($0.position.x,$0.position.y) }
                let variable = p.contains { $0.pressure != p[0].pressure } && width > 0 && ink.color.w > 0
                let size = variable ? 0 : width * p[0].pressure
                if fill != nil || (size > 0 && ink.color.w > 0) {
                    output.runs.append(Run(paths: [Path(points: xy, closed: closed, stroke: ink.color, width: size, fill: fill)]))
                }
                if variable {
                    // Group the opaque segments to avoid darkening translucent overlaps.
                    var run = Run(opacity: ink.color.w, paths: [])
                    var opaque = ink.color
                    opaque.w = 1
                    for i in 0..<(closed ? p.count : p.count-1) {
                        let j = (i+1)%p.count
                        let delta = p[j].pressure - p[i].pressure
                        let n = max(1,Int(ceil(width*abs(delta)*2)))
                        budget -= n*2
                        guard budget >= 0 else { throw DrawingError("Pressure detail exceeds the vector point budget.") }
                        let step = (xy[j]-xy[i])/Double(n)
                        for k in 0..<n {
                            let w = width * (p[i].pressure + delta*(Double(k)+0.5)/Double(n))
                            guard w > 0 else { continue }
                            run.paths.append(Path(points: [xy[i]+step*Double(k),xy[i]+step*Double(k+1)],
                                                  closed: false, stroke: opaque, width: w, fill: nil))
                        }
                    }
                    output.runs.append(run)
                }
            }
            if !output.runs.isEmpty { result.append(output) }
        }
        return result
    }
}
