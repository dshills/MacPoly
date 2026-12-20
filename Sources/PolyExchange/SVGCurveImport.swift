import CoreGraphics
import Foundation
import PolyCore
import simd

/// Import SVG as model geometry. The flat SVG mesh profile and the 96 dpi
/// Drawing Studio reader are independent choices with different coordinates.
public enum SVGCurveImport {
    public static var profile: ExchangeProfile {
        .init(format:.svg, direction:.read, units:"90 dpi px or physical units", axes:"XY, +Y up, origin at bottom left",
              partial:[.geometry,.colors,.materials,.alpha], notes:[
                "Editable Bézier contours. Fills and round tube outlines become separate objects. Overlapping compound fills require splitting.",
                "Transforms are baked into the controls. Material opacity excludes group compositing. Unpainted guides are hidden."
              ])
    }

    public static func read(_ url: URL) throws -> ExchangeImportResult {
        try decode(ExchangeFiles.read(url,limit:8 << 20),name:url.deletingPathExtension().lastPathComponent)
    }

    public static func decode(_ data: Data, name: String = "SVG Curves") throws -> ExchangeImportResult {
        let curves = SVGCurveCollector(name:name)
        _ = try DrawingSVGReader.parse(data,curves:curves)
        return try curves.finish()
    }
}

struct SVGContour {
    var points: [CurvePoint]
    var closed: Bool

    var bounds: BoundingBox3d {
        points.reduce(.empty) { box, p in
            box.expanded(by:p.position).expanded(by:p.incoming ?? p.position).expanded(by:p.outgoing ?? p.position)
        }
    }
}

final class SVGCurveCollector {
    typealias Context = DrawingSVGReader.Context
    typealias Color = SIMD4<Float>
    typealias V = SIMD3<Double>

    /// Blender's import_curve.svg uses the historical 90 px/in convention.
    private let unit = 0.0254 / 90
    var canvasHeight = 0.0
    private var snapshot: DocumentSnapshot
    private var bounds = BoundingBox3d.empty
    private var paints = [Color:MaterialID]()
    private var remainingKnots = 25_000
    private var remainingVertices = 500_000
    private var notes = SVGCurveImport.profile.notes
    private var usesEllipses = false

    init(name: String) { snapshot = DocumentSnapshot.makeEmpty(name:name) }

    func finish() throws -> ExchangeImportResult {
        guard !snapshot.objectOrder.isEmpty else { throw DrawingError("SVG has no editable curves.") }
        if usesEllipses { notes.append("Ellipses use four cubic Bézier arcs.") }
        notes.append("Created \(snapshot.geometrySources.count) curve objects and \(paints.count) paint materials.")
        return ExchangeImportResult(snapshot:snapshot, bounds:bounds,
                                    report:ExchangeConversionReport(informationalNotes:notes))
    }

