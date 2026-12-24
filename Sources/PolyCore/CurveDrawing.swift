import Foundation
import simd

/// A curve while it is drawn, in world space. Nothing reaches the document before it is finished.
public struct CurveDrawing: Sendable {
    public enum Mode: String, CaseIterable, Sendable { case points, freehand }
    /// `surface` follows what is under the pointer. The others are planes.
    public enum Plane: String, CaseIterable, Sendable { case surface, ground, view, x, y, z }

    public struct Settings: Sendable, Hashable {
        public var mode = Mode.points
        public var plane = Plane.surface
        /// Distance from the surface or plane in meters.
        public var offset = 0.0
        /// How far a freehand curve may be from the stroke, in view points.
        public var tolerance = 4.0
        public var cornerDegrees = 60.0
        /// Pen pressure sets the thickness of freehand curves.
        public var usesPressure = true
        /// Tube radius of a new curve in meters.
        public var radius = 0.04
        public init() {}
    }

    /// A place on a surface in the scene.
    public struct Hit: Sendable {
        public let point: SIMD3<Double>
        public let normal: SIMD3<Double>
        public init(point: SIMD3<Double>, normal: SIMD3<Double>) { self.point = point; self.normal = normal }
    }

    public var settings: Settings
    /// Points so far. When a curve is continued, the first one is its end.
    public private(set) var points: [CurvePoint]
    public private(set) var stroke: [CurvePoint] = []
    /// Where the next point would go.
    public private(set) var next: SIMD3<Double>?
    public private(set) var isClosed = false
    public let continues: Bool
    private let anchor: SIMD3<Double>
    private let otherEnd: SIMD3<Double>?
    private var normal = SIMD3<Double>(0, 1, 0)
    private var pressed: SIMD2<Double>?
    /// The finest world length of a view point along the stroke.
    private var grain = Double.infinity

    /// `anchor` places the view and axis planes. A new curve uses the 3D cursor.
    public init(settings: Settings, anchor: SIMD3<Double>) {
        self.settings = settings
        self.anchor = anchor
        points = []
        continues = false
        otherEnd = nil
    }

    /// Continue a curve from one end. Clicking its other end closes it.
    public init(settings: Settings, from end: SIMD3<Double>, otherEnd: SIMD3<Double>) {
        self.settings = settings
        anchor = end
        points = [CurvePoint(end, incomingKind: .straight, outgoingKind: .straight)]
        continues = true
        self.otherEnd = otherEnd
    }

    public var isHeld: Bool { pressed != nil }
    /// Something Escape or undo can take back.
    public var hasInput: Bool { points.count > (continues ? 1 : 0) || !stroke.isEmpty }

    private func place(at p: SIMD2<Double>, _ lens: CanvasLens, _ hit: Hit?) -> (point: SIMD3<Double>, normal: SIMD3<Double>)? {
        let eye = lens.towardEye, last = stroke.last?.position ?? points.last?.position
        func on(_ through: SIMD3<Double>, _ normal: SIMD3<Double>) -> (point: SIMD3<Double>, normal: SIMD3<Double>)? {
            lens.hit(at: p, plane: through, normal: normal).map { ($0, normal) }
        }
        switch settings.plane {
        case .surface:
            if let hit, hit.point.isFinite, let n = hit.normal.normalized() { return (hit.point + n * settings.offset, n) }
            // Beside every surface the curve goes on at the depth it had.
            if let last { return on(last, eye) }
            return on([0, settings.offset, 0], [0, 1, 0]) ?? on(anchor, eye)
        case .ground: return on([0, settings.offset, 0], [0, 1, 0])
        case .view: return on(last ?? anchor + eye * settings.offset, eye)
        case .x: return on(anchor + [settings.offset, 0, 0], [1, 0, 0])
        case .y: return on(anchor + [0, settings.offset, 0], [0, 1, 0])
        case .z: return on(anchor + [0, 0, settings.offset], [0, 0, 1])
        }
    }

