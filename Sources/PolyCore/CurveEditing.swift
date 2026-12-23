import Foundation
import simd

/// Chosen points and handles of one curve. Indices belong to one version of the points.
public struct CurveSelection: Sendable, Hashable {
    public enum Part: Hashable, Sendable { case point, incoming, outgoing }

    public struct Item: Hashable, Sendable {
        public var index: Int
        public var part: Part
        public init(_ index: Int, _ part: Part = .point) {
            self.index = index
            self.part = part
        }
    }

    public var items: Set<Item>
    public var active: Int?

    public init(items: Set<Item> = [], active: Int? = nil) {
        self.items = items
        self.active = active
    }

    public init(points: some Sequence<Int>, active: Int? = nil) {
        self.init(items: Set(points.map { Item($0) }), active: active)
    }

    public static func all(of curve: CurveSource) -> Self { Self(points: curve.points.indices) }

    public var isEmpty: Bool { items.isEmpty }
    /// Points chosen themselves, in order.
    public var points: [Int] { items.filter { $0.part == .point }.map(\.index).sorted() }
    /// Points chosen themselves or through a handle, in order.
    public var touched: [Int] { Set(items.map(\.index)).sorted() }
}

public enum CurveEdit: Sendable {
    /// Pivot, basis and motion are in world space, as for meshes. `world` places the curve object.
    case transform(MeshEditTransform, world: simd_double4x4)
    /// Continue from the chosen ends by an offset in the curve's own space.
    case extrude(SIMD3<Double>)
    /// `at` runs from 0 to 1 along the segment that starts at this point.
    case insert(segment: Int, at: Double)
    case delete
    case close(Bool)
    case reverse
    case handles(CurveHandle)
    case radius(factor: Double)
    case tilt(radians: Double)
}

private func refusal(_ message: String) -> PolyCoreError { .invalidOperation(message) }

public extension CurveSource {
    /// Refuses with a reason, and leaves this curve as it is.
    func applying(_ edit: CurveEdit, to selection: CurveSelection) throws -> (CurveSource, CurveSelection) {
        guard selection.items.allSatisfy({ points.indices.contains($0.index) }) else {
            throw refusal("The chosen curve points no longer exist. Select them again.")
        }
        let made: (CurveSource, CurveSelection)
        switch edit {
        case .transform(let request, let world): made = (try transformed(request, world: world, selection), selection)
        case .extrude(let offset): made = try extruded(by: offset, selection)
        case .insert(let segment, let place): made = try inserted(in: segment, at: place)
        case .delete: made = (try deleting(selection), CurveSelection())
        case .close(let on):
            let closed = try closing(on)
            // Ends that met are one point now, the first.
            func kept(_ i: Int) -> Int { i < closed.points.count ? i : 0 }
            made = (closed, CurveSelection(items: Set(selection.items.map { .init(kept($0.index), $0.part) }), active: selection.active.map(kept)))
        case .reverse:
            let last = points.count - 1
            func moved(_ i: Int) -> Int { cyclic ? (points.count - i) % points.count : last - i }
            made = (reversed(), CurveSelection(items: Set(selection.items.map { item in
                .init(moved(item.index), item.part == .point ? .point : item.part == .incoming ? .outgoing : .incoming)
            }), active: selection.active.map(moved)))
        case .handles(let kind): made = (try settingHandles(kind, selection), selection)
        case .radius(let factor):
            guard factor.isFinite, factor > 0 else { throw refusal("The radius factor must be above zero.") }
            made = (try changing(selection) { $0.radius *= factor }, selection)
        case .tilt(let radians):
            guard radians.isFinite else { throw refusal("The tilt must be a finite angle.") }
            made = (try changing(selection) { $0.tilt += radians }, selection)
        }
        try made.0.validate()
        return made
    }

    /// Where a point or handle is. A handle that was never placed lies a third of the way to its neighbour.
    /// Nil for the outer handle of an open end, and for curves without handles.
    func position(of item: CurveSelection.Item) -> SIMD3<Double>? {
        guard points.indices.contains(item.index) else { return nil }
        let point = points[item.index]
        switch item.part {
        case .point: return point.position
        case .incoming: return basis == .bezier ? point.incoming ?? third(item.index, from: item.index - 1) : nil
        case .outgoing: return basis == .bezier ? point.outgoing ?? third(item.index, from: item.index + 1) : nil
        }
    }