    private func contours(_ element: String, _ a: [String:String],
                          _ length: (String) throws -> Double) throws -> [SVGContour] {
        func value(_ key: String) throws -> Double { try length(a[key] ?? "0") }
        func knot(_ x: Double, _ y: Double) -> CurvePoint { CurvePoint([x,y,0]) }
        switch element {
        case "path":
            var scanner = DrawingSVGPath(a["d"] ?? "")
            return try scanner.authoring(limit:remainingKnots)
        case "line":
            let knots = try [knot(value("x1"),value("y1")),knot(value("x2"),value("y2"))]
            return [SVGContour(points:knots,closed:false)]
        case "polyline","polygon":
            var scanner = DrawingSVGPath(a["points"] ?? "")
            let numbers = try scanner.numbers(limit:min(remainingKnots,4097)*2)
            guard numbers.count >= 4, numbers.count % 2 == 0 else { throw DrawingError("Incomplete SVG polygon.") }
            var p = stride(from:0,to:numbers.count,by:2).map { knot(numbers[$0],numbers[$0+1]) }
            if element == "polygon", p.first == p.last { p.removeLast() }
            return [SVGContour(points:p,closed:element == "polygon")]
        case "rect":
            let x = try value("x"), y = try value("y"), w = try value("width"), h = try value("height")
            guard w > 0, h > 0 else { throw DrawingError("Invalid SVG rectangle.") }
            return [SVGContour(points:[knot(x,y),knot(x+w,y),knot(x+w,y+h),knot(x,y+h)],closed:true)]
        case "circle","ellipse":
            usesEllipses = true
            let origin = try V(value("cx"),value("cy"),0)
            let rx = try value(element == "circle" ? "r" : "rx")
            let ry = try value(element == "circle" ? "r" : "ry")
            guard rx > 0, ry > 0 else { throw DrawingError("Invalid SVG radii.") }
            let points = CurveSource.circle(radius:1).points.map { p in
                func at(_ v: V) -> V { origin + v * V(rx,ry,1) }
                return CurvePoint(at(p.position),incoming:p.incoming.map(at),outgoing:p.outgoing.map(at))
            }
            return [SVGContour(points:points,closed:true)]
        default: throw DrawingError("Unsupported SVG curve shape.")
        }
    }

    func add(_ c: Context, _ a: [String:String], length: (String) throws -> Double) throws {
        try Task.checkCancellation()
        let parts = try contours(c.element,a,length)
        var fill = c.fill ?? .zero
        fill.w *= c.opacity * c.fillAlpha
        var stroke = c.stroke ?? .zero
        stroke.w *= c.opacity * c.strokeAlpha
        let outlined = stroke.w > 0 && c.width > 0
        let m = c.transform
        if outlined {
            guard abs(c.scale-hypot(m.c,m.d)) <= 1e-8*c.scale,
                  abs(m.a*m.c+m.b*m.d) <= 1e-8*c.scale*c.scale else {
                throw DrawingError("A nonuniform SVG stroke needs an elliptical pen. Convert its outline to a filled path.")
            }
        }
        let radius = c.width*c.scale*unit/2
        func transform(_ v: V) throws -> V {
            let p = CGPoint(x:v.x,y:v.y).applying(m)
            guard abs(p.x) <= 1e9, abs(p.y) <= 1e9 else { throw DrawingError("SVG coordinate out of range.") }
            return V(p.x,canvasHeight-p.y,0) * unit
        }

        var filledBoxes = [BoundingBox3d]()
        for (index,part) in parts.enumerated() {
            remainingKnots -= part.points.count
            guard remainingKnots >= 0, (2...4096).contains(part.points.count) else {
                throw DrawingError("Use 2–4096 knots per contour and at most 25,000 per file.")
            }
            let label = String((a["id"] ?? c.layerName).unicodeScalars.prefix(40))
            let name = (label.isEmpty ? "Curve" : label) + (parts.count > 1 ? " · \(index+1)" : "")
            let shape = SVGContour(points:try part.points.map { p in
                try CurvePoint(transform(p.position),incoming:p.incoming.map(transform),outgoing:p.outgoing.map(transform))
            },closed:part.closed)
            let canFill = c.element != "line" && (shape.points.count > 2 || shape.points[0].outgoing != nil)
            let filled = canFill && fill.w > 0
            if filled {
                // A single CurveSource can fill one contour. Never fill across a
                // potential hole or silently discard inner winding.
                let box = shape.bounds
                guard !filledBoxes.contains(where: {
                    $0.min.x < box.max.x && $0.max.x > box.min.x && $0.min.y < box.max.y && $0.max.y > box.min.y
                }) else {
                    throw DrawingError("Overlapping compound SVG fill bounds in '\(name)'. Split into disjoint contours or use stroke only.")
                }
                filledBoxes.append(box)
                var face = shape
                face.closed = true
                if !shape.closed, face.points.count > 2, face.points.first?.position == face.points.last?.position {
                    let closing = face.points.removeLast()
                    face.points[0].incoming = closing.incoming
                }
                try insert(face,name:name+" Fill",color:fill,radius:unit/2,fill:true)
            }
            if outlined {
                try insert(shape,name:name+" Stroke",color:stroke,radius:radius)
            } else if !filled || !shape.closed {
                // An implicitly closed fill must not erase the open authoring
                // spline. Retain it as a separate, hidden reference.
                try insert(shape,name:name+" Guide",color:[0.1,0.1,0.1,1],radius:unit/2,visible:false)
            }
        }
    }