    private func closes(at p: SIMD2<Double>, _ lens: CanvasLens) -> Bool {
        guard !stroke.isEmpty || points.count >= (continues ? 1 : 3) else { return false }
        guard let target = otherEnd ?? points.first?.position ?? stroke.first?.position else { return false }
        return lens.screen(target).map { simd_distance($0, p) <= 10 } ?? false
    }

    public mutating func hover(at p: SIMD2<Double>, lens: CanvasLens, hit: Hit?) {
        next = settings.mode == .points && closes(at: p, lens) ? otherEnd ?? points.first?.position : place(at: p, lens, hit)?.point
    }

    public mutating func leave() { next = nil }

    /// True when this press closes and finishes the curve.
    public mutating func press(at p: SIMD2<Double>, pressure: Double = 1, lens: CanvasLens, hit: Hit?) throws -> Bool {
        guard !isHeld else { return false }
        if settings.mode == .points, closes(at: p, lens) {
            isClosed = true
            return true
        }
        guard let place = place(at: p, lens, hit) else {
            throw PolyCoreError.invalidOperation("The drawing plane is seen edge on here. Turn the view or choose another plane.")
        }
        next = nil
        if settings.mode == .freehand {
            pressed = p
            stroke = []
            grain = .infinity
            add(place.point, pressure, lens)
            return false
        }
        // The second half of a double click is not another point.
        if points.count > (continues ? 1 : 0), let last = points.last.flatMap({ lens.screen($0.position) }), simd_distance(last, p) < 3 { return false }
        guard points.count < 4096 else { throw PolyCoreError.invalidOperation("A curve holds at most 4096 points. Finish this one first.") }
        pressed = p
        normal = place.normal
        points.append(CurvePoint(place.point, incomingKind: .straight, outgoingKind: .straight))
        return false
    }

    private mutating func add(_ p: SIMD3<Double>, _ pressure: Double, _ lens: CanvasLens) {
        guard stroke.count < CurveFit.sampleLimit - 1 else { return }
        let thick = settings.usesPressure && pressure.isFinite ? min(1, max(0.05, pressure)) : 1
        if let length = lens.pointLength(at: p) { grain = min(grain, length) }
        stroke.append(CurvePoint(p, radius: thick))
    }

    public mutating func drag(to p: SIMD2<Double>, pressure: Double = 1, lens: CanvasLens, hit: Hit?) {
        guard let pressed else { return }
        if settings.mode == .freehand {
            if let place = place(at: p, lens, hit) { add(place.point, pressure, lens) }
            return
        }
        guard let i = points.indices.last else { return }
        let here = points[i].position
        guard simd_distance(p, pressed) >= 4 else {
            points[i] = CurvePoint(here, incomingKind: .straight, outgoingKind: .straight)
            return
        }
        let eye = lens.towardEye, plane = abs(simd_dot(normal, eye)) > 0.2 ? normal : eye
        guard let handle = lens.hit(at: p, plane: here, normal: plane) else { return }
        points[i] = CurvePoint(here, incoming: here * 2 - handle, outgoing: handle, incomingKind: .aligned, outgoingKind: .aligned)
    }

    /// True when the curve is finished, which is at the end of every freehand stroke.
    public mutating func release(at p: SIMD2<Double>, lens: CanvasLens) throws -> Bool {
        guard isHeld else { return false }
        pressed = nil
        guard settings.mode == .freehand else { return false }
        defer { stroke = [] }
        guard grain.isFinite else { throw PolyCoreError.invalidOperation("The stroke is outside the view. Draw it again.") }
        let long = zip(stroke, stroke.dropFirst()).reduce(0) { $0 + simd_distance($1.0.position, $1.1.position) } > grain * 40
        if long, closes(at: p, lens), let target = otherEnd ?? stroke.first?.position {
            stroke[stroke.count - 1].position = target
            isClosed = true
        }
        let samples = (continues ? [CurvePoint(points[0].position, radius: stroke.first?.radius ?? 1)] : []) + stroke
        do {
            points = try CurveFit.bezier(samples, tolerance: max(0.1, settings.tolerance) * grain, cornerDegrees: settings.cornerDegrees)
        } catch {
            isClosed = false
            throw error
        }
        return true
    }