    /// Cut at a point. An open curve becomes two. A closed curve opens there, and there is no second part.
    func split(at index: Int) throws -> (CurveSource, CurveSource?) {
        guard points.indices.contains(index) else { throw refusal("Choose the point to split at.") }
        guard !fill else { throw refusal("Turn off Fill before splitting. Only closed curves can be filled.") }
        guard trimStart == 0, trimEnd == 1 else { throw refusal("Set the trim range to the whole curve before splitting it.") }
        var first = self
        if cyclic {
            first.cyclic = false
            first.points = Array(points[index...] + points[...index])
            first.releaseEnds()
            try first.validate()
            return (first, nil)
        }
        guard index > 0, index < points.count - 1 else {
            throw refusal("Choose a point between the two ends. Nothing lies beyond an end.")
        }
        guard basis != .nurbs || min(index, points.count - 1 - index) >= degree else {
            throw refusal("Each part of a NURBS curve needs more than \(degree) points. Split nearer the middle or lower the degree.")
        }
        var second = self
        first.points = Array(points[...index])
        second.points = Array(points[index...])
        let middle = taper(at: Double(index) / Double(points.count - 1))
        first.taperEnd = middle
        second.taperStart = middle
        first.releaseEnds()
        second.releaseEnds()
        try first.validate()
        try second.validate()
        return (first, second)
    }

    /// Continue this curve with another one. `end` and `otherEnd` are true for the last point of each curve.
    /// The other curve must be in this curve's space. Ends in the same place become one point, others get a new segment.
    func joined(end: Bool, to other: CurveSource, otherEnd: Bool) throws -> CurveSource {
        guard !cyclic, !other.cyclic else { throw refusal("A closed curve has no end to join. Open it first.") }
        guard [trimStart, other.trimStart] == [0, 0], [trimEnd, other.trimEnd] == [1, 1] else {
            throw refusal("Set the trim range of both curves to the whole curve before joining them.")
        }
        guard (basis == .nurbs) == (other.basis == .nurbs), basis != .nurbs || degree == other.degree else {
            throw refusal("A NURBS curve joins only another NURBS curve of the same degree.")
        }
        try validate()
        try other.validate()
        var here = self, there = other
        if basis != other.basis {
            // Straight sides stay straight. Handles left over from an earlier curve type must not come back.
            if basis == .poly { here.dropHandles() } else { there.dropHandles() }
        }
        if taperStart != 1 || taperEnd != 1 || other.taperStart != 1 || other.taperEnd != 1 {
            here.bakeTaper()
            there.bakeTaper()
        }
        for i in there.points.indices { there.points[i].radius *= other.bevelRadius / bevelRadius }
        here.releaseEnds()
        there.releaseEnds()
        if end == otherEnd { there = there.reversed() }
        var first = end ? here : there, second = end ? there : here
        let last = first.points.count - 1
        var a = first.points[last]
        let b = second.points[0]
        if simd_distance(a.position, b.position) < 1e-6 {
            // The kept curve decides where the shared point is, and the handles keep their directions.
            let shared = end ? a : b
            a = CurvePoint(shared.position, incoming: a.incoming.map { $0 + shared.position - a.position },
                           outgoing: b.outgoing.map { $0 + shared.position - b.position }, weight: shared.weight,
                           radius: shared.radius, tilt: shared.tilt, incomingKind: a.incomingKind, outgoingKind: b.outgoingKind)
            // Two curves seldom meet in one direction. Turning a handle to align them would bend one of them.
            if let u = a.incoming.flatMap({ ($0 - a.position).normalized() }), let v = a.outgoing.flatMap({ ($0 - a.position).normalized() }),
               simd_length(u + v) > 1e-6 {
                if a.incomingKind == .aligned { a.incomingKind = .free }
                if a.outgoingKind == .aligned { a.outgoingKind = .free }
            }
            first.points[last] = a
            second.points.removeFirst()
        } else {
            if first.points[last].incomingKind == .aligned { first.points[last].incomingKind = .free }
            if second.points[0].outgoingKind == .aligned { second.points[0].outgoingKind = .free }
            first.points[last].outgoing = nil
            first.points[last].outgoingKind = first.points[last].outgoingKind == nil ? nil : .straight
            second.points[0].incoming = nil
            second.points[0].incomingKind = second.points[0].incomingKind == nil ? nil : .straight
        }
        guard first.points.count + second.points.count <= 4096 else {
            throw refusal("The joined curve would have more than 4096 points. Resample one of the curves first.")
        }
        var result = here
        result.points = first.points + second.points
        if basis != other.basis { result.basis = .bezier }
        result.resolution = max(resolution, other.basis == .poly ? 1 : other.resolution)
        result.settleHandles(from: nil)
        try result.validate()
        return result
    }

