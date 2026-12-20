import CoreGraphics
import Foundation
import PolyCore

extension DrawingVectors {
    /// No script, image, font, CSS or URI evaluation. Blender's exact public
    /// declaration is removed locally before the bytes reach the XML parser.
    public static func decodeSVG(_ data: Data) throws -> DrawingProject {
        let reader = try DrawingSVGReader.parse(data)
        let drawing = DrawingProject(width: reader.width, height: reader.height, rate: try RationalRate(24),
                                     start: 0, end: 0, layers: reader.layers, materials: reader.materials)
        _ = try drawing.encoded()
        return drawing
    }
}

final class DrawingSVGReader: NSObject, XMLParserDelegate {
    private var curves: SVGCurveCollector?

    static func parse(_ data: Data, curves: SVGCurveCollector? = nil) throws -> DrawingSVGReader {
        guard data.count <= 8 << 20, !data.contains(0), var xml = String(data: data, encoding: .utf8) else {
            throw DrawingError("Use a UTF-8 SVG of at most 8 MiB.")
        }
        if xml.hasPrefix("\u{feff}") { xml.removeFirst() }
        let prolog = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<?xml version="1.0"?>"#,
            "<!-- Generator: Blender, SVG Export for Grease Pencil - v2.1 -->",
            #"<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">"#
        ]
        for line in prolog {
            xml = xml.trimmingCharacters(in: .whitespacesAndNewlines)
            if xml.hasPrefix(line) { xml.removeFirst(line.count) }
        }
        guard !xml.contains("<!"), !xml.contains("<?") else {
            throw DrawingError("SVG declarations, custom entities and processing instructions are unsupported.")
        }
        let parser = XMLParser(data: Data(xml.utf8))
        let reader = DrawingSVGReader()
        reader.curves = curves
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        let success = parser.parse()
        if let failure = reader.failure { throw failure }
        guard success, parser.parserError == nil, reader.stack.isEmpty,
              reader.width > 0, curves != nil || !reader.layers.isEmpty else {
            throw DrawingError("Malformed SVG or no visible editable paths.")
        }
        return reader
    }

    typealias V = SIMD2<Double>
    typealias Color = SIMD4<Float>
    typealias Attributes = [String:String]

    struct Context {
        var element = ""
        var layer = 0
        var layerName = "Artwork"
        var opacity: Float = 1
        var transform = CGAffineTransform.identity
        var scale: Double { hypot(transform.a,transform.b) }
        var stroke: Color?
        var fill: Color? = [0,0,0,1]
        var width: Double = 1
        var strokeAlpha: Float = 1
        var fillAlpha: Float = 1
    }

    struct Paint: Hashable {
        var ink: Color
        var fill: Color?
        var width: Double
    }

    var width = 0, height = 0
    var failure: Error?
    var stack = [Context]()
    var layers = [DrawingLayer]()
    var materials = [DrawingMaterial]()
    private var paint = [Paint:UUID]()
    private var nodes = 0, remaining = 250_000, lastLayer = -1
    private let styleKeys: Set<String> = ["stroke","fill","stroke-width","stroke-opacity","fill-opacity",
                                         "opacity","fill-rule","stroke-linecap","stroke-linejoin"]
    private let geometry: [String:Set<String>] = [
        "svg": ["xmlns","version","x","y","width","height","viewBox"],
        "g": ["data-layer"], "path": ["d"], "polyline": ["points"], "polygon": ["points"],
        "rect": ["x","y","width","height"], "line": ["x1","y1","x2","y2"],
        "circle": ["cx","cy","r"], "ellipse": ["cx","cy","rx","ry"]
    ]

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: Attributes) {
        do { try begin(name,attributes) }
        catch {
            failure = error
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failure = DrawingError("Convert SVG text to simple paths first.")
            parser.abortParsing()
        }
    }

    private func scalar(_ string: String?, px: Bool = false) throws -> Double {
        guard var string else { throw DrawingError("Missing SVG length.") }
        var factor = 1.0
        if px && string.hasSuffix("px") { string.removeLast(2) }
        else if px && curves != nil {
            let units = ["mm":90/25.4, "cm":90/2.54, "in":90.0, "pt":90/72.0, "pc":90/6.0]
            if let scale = units[String(string.suffix(2))] {
                factor = scale
                string.removeLast(2)
            } else if string.hasSuffix("Q") {
                factor = 90/101.6
                string.removeLast()
            }
        }
        var scanner = DrawingSVGPath(string)
        guard let number = try scanner.numbers(limit: 1).first else { throw DrawingError("Expected SVG number.") }
        return number * factor
    }

    private func alpha(_ text: String) throws -> Float {
        let a = try scalar(text)
        guard (0...1).contains(a) else { throw DrawingError("Invalid SVG opacity.") }
        return Float(a)
    }

    private func color(_ text: String) throws -> Color? {
        if text == "none" { return nil }
        let names = ["black":"#000000","white":"#ffffff","red":"#ff0000","green":"#008000","blue":"#0000ff"]
        let s = names[text] ?? text
        guard s.hasPrefix("#"), [4,7].contains(s.utf8.count), s.dropFirst().allSatisfy(\.isHexDigit) else {
            throw DrawingError("Use a solid SVG colour (#RGB, #RRGGBB) or none.")
        }
        let hex = s.count == 4 ? s.dropFirst().map { "\($0)\($0)" }.joined() : String(s.dropFirst())
        guard let rgb = UInt32(hex, radix: 16) else { throw DrawingError("Invalid SVG colour.") }
        func channel(_ shift: Int) -> Float { ColorService.sRGBToLinear(Float((rgb >> shift) & 255)/255) }
        return [channel(16),channel(8),channel(0),1]
    }

    private func viewport(_ attrs: Attributes) throws -> CGAffineTransform {
        guard attrs["xmlns"] == nil || attrs["xmlns"] == "http://www.w3.org/2000/svg",
              try scalar(attrs["x"] ?? "0",px:true) == 0, try scalar(attrs["y"] ?? "0",px:true) == 0 else {
            throw DrawingError("Expected a root SVG with zero origin.")
        }
        var box = [Double]()
        if let raw = attrs["viewBox"] {
            var values = DrawingSVGPath(raw)
            box = try values.numbers(limit: 4)
            guard box.count == 4, box[2] > 0, box[3] > 0 else { throw DrawingError("Invalid SVG viewBox.") }
        }
        let w = try attrs["width"].map { try scalar($0,px:true) } ?? (box.isEmpty ? 0 : box[2])
        let h = try attrs["height"].map { try scalar($0,px:true) } ?? (box.isEmpty ? 0 : box[3])
        let cap = curves == nil ? 8192.0 : 1_000_000.0
        guard w > 0, h > 0, w <= cap, h <= cap else { throw DrawingError("Check SVG width and height in pixels.") }
        curves?.canvasHeight = h
        width = Int(ceil(w))
        height = Int(ceil(h))
        if box.isEmpty { return .identity }
        if attrs["preserveAspectRatio"] == "none", curves != nil {
            return CGAffineTransform(a:w/box[2], b:0, c:0, d:h/box[3],
                                     tx:-box[0]*w/box[2], ty:-box[1]*h/box[3])
        }
        let s = min(w/box[2],h/box[3])
        let x = (w-box[2]*s)/2-box[0]*s, y = (h-box[3]*s)/2-box[1]*s
        return CGAffineTransform(a:s,b:0,c:0,d:s,tx:x,ty:y)
    }

    private func transform(_ text: String, parent: CGAffineTransform) throws -> CGAffineTransform {
        var remaining = text[...]
        var matrix = parent
        for _ in 0..<32 {
            remaining = remaining.drop(while: { $0.isWhitespace || $0 == "," })
            if remaining.isEmpty { return matrix }
            guard let open = remaining.firstIndex(of:"("), let close = remaining.firstIndex(of:")"), open < close else {
                throw DrawingError("Malformed SVG transform.")
            }
            let name = remaining[..<open].trimmingCharacters(in:.whitespacesAndNewlines)
            var scanner = DrawingSVGPath(String(remaining[remaining.index(after:open)..<close]))
            let n = try scanner.numbers(limit:6)
            let operation: CGAffineTransform
            switch (name,n.count) {
            case ("translate",1),("translate",2):
                operation = .init(translationX:n[0],y:n.count == 2 ? n[1] : 0)
            case ("scale",1),("scale",2):
                operation = .init(scaleX:n[0],y:n.last!)
            case ("rotate",1),("rotate",3):
                let x = n.count == 1 ? 0 : n[1], y = n.count == 1 ? 0 : n[2]
                operation = CGAffineTransform(translationX:x,y:y).rotated(by:n[0] * .pi/180).translatedBy(x:-x,y:-y)
            case ("matrix",6):
                operation = .init(a:n[0],b:n[1],c:n[2],d:n[3],tx:n[4],ty:n[5])
            default: throw DrawingError("Use translation, uniform scale or rotation for SVG strokes.")
            }
            let m = operation
            let length = hypot(m.a,m.b)
            if curves != nil {
                guard abs(m.a*m.d-m.b*m.c) > 1e-18 else { throw DrawingError("Singular SVG transform.") }
            } else if length == 0 || abs(length-hypot(m.c,m.d)) > 1e-8*length ||
                      abs(m.a*m.c+m.b*m.d) > 1e-8*length*length {
                throw DrawingError("Shear and unequal SVG scaling cannot preserve round pen widths.")
            }
            matrix = operation.concatenating(matrix)
            remaining = remaining[remaining.index(after:close)...]
        }
        throw DrawingError("Too many SVG transforms.")
    }

    private func begin(_ name: String, _ attrs: Attributes) throws {
        nodes += 1
        guard nodes <= 50_000, stack.count < 64, attrs.count <= 32 else {
            throw DrawingError("SVG element or nesting limit exceeded.")
        }
        guard let allowed = geometry[name], stack.isEmpty ? (name == "svg" && width == 0) :
                (name != "svg" && ["svg","g"].contains(stack.last!.element)) else {
            throw DrawingError("Unsupported SVG element or nesting: \(name.prefix(64)).")
        }
        // Only the geometry payload may be large. Limit work before parsing styles and transforms.
        for (key,value) in attrs where key != "d" && key != "points" {
            guard key.utf8.count <= 128, value.utf8.count <= 4096 else {
                throw DrawingError("SVG attribute exceeds the profile limit.")
            }
        }
        var c = stack.last ?? Context()
        c.element = name
        if name == "svg" { c.transform = try viewport(attrs) }
        if let text = attrs["transform"] { c.transform = try transform(text,parent:c.transform) }
        guard (1e-9...1e9).contains(c.scale), (1e-9...1e9).contains(hypot(c.transform.c,c.transform.d)),
              abs(c.transform.tx) <= 1e9, abs(c.transform.ty) <= 1e9 else {
            throw DrawingError("Invalid SVG transformation.")
        }
        var style = attrs
        if let declarations = style.removeValue(forKey:"style") {
            for item in declarations.split(separator:";") {
                let kv = item.split(separator:":",maxSplits:1).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
                guard kv.count == 2, styleKeys.contains(kv[0]) else { throw DrawingError("Unsupported SVG style.") }
                style[kv[0]] = kv[1]
            }
        }
        if name == "g", c.opacity == 1, var label = attrs["data-layer"] ?? attrs["id"],
           !label.hasPrefix("blender_object."), !label.hasPrefix("blender_frame.") {
            if label.hasPrefix("layer."), let range = label.range(of:".uuid_",options:.backwards),
               range.lowerBound > label.index(label.startIndex,offsetBy:6) {
                label = String(label[label.index(label.startIndex,offsetBy:6)..<range.lowerBound])
            }
            guard (1...256).contains(label.utf8.count) else { throw DrawingError("Invalid SVG layer name.") }
            c.layer = nodes
            c.layerName = label
        }
        for (key,value) in style where !allowed.contains(key) {
            switch key {
            case "id","transform": break
            case "preserveAspectRatio" where name == "svg" && curves != nil &&
                    ["none","xMidYMid meet","xMidYMid"].contains(value): break
            case "fill": c.fill = try color(value)
            case "stroke": c.stroke = try color(value)
            case "fill-opacity": c.fillAlpha = try alpha(value)
            case "stroke-opacity": c.strokeAlpha = try alpha(value)
            case "opacity":
                let a = try alpha(value)
                if a != 1 {
                    guard c.opacity == 1 else { throw DrawingError("Flatten nested SVG opacity groups first.") }
                    c.opacity = a
                    c.layer = nodes
                }
            case "stroke-width": c.width = try scalar(value,px:true)
            case "stroke-linecap" where value == "round": break
            case "stroke-linejoin" where value == "round": break
            case "fill-rule" where ["evenodd","nonzero"].contains(value): break
            default: throw DrawingError("Unsupported SVG attribute or value for \(key.prefix(64)).")
            }
        }
        guard c.width >= 0 else { throw DrawingError("Negative SVG pen width.") }
        stack.append(c)
        if name != "g" && name != "svg" {
            if let curves {
                try curves.add(c,attrs) { try self.scalar($0,px:true) }
            } else { try shape(c,attrs) }
        }
    }

    private func shape(_ c: Context, _ a: Attributes) throws {
        var points = [V]()
        var closed = true
        func coord(_ key: String) throws -> Double { try scalar(a[key] ?? "0",px:true) }
        switch c.element {
        case "path":
            var scanner = DrawingSVGPath(a["d"] ?? "")
            (points,closed) = try scanner.contour(scale:c.scale,limit:remaining)
        case "polyline","polygon":
            var scanner = DrawingSVGPath(a["points"] ?? "")
            let n = try scanner.numbers(limit:remaining*2)
            guard n.count % 2 == 0 else { throw DrawingError("Incomplete SVG point pair.") }
            points = stride(from:0,to:n.count,by:2).map { V(n[$0],n[$0+1]) }
            closed = c.element == "polygon"
        case "line":
            points = try [V(coord("x1"),coord("y1")),V(coord("x2"),coord("y2"))]
            closed = false
        case "rect":
            let x = try coord("x"), y = try coord("y"), w = try coord("width"), h = try coord("height")
            guard w > 0, h > 0 else { throw DrawingError("Invalid SVG rectangle.") }
            points = [V(x,y),V(x+w,y),V(x+w,y+h),V(x,y+h)]
        case "circle","ellipse":
            let center = try V(coord("cx"),coord("cy"))
            let radii = try c.element == "circle" ? V(repeating:coord("r")) : V(coord("rx"),coord("ry"))
            let extent = max(radii.x,radii.y)*c.scale
            guard min(radii.x,radii.y) > 0, extent <= 1e7 else { throw DrawingError("Invalid SVG ellipse.") }
            let count = max(12,Int(ceil(Double.pi*sqrt(extent/0.4))))
            guard count <= remaining else { throw DrawingError("Too many SVG ellipse samples.") }
            for i in 0..<count {
                let t = 2*Double.pi*Double(i)/Double(count)
                points.append(center + radii*V(cos(t),sin(t)))
            }
        default: throw DrawingError("Unsupported SVG shape.")
        }
        remaining -= points.count
        guard remaining >= 0, points.count >= (closed ? 3 : 2) else { throw DrawingError("Invalid SVG point count.") }
        var color = c.stroke ?? .zero
        color.w *= c.strokeAlpha
        var fill = points.count >= 3 ? c.fill : nil
        if fill != nil { fill!.w *= c.fillAlpha }
        let width = color.w > 0 ? c.width*c.scale : 0
        guard width > 0 || (fill?.w ?? 0) > 0 else { return }
        guard width <= 4096 else { throw DrawingError("SVG stroke exceeds 4096 pixels.") }
        let path = points.map {
            let p = CGPoint(x:$0.x,y:$0.y).applying(c.transform)
            return DrawingPoint([p.x,p.y,0])
        }
        if !closed, let paint = fill, paint.w > 0 {
            // SVG fills implicitly close open contours. Their outlines stay open.
            if width > 0 {
                remaining -= points.count
                guard remaining >= 0 else { throw DrawingError("SVG point budget exceeded.") }
                try append(c,path,closed:true,paint:Paint(ink:.zero,fill:paint,width:0))
                fill = nil
            } else { closed = true }
        }
        try append(c,path,closed:closed,paint:Paint(ink:color,fill:fill,width:width))
    }

    private func append(_ c: Context, _ path: [DrawingPoint], closed: Bool, paint key: Paint) throws {
        if paint[key] == nil {
            guard materials.count < 4096 else { throw DrawingError("Too many SVG paints.") }
            let material = DrawingMaterial(name:"Paint \(materials.count+1)", color:key.ink, fill:key.fill, width:key.width)
            materials.append(material)
            paint[key] = material.id
        }
        if lastLayer != c.layer {
            guard layers.count < 256 else { throw DrawingError("Too many SVG layer groups.") }
            var layer = DrawingLayer(name:c.layerName, exposures:[DrawingExposure(frame:0)])
            layer.opacity = c.opacity
            layers.append(layer)
            lastLayer = c.layer
        }
        let stroke = DrawingStroke(material:paint[key]!, points:path, closed:closed)
        layers[layers.count-1].exposures[0].strokes.append(stroke)
    }
}
