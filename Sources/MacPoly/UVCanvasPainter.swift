import AppKit
import simd
import PolyCore

/// Draws the UV map. A value without ties to a view, so that a large map can be drawn away from the main thread.
struct UVCanvasPainter: Sendable {
    struct Colors: Sendable, Equatable {
        var back, tile, line, accent: CGColor
    }
    struct Marks: Sendable, Equatable {
        var faces = [Bool]()
        var overlapping = [Bool](), mirrored = [Bool]()
    }

    let layout: UVLayout
    var points: [SIMD2<Float>]
    var marks: [Bool]
    /// When edges were picked as edges, which lines they are. Otherwise every line between two selected points counts.
    var lineMarks: [Bool]?
    var edges: Set<UInt64>?
    var faces = Marks()
    var stretch: UVStretch?
    var showsMatching = true
    var showsChecker = true
    var mode = UVPickMode.face
    var tile = 1001
    /// Position of UV 0, 0 and the length of one unit, in view points. V points down, as in the view.
    var origin = CGPoint.zero
    var unit: CGFloat = 1
    var size = CGSize.zero
    var colors: Colors

    /// Small maps are drawn at once. Larger ones follow a moment later so that the pointer never waits.
    var isSmall: Bool { layout.lines.count <= 6_000 }

    var tileOrigin: SIMD2<Float> { SIMD2(Float((tile - 1001) % 10), Float((tile - 1001) / 10)) }