    /// The same path run the other way. The first point of a closed curve stays first.
    func reversed() -> CurveSource {
        var result = self
        var order = Array(points.indices.reversed())
        if cyclic { order = [0] + order.dropLast() }
        result.points = order.map { i in
            let p = points[i]
            return CurvePoint(p.position, incoming: p.outgoing, outgoing: p.incoming, weight: p.weight, radius: p.radius, tilt: -p.tilt,
                              incomingKind: p.outgoingKind, outgoingKind: p.incomingKind)
        }
        (result.taperStart, result.taperEnd) = (taperEnd, taperStart)
        (result.trimStart, result.trimEnd) = (1 - trimEnd, 1 - trimStart)
        // The sweep starts from a fixed direction at the first point. Tilt makes up the difference, so the tube does not turn.
        if let old = try? frames().last, let new = try? result.frames().first {
            let turn = atan2(simd_dot(new.tangent, simd_cross(new.normal, old.normal)), simd_dot(new.normal, old.normal))
            if turn.isFinite, abs(turn) > 1e-7 { for i in result.points.indices { result.points[i].tilt += turn } }
        }
        return result
    }

    /// The same curve with fewer samples, for previews of heavy tubes. Unchanged when it is light enough.
    /// Points and corners of an own profile always stay, so such a curve can remain above the limit.
    func simplified(maxVertices: Int) -> CurveSource {
        let sides = profile?.sideCount ?? profileSides, steps = basis == .poly ? 1 : resolution
        let segments = max(1, segmentCount)
        guard !fill, segments * steps * sides > maxVertices else { return self }
        var result = self
        if basis != .poly { result.resolution = min(steps, max(2, maxVertices / (segments * sides))) }
        let rings = segments * (basis == .poly ? 1 : result.resolution)
        if profile == nil, rings * sides > maxVertices { result.profileSides = min(sides, max(4, maxVertices / rings)) }
        return result
    }
}

// MARK: - Edits

extension CurveSource {
    func taper(at t: Double) -> Double { taperStart * (1 - t) + taperEnd * t }

    private func neighbour(_ i: Int) -> Int? {
        if points.indices.contains(i) { return i }
        return cyclic ? (i + points.count) % points.count : nil
    }

    private func third(_ i: Int, from j: Int) -> SIMD3<Double>? {
        neighbour(j).map { points[i].position + (points[$0].position - points[i].position) / 3 }
    }

    /// An open end has no segment beyond it, so a smooth handle there would turn straight and bend the curve.
    private mutating func releaseEnds() {
        for i in [0, points.count - 1] {
            if points[i].incomingKind == .smooth { points[i].incomingKind = .free }
            if points[i].outgoingKind == .smooth { points[i].outgoingKind = .free }
        }
    }

    private mutating func dropHandles() {
        for i in points.indices { points[i] = CurvePoint(points[i].position, weight: points[i].weight, radius: points[i].radius, tilt: points[i].tilt) }
    }

    private mutating func bakeTaper() {
        let last = Double(points.count - 1)
        for i in points.indices { points[i].radius *= taper(at: Double(i) / last) }
        taperStart = 1
        taperEnd = 1
    }

    private func changing(_ selection: CurveSelection, _ change: (inout CurvePoint) -> Void) throws -> CurveSource {
        guard !selection.isEmpty else { throw refusal("Select curve points first.") }
        var result = self
        for i in selection.touched { change(&result.points[i]) }
        return result
    }