    /// Drops the stroke or handle in hand. False when nothing is held.
    public mutating func cancelHold() -> Bool {
        guard isHeld else { return false }
        pressed = nil
        stroke = []
        if settings.mode == .points { _ = removeLast() }
        return true
    }

    /// Goes on drawing after a closing click that could not be used.
    public mutating func reopen() { isClosed = false }

    public mutating func removeLast() -> Bool {
        guard !isHeld, points.count > (continues ? 1 : 0) else { return false }
        points.removeLast()
        return true
    }

    /// The curve as drawn so far, for showing it and for a new object. World space.
    public func curve(closed: Bool = true) throws -> CurveSource {
        guard points.count >= 2 else { throw PolyCoreError.invalidOperation("Draw at least two points, or press Escape to stop.") }
        var result = CurveSource(points: points, basis: .bezier, bevelRadius: settings.radius)
        let clicked = points.indices.filter { points[$0].incomingKind == .straight && points[$0].outgoingKind == .straight }
        if !clicked.isEmpty { result = try result.applying(.handles(.straight), to: CurveSelection(points: clicked)).0 }
        guard isClosed, closed, !continues else { return result }
        return try Self.close(result)
    }

    /// A small loop can be fitted with too few points to close.
    private static func close(_ curve: CurveSource) throws -> CurveSource {
        var curve = curve
        if let a = curve.points.first, let b = curve.points.last, simd_distance(a.position, b.position) < 1e-6 {
            while curve.points.count < 4 { curve = try curve.applying(.insert(segment: curve.points.count - 2, at: 0.5), to: .init()).0 }
        }
        return try curve.applying(.close(true), to: .init()).0
    }

    /// The continued curve in its own space. `end` is true for its last point.
    public func finished(continuing base: CurveSource, end: Bool, world: simd_double4x4) throws -> CurveSource {
        guard continues else { throw PolyCoreError.invalidOperation("This drawing starts a curve of its own.") }
        guard let tip = end ? base.points.last : base.points.first else { throw PolyCoreError.invalidOperation("The continued curve has no points.") }
        if points.count < 2, isClosed { return try base.applying(.close(true), to: .init()).0 }
        guard base.basis != .nurbs else {
            throw PolyCoreError.invalidOperation("Drawing continues poly and Bézier curves. Extrude the end of a NURBS curve, or change its type first.")
        }
        var drawn = try curve(closed: false).transformed(by: world.inverse, keepingTurn: false)
        drawn.bevelRadius = base.bevelRadius
        drawn.taperStart = 1
        drawn.taperEnd = 1
        drawn.points[0].position = tip.position
        if isClosed, let first = end ? base.points.first : base.points.last,
           simd_distance(drawn.points[drawn.points.count - 1].position, first.position) < 1e-6 * max(1, simd_length(first.position)) {
            drawn.points[drawn.points.count - 1].position = first.position
        }
        for i in drawn.points.indices {
            drawn.points[i].radius *= tip.radius * base.taper(at: end ? 1 : 0)
            drawn.points[i].tilt = end ? tip.tilt : -tip.tilt
        }
        // Clicked corners keep a curve of straight sides what it is.
        if base.basis == .poly, points.allSatisfy({ $0.outgoingKind == .straight }) {
            drawn.basis = .poly
            drawn.points = drawn.points.map { CurvePoint($0.position, radius: $0.radius, tilt: $0.tilt) }
        }
        let joined = try base.joined(end: end, to: drawn, otherEnd: false)
        return isClosed ? try Self.close(joined) : joined
    }
}