    /// A finite-difference tangent through unequal straight segments otherwise
    /// favours the long one. At a sharp turn this can make a profile parallel
    /// to a leg. Balance only implicit linear spans, without moving any
    /// authored cubic handle or bending the straight segment.
    private func balance(_ points: inout [CurvePoint], closed: Bool) {
        let count = points.count
        let source = points
        for i in source.indices where closed || (i > 0 && i+1 < count) {
            let a = source[(i+count-1)%count], p = source[i], b = source[(i+1)%count]
            guard a.outgoing == nil, p.incoming == nil, p.outgoing == nil, b.incoming == nil else { continue }
            let incoming = a.position-p.position, outgoing = b.position-p.position
            let d = min(simd_length(incoming),simd_length(outgoing))/3
            guard d > 0 else { continue }
            points[i].incoming = p.position + simd_normalize(incoming)*d
            points[i].outgoing = p.position + simd_normalize(outgoing)*d
        }
    }

    private func insert(_ contour: SVGContour, name: String, color: Color, radius: Double,
                        fill: Bool = false, visible: Bool = true) throws {
        guard snapshot.objectOrder.count < 512, (1e-9...1e4).contains(radius) else {
            throw DrawingError("Check SVG pen width and the 512-object import limit.")
        }
        var points = contour.points
        if contour.closed && points.count == 2 {
            // The native cyclic minimum is three knots. Subdivide only an
            // implicit straight edge so all explicit handles remain unchanged.
            guard points[0].incoming == nil, points[1].outgoing == nil else {
                throw DrawingError("A two-knot cyclic cubic needs a third editable point.")
            }
            points.append(CurvePoint((points[0].position + points[1].position)*0.5))
        }
        let curved = points.contains { $0.incoming != nil || $0.outgoing != nil }
        if !fill { balance(&points,closed:contour.closed) }
        let resolution = curved ? min(12,4096/points.count) : 1
        let samples = points.count * resolution
        remainingVertices -= fill ? samples : (samples+2)*8
        guard remainingVertices >= 0 else { throw DrawingError("SVG tessellation exceeds 500,000 vertices.") }
        let curve = CurveSource(points:points,basis:.bezier,cyclic:contour.closed,resolution:resolution,
                                bevelRadius:radius,profileSides:8,fill:fill)
        let mesh = try curve.generateMesh()
        guard mesh.validate().isValid else { throw DrawingError("Invalid generated curve for '\(name)'.") }
        if paints[color] == nil {
            let material = MaterialResource(name:"SVG \(paints.count+1)",baseColorFactor:SIMD4<Double>(color),
                                            doubleSided:true,alphaMode:color.w < 1 ? .blend : .opaque)
            paints[color] = material.id
            snapshot.materials[material.id] = material
        }
        let data = MeshObjectData(meshID:mesh.meshID,materialSlots:[paints[color]])
        let number = snapshot.objectOrder.count
        let object = SceneObject(name:"\(number+1) · \(name)",collectionID:snapshot.rootCollectionID,
                                 childOrder:number,viewportVisible:visible,renderVisible:visible,kind:.mesh(data))
        snapshot.meshes[mesh.meshID] = mesh
        snapshot.meshNames[mesh.meshID] = object.name
        snapshot.geometrySources[mesh.meshID] = .curve(curve)
        snapshot.objects[object.id] = object
        snapshot.objectOrder.append(object.id)
        snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(object.id)
        bounds = bounds.union(mesh.bounds)
    }
}