    private func transformed(_ request: MeshEditTransform, world: simd_double4x4, _ selection: CurveSelection) throws -> CurveSource {
        guard !selection.isEmpty else { throw refusal("Select curve points or handles first.") }
        guard basis == .bezier || selection.items.allSatisfy({ $0.part == .point }) else { throw refusal("Only Bézier curves have handles.") }
        let inverse = world.inverse
        guard world.isFinite, inverse.isFinite else { throw refusal("This object has a zero or invalid scale. Fix its scale first.") }
        let motion = try request.matrix()
        func local(around center: SIMD3<Double>) -> simd_double4x4 {
            inverse * Transform(translation: center).matrix * motion * Transform(translation: -center).matrix * world
        }
        let shared = local(around: request.pivot)
        var weights = [Double](repeating: 0, count: points.count)
        for i in selection.points { weights[i] = 1 }
        if let radius = request.proportionalRadius {
            let sources = selection.items.compactMap { position(of: $0).map(world.transformPoint) }
            for i in points.indices where weights[i] == 0 {
                let place = world.transformPoint(points[i].position)
                let nearest = sources.reduce(Double.infinity) { min($0, simd_distance_squared($1, place)) }
                weights[i] = request.falloff.weight(distance: nearest.squareRoot(), radius: radius)
            }
        }
        var result = self
        var grabbed = Set<CurveSelection.Item>()
        for i in points.indices where weights[i] > 0 {
            let w = weights[i], matrix = request.individualOrigins ? local(around: world.transformPoint(points[i].position)) : shared
            func moved(_ p: SIMD3<Double>) -> SIMD3<Double> { w >= 1 ? matrix.transformPoint(p) : p + (matrix.transformPoint(p) - p) * w }
            result.points[i].position = moved(points[i].position)
            result.points[i].incoming = points[i].incoming.map(moved)
            result.points[i].outgoing = points[i].outgoing.map(moved)
        }
        for item in selection.items where item.part != .point && weights[item.index] < 1 {
            guard let place = position(of: item) else { throw refusal("An open end has no handle beyond it. Close the curve or extrude the end first.") }
            let matrix = request.individualOrigins ? local(around: world.transformPoint(points[item.index].position)) : shared
            if item.part == .incoming { result.points[item.index].incoming = matrix.transformPoint(place) }
            else { result.points[item.index].outgoing = matrix.transformPoint(place) }
            grabbed.insert(item)
        }
        result.settleHandles(from: self, grabbed: grabbed)
        return result
    }

    private func extruded(by offset: SIMD3<Double>, _ selection: CurveSelection) throws -> (CurveSource, CurveSelection) {
        guard !cyclic else { throw refusal("A closed curve has no end to extrude. Open it first, or insert a point.") }
        let last = points.count - 1, chosen = selection.touched
        guard !chosen.isEmpty, chosen.allSatisfy({ $0 == 0 || $0 == last }) else {
            throw refusal("Extrude continues an end of the curve. Select only the first or last point, or insert a point instead.")
        }
        guard offset.isFinite, simd_length(offset) > 1e-9 else { throw refusal("Move the new point away from the end.") }
        guard points.count + chosen.count <= 4096 else { throw refusal("A curve holds at most 4096 points.") }
        var made = points
        var origins = points.indices.map { Double($0) / Double(last) }
        func next(_ p: CurvePoint) -> CurvePoint {
            CurvePoint(p.position + offset, weight: p.weight, radius: p.radius, tilt: p.tilt,
                       incomingKind: p.incomingKind == nil ? nil : .aligned, outgoingKind: p.outgoingKind == nil ? nil : .aligned)
        }
        var added: [Int] = []
        if chosen.contains(last) {
            var point = next(points[last])
            // The old end's outer handle was never used. The new segment starts straight unless the handle is automatic.
            if made[last].outgoingKind != .smooth, made[last].outgoingKind != .straight { made[last].outgoing = nil }
            point.outgoingKind = point.outgoingKind == nil ? nil : .free
            made.append(point)
            origins.append(1 + 1 / Double(last))
            added.append(made.count - 1)
        }
        if chosen.contains(0) {
            var point = next(points[0])
            if made[0].incomingKind != .smooth, made[0].incomingKind != .straight { made[0].incoming = nil }
            point.incomingKind = point.incomingKind == nil ? nil : .free
            made.insert(point, at: 0)
            origins.insert(-1 / Double(last), at: 0)
            added = added.map { $0 + 1 } + [0]
        }
        var result = retimed(made, origins: origins)
        let placed = result.placeMissingHandles()
        result.settleHandles(from: nil, fresh: placed)
        let active = selection.active == 0 && added.contains(0) ? 0 : added.max()
        return (result, CurveSelection(points: added, active: active))
    }