    func place(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: origin.x + CGFloat(p.x) * unit, y: origin.y + CGFloat(p.y) * unit) }

    /// From well kept, through blue and yellow, to red.
    static func stretchColor(_ value: Float, _ kind: UVStretch) -> SIMD3<Double> {
        let stops: [SIMD3<Double>], t: Double
        switch kind {
        case .angle: stops = [SIMD3(0.16, 0.42, 0.86), SIMD3(0.22, 0.72, 0.62), SIMD3(0.95, 0.80, 0.25), SIMD3(0.90, 0.22, 0.16)]
            t = Double(min(1, max(0, value * 1.6)))
        case .area: stops = [SIMD3(0.16, 0.36, 0.90), SIMD3(0.55, 0.62, 0.70), SIMD3(0.90, 0.22, 0.16)]
            t = Double(min(1, max(0, (value + 2) / 4)))
        }
        let x = t * Double(stops.count - 1), i = min(stops.count - 2, Int(x))
        return simd_mix(stops[i], stops[i + 1], SIMD3(repeating: x - Double(i)))
    }

    /// True when both draw the same picture. Unchanged lists share their storage, so this is quick.
    func draws(sameAs other: UVCanvasPainter) -> Bool {
        layout === other.layout && origin == other.origin && unit == other.unit && size == other.size && tile == other.tile && mode == other.mode &&
            stretch == other.stretch && showsMatching == other.showsMatching && showsChecker == other.showsChecker && colors == other.colors &&
            marks == other.marks && edges == other.edges && faces == other.faces && points == other.points
    }

    func paint(_ context: CGContext) {
        let view = CGRect(origin: .zero, size: size)
        context.setFillColor(colors.back)
        context.fill(view)
        paintTile(context, view)
        guard points.count == layout.points.count, !points.isEmpty else { return }
        let at = points.map(place)
        paintFaces(context, at, view)
        paintLines(context, at, view)
        paintPoints(context, at, view)
    }

    private func paintTile(_ context: CGContext, _ view: CGRect) {
        let corner = place(tileOrigin), rect = CGRect(x: corner.x, y: corner.y, width: unit, height: unit)
        context.setFillColor(colors.tile)
        context.fill(rect)
        if showsChecker {
            let cell = unit / 8
            let palette = [(0.24, 0.27, 0.34), (0.32, 0.36, 0.44), (0.28, 0.32, 0.29), (0.36, 0.33, 0.28)]
            for (index, color) in palette.enumerated() {
                context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
                context.fill((0..<16).map { i in
                    CGRect(x: rect.minX + CGFloat((i % 4) * 2 + index % 2) * cell, y: rect.minY + CGFloat((i / 4) * 2 + index / 2) * cell, width: cell, height: cell)
                })
            }
        }
        // Neighboring tiles, as far as they are in view
        context.setStrokeColor(colors.line.copy(alpha: 0.18)!)
        context.setLineWidth(1)
        if unit > 24 {
            var x = origin.x + ceil((view.minX - origin.x) / unit) * unit
            while x < view.maxX { context.strokeLineSegments(between: [CGPoint(x: x, y: view.minY), CGPoint(x: x, y: view.maxY)]); x += unit }
            var y = origin.y + ceil((view.minY - origin.y) / unit) * unit
            while y < view.maxY { context.strokeLineSegments(between: [CGPoint(x: view.minX, y: y), CGPoint(x: view.maxX, y: y)]); y += unit }
        }
        context.setStrokeColor(colors.line.copy(alpha: 0.6)!)
        context.setLineWidth(1.2)
        context.stroke(rect)
        for (color, end) in [(CGColor(srgbRed: 0.93, green: 0.30, blue: 0.28, alpha: 1), CGPoint(x: rect.maxX + 12, y: rect.minY)),
                             (CGColor(srgbRed: 0.24, green: 0.72, blue: 0.36, alpha: 1), CGPoint(x: rect.minX, y: rect.maxY + 12))] {
            context.setStrokeColor(color)
            context.strokeLineSegments(between: [rect.origin, end])
        }
    }

    private func paintFaces(_ context: CGContext, _ at: [CGPoint], _ view: CGRect) {
        let bins = 24
        let values = stretch.map { layout.stretch($0, points: points) }
        var paths = [Int: [CGMutablePath]](), filled = [Int: Int]()
        let corners = layout.cornerPoints
        for f in layout.facePieces.indices {
            let start = layout.faceStarts[f], count = layout.faceStarts[f + 1] - start
            guard count >= 3 else { continue }
            var low = CGPoint(x: CGFloat.infinity, y: .infinity), high = CGPoint(x: -CGFloat.infinity, y: -.infinity), area: CGFloat = 0
            var outline = [CGPoint]()
            outline.reserveCapacity(count)
            for c in start..<(start + count) {
                let p = at[Int(corners[c])]
                low.x = min(low.x, p.x); low.y = min(low.y, p.y); high.x = max(high.x, p.x); high.y = max(high.y, p.y)
                if let last = outline.last { area += last.x * p.y - p.x * last.y }
                outline.append(p)
            }
            guard high.x >= view.minX, low.x <= view.maxX, high.y >= view.minY, low.y <= view.maxY else { continue }
            area += outline[count - 1].x * outline[0].y - outline[0].x * outline[count - 1].y
            // Faces of one color share a path. All of them have to turn the same way, or overlaps would cut holes.
            if area < 0 { outline.reverse() }
            let key: Int
            if faces.faces.indices.contains(f), faces.faces[f] { key = 1 }
            else if let values, let stretch { key = 10 + min(bins - 1, max(0, Int((stretch == .angle ? values[f] : (values[f] + 2) / 4) * Float(bins)))) }
            else if faces.mirrored.indices.contains(f), faces.mirrored[f] { key = 2 }
            else if faces.overlapping.indices.contains(f), faces.overlapping[f] { key = 3 }
            else { key = 0 }
            // The time to fill a path grows with the square of its parts, so keep each one short.
            if filled[key, default: 0] % 64 == 0 { paths[key, default: []].append(CGMutablePath()) }
            filled[key, default: 0] += 1
            paths[key]!.last!.addLines(between: outline)
            paths[key]!.last!.closeSubpath()
        }
        for key in paths.keys.sorted() {
            switch key {
            case 0: context.setFillColor(CGColor(srgbRed: 0.25, green: 0.78, blue: 0.92, alpha: 0.18))
            case 1: context.setFillColor(colors.accent.copy(alpha: stretch == nil ? 0.42 : 0.6)!)
            case 2: context.setFillColor(CGColor(srgbRed: 0.95, green: 0.22, blue: 0.20, alpha: 0.45))
            case 3: context.setFillColor(CGColor(srgbRed: 1, green: 0.58, blue: 0.10, alpha: 0.42))
            default:
                let t = (Float(key - 10) + 0.5) / Float(bins)
                let color = Self.stretchColor(stretch == .angle ? t : t * 4 - 2, stretch ?? .angle)
                context.setFillColor(CGColor(srgbRed: color.x, green: color.y, blue: color.z, alpha: 0.82))
            }
            for path in paths[key]! {
                context.addPath(path)
                context.fillPath()
            }
        }
    }

    private func paintLines(_ context: CGContext, _ at: [CGPoint], _ view: CGRect) {
        var inner = [CGPoint](), border = [CGPoint](), chosen = [CGPoint](), chosenInner = [CGPoint]()
        let whole = mode == .island || mode == .face
        inner.reserveCapacity(layout.lines.count * 2)
        // Lines closer together than a pixel only make a gray surface.
        let crowded = layout.lines.count > 40_000
        for (index, line) in layout.lines.enumerated() {
            let a = at[Int(line.a)], b = at[Int(line.b)]
            if max(a.x, b.x) < view.minX || min(a.x, b.x) > view.maxX || max(a.y, b.y) < view.minY || min(a.y, b.y) > view.maxY { continue }
            let isChosen = marks[Int(line.a)] && marks[Int(line.b)] && lineMarks?[index] != false
            if whole && !line.border && isChosen { chosenInner.append(a); chosenInner.append(b) }
            else if isChosen { chosen.append(a); chosen.append(b) }
            else if line.border { border.append(a); border.append(b) }
            else if !crowded || abs(a.x - b.x) + abs(a.y - b.y) > 1.5 { inner.append(a); inner.append(b) }
        }
        func stroke(_ list: [CGPoint], _ color: CGColor, _ width: CGFloat) {
            guard !list.isEmpty else { return }
            context.setStrokeColor(color)
            context.setLineWidth(width)
            // Short batches. One stroke with thousands of lines takes seconds.
            for start in stride(from: 0, to: list.count, by: 48) { context.strokeLineSegments(between: Array(list[start..<min(list.count, start + 48)])) }
        }
        if crowded { context.setShouldAntialias(false) }
        stroke(inner, colors.line.copy(alpha: 0.45)!, 0.75)
        context.setShouldAntialias(true)
        stroke(border, colors.line.copy(alpha: 0.95)!, 1.4)
        stroke(chosenInner, CGColor(srgbRed: 1, green: 0.84, blue: 0.16, alpha: 0.75), 0.9)
        // Yellow needs a dark edge to stay visible on light images.
        if chosen.count < 40_000 { stroke(chosen, CGColor(gray: 0.12, alpha: 1), 3.4) }
        stroke(chosen, CGColor(srgbRed: 1, green: 0.84, blue: 0.16, alpha: 1), 1.8)
        if showsMatching, mode != .island {
            // The partner of every selected outline edge, on the other piece
            let partners = layout.matchingLines(marks, edges: edges).filter { !(marks[Int($0.a)] && marks[Int($0.b)]) }
            context.setLineDash(phase: 0, lengths: [5, 3])
            stroke(partners.flatMap { [at[Int($0.a)], at[Int($0.b)]] }, CGColor(srgbRed: 1, green: 0.36, blue: 0.78, alpha: 1), 2.6)
            context.setLineDash(phase: 0, lengths: [])
        }
    }

    private func paintPoints(_ context: CGContext, _ at: [CGPoint], _ view: CGRect) {
        var plain = [CGRect](), chosen = [CGRect](), pins = [CGRect]()
        for i in at.indices where view.insetBy(dx: -5, dy: -5).contains(at[i]) {
            func dot(_ r: CGFloat) -> CGRect { CGRect(x: at[i].x - r, y: at[i].y - r, width: r * 2, height: r * 2) }
            if layout.isPinned(i) { pins.append(dot(marks[i] ? 5 : 4)) }
            else if mode == .point { if marks[i] { chosen.append(dot(3.5)) } else { plain.append(dot(1.75)) } }
        }
        func fill(_ list: [CGRect], _ color: CGColor, ring: CGFloat) {
            guard !list.isEmpty else { return }
            context.setFillColor(CGColor(gray: 0, alpha: 0.75))
            context.fill(list.map { $0.insetBy(dx: -ring, dy: -ring) })
            context.setFillColor(color)
            context.fill(list)
        }
        // Points that would cover the whole map hide it instead of showing it.
        if CGFloat(plain.count) * 40 < size.width * size.height { fill(plain, CGColor(gray: 1, alpha: 1), ring: 0.75) }
        fill(chosen, CGColor(srgbRed: 1, green: 0.84, blue: 0.16, alpha: 1), ring: 1)
        guard pins.count < 4000 else { return fill(pins, CGColor(srgbRed: 1, green: 0.22, blue: 0.42, alpha: 1), ring: 1) }
        for pin in pins {
            context.setFillColor(CGColor(srgbRed: 1, green: 0.22, blue: 0.42, alpha: 1))
            context.fillEllipse(in: pin)
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.setLineWidth(1.2)
            context.strokeEllipse(in: pin)
        }
    }
}