    private func inserted(in segment: Int, at f: Double) throws -> (CurveSource, CurveSelection) {
        let segments = cyclic ? points.count : points.count - 1
        guard (0..<segments).contains(segment) else { throw refusal("Choose a segment of the curve.") }
        guard f.isFinite, f > 1e-6, f < 1 - 1e-6 else { throw refusal("Insert the new point between the ends of the segment.") }
        guard points.count < 4096 else { throw refusal("A curve holds at most 4096 points.") }
        let j = (segment + 1) % points.count
        var made = points
        let a = points[segment], b = points[j]
        func mix(_ x: Double, _ y: Double) -> Double { x * (1 - f) + y * f }
        func mix(_ p: SIMD3<Double>, _ q: SIMD3<Double>) -> SIMD3<Double> { p * (1 - f) + q * f }
        var point = CurvePoint(mix(a.position, b.position), weight: mix(a.weight, b.weight), radius: mix(a.radius, b.radius), tilt: mix(a.tilt, b.tilt))
        if basis == .bezier, a.outgoing != nil || b.incoming != nil {
            let c = position(of: .init(segment, .outgoing))!, d = position(of: .init(j, .incoming))!
            let ac = mix(a.position, c), cd = mix(c, d), db = mix(d, b.position)
            point.incoming = mix(ac, cd)
            point.outgoing = mix(cd, db)
            point.position = mix(point.incoming!, point.outgoing!)
            made[segment].outgoing = ac
            made[j].incoming = db
        }
        if basis == .bezier, [a.incomingKind, a.outgoingKind, b.incomingKind, b.outgoingKind].contains(where: { $0 != nil }) {
            // Automatic handles beside the new point would aim somewhere else now. They keep their place instead.
            let straight = [a.outgoingKind, b.incomingKind].allSatisfy { $0 == .straight }
            point.incomingKind = straight ? .straight : .aligned
            point.outgoingKind = point.incomingKind
            for i in [segment, j] {
                if made[i].incomingKind == .smooth { made[i].incomingKind = .aligned }
                if made[i].outgoingKind == .smooth { made[i].outgoingKind = .aligned }
            }
            if !straight {
                if made[segment].outgoingKind == .straight { made[segment].outgoingKind = .free }
                if made[j].incomingKind == .straight { made[j].incomingKind = .free }
            }
        }
        made.insert(point, at: segment + 1)
        var origins = points.indices.map { Double($0) / Double(segments) }
        origins.insert((Double(segment) + f) / Double(segments), at: segment + 1)
        var result = retimed(made, origins: origins)
        result.placeMissingHandles()
        return (result, CurveSelection(points: [segment + 1], active: segment + 1))
    }

    private func deleting(_ selection: CurveSelection) throws -> CurveSource {
        let removed = Set(selection.points)
        guard !removed.isEmpty else { throw refusal("Select the points to delete. A handle cannot be deleted without its point.") }
        let kept = points.indices.filter { !removed.contains($0) }, least = cyclic ? 3 : 2
        guard kept.count >= least else {
            throw refusal(cyclic ? "A closed curve needs three points. Open it first, or delete the whole object."
                          : "A curve needs two points. Delete the whole object instead.")
        }
        guard basis != .nurbs || kept.count > degree else {
            throw refusal("A NURBS curve of degree \(degree) needs more than \(degree) points. Lower the degree first.")
        }
        let segments = Double(cyclic ? points.count : points.count - 1)
        var result = retimed(kept.map { points[$0] }, origins: kept.map { Double($0) / segments })
        result.settleHandles(from: nil)
        return result
    }

    private func closing(_ on: Bool) throws -> CurveSource {
        guard on != cyclic else { throw refusal(on ? "This curve is already closed." : "This curve is already open.") }
        var made = points
        var result = self
        if on {
            guard taperStart == taperEnd else {
                throw refusal("Make the start and end taper equal before closing. Use point radii to vary the thickness.")
            }
            // Ends in the same place would leave a segment of no length between them.
            if simd_distance(made[0].position, made[made.count - 1].position) < 1e-6 {
                let last = made.removeLast()
                made[0].incoming = last.incoming.map { $0 + made[0].position - last.position }
                made[0].incomingKind = last.incomingKind
            } else {
                for (i, isStart) in [(0, true), (made.count - 1, false)] {
                    // Outer handles were never used, and may point anywhere.
                    if isStart, made[i].incomingKind != .smooth { made[i].incoming = nil }
                    if !isStart, made[i].outgoingKind != .smooth { made[i].outgoing = nil }
                }
            }
            guard made.count >= 3 else { throw refusal("A closed curve needs three points in different places.") }
        } else {
            guard !fill else { throw refusal("Turn off Fill before opening the curve. Only closed curves can be filled.") }
        }
        let was = Double(cyclic ? points.count : points.count - 1)
        result.cyclic = on
        result = result.retimed(made, origins: made.indices.map { Double($0) / was })
        if !on { result.releaseEnds() }
        let placed = result.placeMissingHandles()
        result.settleHandles(from: nil, fresh: placed)
        return result
    }

    private func settingHandles(_ kind: CurveHandle, _ selection: CurveSelection) throws -> CurveSource {
        guard basis == .bezier else { throw refusal("Only Bézier curves have handles. Change the curve type to Bézier first.") }
        guard !selection.isEmpty else { throw refusal("Select curve points or handles first.") }
        var result = self
        var fresh = Set<CurveSelection.Item>()
        for item in selection.items {
            for part in item.part == .point ? [CurveSelection.Part.incoming, .outgoing] : [item.part] {
                if part == .incoming { result.points[item.index].incomingKind = kind } else { result.points[item.index].outgoingKind = kind }
                fresh.insert(.init(item.index, part))
            }
        }
        result.placeMissingHandles()
        result.settleHandles(from: nil, fresh: fresh)
        return result
    }

    /// New points for this curve. `origins` says where each was on the old curve, so trim and thickness stay in place.
    private func retimed(_ made: [CurvePoint], origins: [Double]) -> CurveSource {
        var result = self
        result.points = made
        let segments = Double(result.cyclic ? made.count : made.count - 1)
        if taperStart != taperEnd, basis != .nurbs {
            for i in made.indices {
                result.points[i].radius *= taper(at: min(1, max(0, origins[i]))) / taper(at: Double(i) / segments)
            }
        }
        func moved(_ t: Double) -> Double {
            if t <= 0 || t >= 1 { return t }
            let stops = result.cyclic ? origins + [1] : origins
            guard let next = stops.firstIndex(where: { $0 >= t }) else { return 1 }
            guard next > 0 else { return 0 }
            let part = (t - stops[next - 1]) / (stops[next] - stops[next - 1])
            return min(1, (Double(next - 1) + part) / segments)
        }
        (result.trimStart, result.trimEnd) = (moved(trimStart), moved(trimEnd))
        if result.trimStart >= result.trimEnd { (result.trimStart, result.trimEnd) = (0, 1) }
        return result
    }

    /// A handle with a type always has a stored place where it has a neighbour.
    @discardableResult
    private mutating func placeMissingHandles() -> Set<CurveSelection.Item> {
        var placed = Set<CurveSelection.Item>()
        guard basis == .bezier else { return placed }
        for i in points.indices {
            if points[i].incomingKind != nil, points[i].incoming == nil, let place = third(i, from: i - 1) {
                points[i].incoming = place
                placed.insert(.init(i, .incoming))
            }
            if points[i].outgoingKind != nil, points[i].outgoing == nil, let place = third(i, from: i + 1) {
                points[i].outgoing = place
                placed.insert(.init(i, .outgoing))
            }
        }
        return placed
    }

    /// Straight and smooth handles follow their neighbours. An aligned handle follows the one across its point.
    /// `before` is the same points earlier, `grabbed` are handles moved on their own, `fresh` handles just got their type.
    private mutating func settleHandles(from before: CurveSource?, grabbed: Set<CurveSelection.Item> = [], fresh: Set<CurveSelection.Item> = []) {
        guard basis == .bezier, points.contains(where: { $0.incomingKind != nil || $0.outgoingKind != nil }) else { return }
        for item in grabbed {
            // Pulling an automatic handle takes it over, as artists expect from other tools.
            let i = item.index, own = item.part == .incoming ? points[i].incomingKind : points[i].outgoingKind
            if own == .smooth {
                if points[i].incomingKind == .smooth { points[i].incomingKind = .aligned }
                if points[i].outgoingKind == .smooth { points[i].outgoingKind = .aligned }
            } else if own == .straight {
                if item.part == .incoming { points[i].incomingKind = .free } else { points[i].outgoingKind = .free }
            }
        }
        for i in points.indices {
            let p = points[i].position
            let back = neighbour(i - 1).map { points[$0].position - p }, ahead = neighbour(i + 1).map { points[$0].position - p }
            if points[i].incomingKind == .straight { points[i].incoming = back.map { p + $0 / 3 } }
            if points[i].outgoingKind == .straight { points[i].outgoing = ahead.map { p + $0 / 3 } }
            if points[i].incomingKind == .smooth || points[i].outgoingKind == .smooth {
                var a = back.map { $0 / 3 }, b = ahead.map { $0 / 3 }
                if let back, let ahead, let u = back.normalized(), let v = ahead.normalized(),
                   let along = (simd_length(v - u) > 1e-9 ? v - u : ahead).normalized() {
                    a = -along * (simd_length(back) / 3)
                    b = along * (simd_length(ahead) / 3)
                }
                if points[i].incomingKind == .smooth { points[i].incoming = a.map { p + $0 } }
                if points[i].outgoingKind == .smooth { points[i].outgoing = b.map { p + $0 } }
            }
            align(i, before: before?.points[i], grabbed: grabbed, fresh: fresh)
        }
    }

    private mutating func align(_ i: Int, before: CurvePoint?, grabbed: Set<CurveSelection.Item>, fresh: Set<CurveSelection.Item>) {
        let point = points[i], p = point.position
        guard point.incomingKind == .aligned || point.outgoingKind == .aligned else { return }
        guard let a = point.incoming.map({ $0 - p }), let b = point.outgoing.map({ $0 - p }),
              let u = a.normalized(), let v = b.normalized(), simd_length(u + v) > 1e-12 else { return }
        func isIn(_ set: Set<CurveSelection.Item>) -> (Bool, Bool) { (set.contains(.init(i, .incoming)), set.contains(.init(i, .outgoing))) }
        if point.incomingKind == .aligned, point.outgoingKind == .aligned {
            var leader = isIn(grabbed)
            if leader.0 == leader.1 { leader = isIn(fresh) }
            if leader.0 != leader.1 {
                // The pulled handle leads. A handle that just became aligned follows the other one.
                let incomingLeads = isIn(grabbed).0 != isIn(grabbed).1 ? leader.0 : leader.1
                if incomingLeads { points[i].outgoing = p - u * simd_length(b) } else { points[i].incoming = p - v * simd_length(a) }
            } else if leader.0, let along = (v - u).normalized() {
                points[i].incoming = p - along * simd_length(a)
                points[i].outgoing = p + along * simd_length(b)
            }
            return
        }
        // Untouched points keep every bit.
        let still = before.map { $0.position == p && $0.incoming == point.incoming && $0.outgoing == point.outgoing } ?? false
        guard !still else { return }
        if point.incomingKind == .aligned { points[i].incoming = p - v * simd_length(a) }
        else { points[i].outgoing = p - u * simd_length(b) }
    }
}

extension FalloffMode {
    /// The same curves as mesh soft select.
    func weight(distance: Double, radius: Double) -> Double {
        guard distance < radius, radius > 1e-12 else { return 0 }
        let u = max(0, distance / radius), t = 1 - u
        switch self {
        case .smooth: return t * t * (3 - 2 * t)
        case .linear: return t
        case .sphere: return (1 - u * u).squareRoot()
        case .sharp: return t * t
        }
    }
}
