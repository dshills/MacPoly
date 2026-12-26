import Foundation
import simd

/// Something that looks wrong after a step. It only informs: nothing is refused or undone because of it.
public struct StepNote: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        /// It touches nothing, and its neighbor is very close.
        case gap
        /// It ends just above the ground, with nothing in between.
        case floating
        case sunk
        case leak
        case insideOut
        case tiny
        case huge
        /// Two equal shapes in exactly the same place.
        case stacked
        /// A cut that does not reach what it should cut.
        case cutNothing
    }

    public let kind: Kind
    /// The object it is about comes first, then the ones it is measured against.
    public let objects: [ObjectID]
    /// For the agent: the names, the number and a likely fix.
    public let text: String
    /// For the person who watches: the same in a few words.
    public let plain: String

    /// The same fault of the same objects, whatever the number.
    public var key: String { ([kind.rawValue] + objects.map(\.uuidString).sorted()).joined(separator: " ") }
}

/// One visible object as it stands in the scene, with its modifiers applied.
public struct StepPiece: Sendable {
    public let id: ObjectID
    public let name: String
    public let mesh: MeshHandle
    public let world: simd_double4x4
    public let bounds: BoundingBox3d
    /// Whether it is meant to hang free, such as something that physics lets fall.
    public let isFree: Bool
    /// The objects that its Boolean modifiers cut away. They are often hidden.
    public let cutters: [Cutter]

    public struct Cutter: Sendable {
        public let id: ObjectID
        public let name: String
        public let mesh: MeshHandle
        public let world: simd_double4x4
        public init(id: ObjectID, name: String, mesh: MeshHandle, world: simd_double4x4) { (self.id, self.name, self.mesh, self.world) = (id, name, mesh, world) }
    }

    public init(id: ObjectID, name: String, mesh: MeshHandle, world: simd_double4x4, isFree: Bool = false, cutters: [Cutter] = []) {
        (self.id, self.name, self.mesh, self.world, self.isFree, self.cutters) = (id, name, mesh, world, isFree, cutters)
        bounds = mesh.bounds.transformed(by: world)
    }
}

/// Looks at what a step changed. Whatever it cannot decide in time it leaves out, because a note that is often wrong gets ignored.
public struct StepCheck {
    public static let mostFaces = 50_000
    // A single polygon can have many corners. Keep the work bounded for it too.
    public static func canMeasure(_ mesh: MeshHandle) -> Bool {
        mesh.faceCount <= mostFaces && mesh.vertexCount <= 100_000 && mesh.cornerCount <= 200_000
    }
    /// Triangle pairs measured for one pair of objects.
    private static let mostPairs = 20_000

    public private(set) var notes: [StepNote] = []
    /// Names of changed objects that were too big, or that the time did not reach.
    public private(set) var skipped: [String] = []

    private let pieces: [StepPiece]
    private let boxes: [BoundingBox3d]
    private var skins: [Int: Skin] = [:]
    private let deadline: ContinuousClock.Instant

    /// `before` holds the shapes that the changed objects had, to tell a new hole from an old one.
    public init(_ all: [StepPiece], changed: Set<ObjectID>, before: [ObjectID: MeshHandle] = [:], within time: Duration = .milliseconds(8)) {
        pieces = all.filter(\.bounds.isValid)
        boxes = pieces.map(\.bounds)
        deadline = .now + time
        let mine = pieces.indices.filter { changed.contains(pieces[$0].id) }
        for i in mine where !Self.canMeasure(pieces[i].mesh) { skipped.append(pieces[i].name) }
        let small = mine.filter { Self.canMeasure(pieces[$0].mesh) }
        for (n, i) in small.enumerated() {
            guard hasTime else { skipped += small[n...].map { pieces[$0].name }; return }
            checkShape(i, before: before[pieces[i].id])
            checkSize(i)
            checkStacked(i)
            checkCuts(i)
            checkSunk(i)
        }
        checkSupport(small)
    }

    private var hasTime: Bool { .now < deadline }

    private mutating func note(_ kind: StepNote.Kind, _ objects: [ObjectID], _ text: String, _ plain: String) {
        let new = StepNote(kind: kind, objects: objects, text: text, plain: plain)
        if !notes.contains(where: { $0.key == new.key }) { notes.append(new) }
    }

    // MARK: The shape itself

    private mutating func checkShape(_ i: Int, before: MeshHandle?) {
        let piece = pieces[i], mesh = piece.mesh, name = piece.name
        guard mesh.faceCount > 3, before.map({ $0 !== mesh && Self.canMeasure($0) }) ?? true else { return }
        let seams = Seams(mesh)
        // Check each connected component. A positive volume can hide an inverted
        // component, while a cavity inside a solid must keep its inward faces.
        let flipped = mesh.insideOutParts
        if !flipped.isEmpty, !holdsOthers(i) {
            let whole = flipped.reduce(0) { $0 + $1.faceIDs.count } == mesh.faceCount
            let summary = whole ? "\(name) is inside out" : "Some faces of \(name) point inward"
            note(.insideOut, [piece.id], "\(summary). Check the surface and use mesh_turn_right_side_out for this object if needed.", summary)
        }
        guard seams.open > 0 else { return }
        let was = before.map(Seams.init)
        // Leaves, cloth and cups are open on purpose. A small hole in an otherwise closed shape is not.
        if was?.open == 0 || (was == nil && seams.open * 10 <= mesh.edgeCount && seams.widestHole(in: mesh) <= 0.15 * mesh.bounds.diagonal) {
            let holes = seams.holes == 1 ? "a hole" : "\(seams.holes) holes"
            note(.leak, [piece.id], "'\(name)' is not closed: it has \(holes) with \(seams.open) open edges\(was == nil ? "" : ", and was closed before this step"). Fill the hole if the shape should be solid.",
                 "\(name) has \(holes)")
        }
    }

    /// A sky or a room looks inward on purpose, around what stands in it.
    private func holdsOthers(_ i: Int) -> Bool {
        boxes.indices.contains { $0 != i && all(boxes[i].min .<= boxes[$0].min) && all(boxes[i].max .>= boxes[$0].max) }
    }

    /// How the faces of a mesh meet.
    struct Seams {
        private(set) var open = 0
        private var openEnds: [(UInt64, UInt64)] = []

        init(_ mesh: MeshHandle) {
            defer { withExtendedLifetime(mesh) {} }
            let edges = mesh.edges, place = Places(edges.lazy.map(\.id), count: edges.count)
            var uses = [UInt8](repeating: 0, count: edges.count)
            for corner in mesh.corners {
                guard let e = place[corner.edgeID] else { continue }
                if uses[e] < 3 { uses[e] += 1 }
            }
            for (e, edge) in edges.enumerated() {
                if uses[e] == 1 {
                    open += 1
                    openEnds.append((edge.v0, edge.v1))
                }
            }
        }

        private var loops: [[UInt64]] {
            var at: [UInt64: Int] = [:], top: [Int] = []
            func root(_ start: Int) -> Int { var i = start; while top[i] != i { i = top[i] }; return i }
            for (a, b) in openEnds {
                for v in [a, b] where at[v] == nil { at[v] = top.count; top.append(top.count) }
                let (x, y) = (root(at[a]!), root(at[b]!))
                top[Swift.max(x, y)] = Swift.min(x, y)
            }
            return Array(Dictionary(grouping: at.keys) { root(at[$0]!) }.values)
        }

        var holes: Int { loops.count }

        func widestHole(in mesh: MeshHandle) -> Double {
            defer { withExtendedLifetime(mesh) {} }
            let vertices = mesh.vertices, place = Places(vertices.lazy.map(\.id), count: vertices.count)
            return loops.map { ids in BoundingBox3d(points: ids.compactMap { place[$0].map { SIMD3(pgVec3d: vertices[$0].position) } }).diagonal }.max() ?? 0
        }
    }

    // MARK: Size and place

    private mutating func checkSize(_ i: Int) {
        let piece = pieces[i], size = boxes[i].diagonal
        if size < 0.0005 {
            note(.tiny, [piece.id], "'\(piece.name)' is only \(Self.length(size)) big. Lengths are in meters, so scale it up if millimeters or centimeters were meant.", "\(piece.name) is only \(Self.length(size)) big")
        }
        let others = boxes.indices.filter { $0 != i }
        guard !others.isEmpty else { return }
        // Grounds and skies are far bigger than what they are for.
        let widest = others.reduce(0) { Swift.max($0, boxes[$1].diagonal) }, isFlat = boxes[i].extents.y < 0.05 * size
        if widest > 0, size > 200 * widest, size / widest < Double(Int.max), !isFlat, !holdsOthers(i) {
            note(.huge, [piece.id], "'\(piece.name)' is \(Self.length(size)) big, \(Int(size / widest)) times as big as anything else here. Lengths are in meters, so check its scale.",
                 "\(piece.name) is \(Self.length(size)) big, far more than the rest")
        }
    }

    private mutating func checkStacked(_ i: Int) {
        let piece = pieces[i], slack = Swift.max(1e-6 * boxes[i].diagonal, 1e-9)
        for j in boxes.indices where j != i && simd_reduce_max(simd_abs(boxes[i].min - boxes[j].min)) <= slack && simd_reduce_max(simd_abs(boxes[i].max - boxes[j].max)) <= slack {
            let other = pieces[j]
            guard piece.mesh.vertexCount == other.mesh.vertexCount, piece.mesh.faceCount == other.mesh.faceCount,
                  piece.mesh.faces.elementsEqual(other.mesh.faces, by: { $0.cornerCount == $1.cornerCount }),
                  piece.mesh.corners.elementsEqual(other.mesh.corners, by: { $0.vertexID == $1.vertexID }) else { continue }
            let same = zip(piece.mesh.vertices, other.mesh.vertices).allSatisfy {
                simd_distance(piece.world.transformPoint(SIMD3(pgVec3d: $0.position)), other.world.transformPoint(SIMD3(pgVec3d: $1.position))) <= 2 * slack
            }
            guard same else { continue }
            note(.stacked, [piece.id, other.id], "'\(piece.name)' and '\(other.name)' are the same shape in exactly the same place. Move one of them, or delete it.", "\(piece.name) and \(other.name) lie exactly on top of each other")
            return
        }
    }

    private mutating func checkCuts(_ i: Int) {
        let piece = pieces[i]
        for cutter in piece.cutters where Self.canMeasure(cutter.mesh) {
            // Where something was cut away, the new surface is the cutter's own.
            guard let gap = distance(skin(i), Skin(cutter.mesh, cutter.world), upTo: .infinity), gap.length > Self.slack(boxes[i].diagonal) else { continue }
            note(.cutNothing, [piece.id, cutter.id], "The cut with '\(cutter.name)' takes nothing away from '\(piece.name)'. They are \(Self.length(gap.length)) apart. Move '\(cutter.name)' by \(Self.vector(-gap.way)) and a little farther so that it reaches into '\(piece.name)'.",
                 "\(cutter.name) cuts nothing out of \(piece.name)")
        }
    }

    /// Something centered on the ground instead of standing on it, next to things that do stand there.
    private mutating func checkSunk(_ i: Int) {
        let box = boxes[i], height = box.extents.y
        guard !pieces[i].isFree, box.min.y < 0, height > 0, box.max.y > 0 else { return }
        let share = -box.min.y / height
        guard share >= 0.45, share <= 0.55, height > 0.1 * Swift.max(box.extents.x, box.extents.z) else { return }
        let standing = boxes.indices.contains { j in
            j != i && (abs(boxes[j].min.y) <= Self.slack(boxes[j].diagonal) || abs(boxes[j].max.y) <= Self.slack(boxes[j].diagonal))
        }
        guard standing else { return }
        note(.sunk, [pieces[i].id], "'\(pieces[i].name)' is sunk halfway into the ground: it reaches \(Self.length(-box.min.y)) below y = 0. Move it up by \(Self.length(-box.min.y)) to stand it on the ground.",
             "\(pieces[i].name) is halfway in the ground")
    }

    // MARK: What holds what

    /// Finds changed objects that hang in the air close to something that should probably hold them.
    private mutating func checkSupport(_ mine: [Int]) {
        guard let lowest = boxes.map(\.min.y).min() else { return }
        let scene = boxes.reduce(BoundingBox3d.empty) { $0.union($1) }
        var held = Set(boxes.indices.filter { boxes[$0].min.y <= Self.slack(boxes[$0].diagonal) || pieces[$0].isFree })
        let nothingStands = held.isEmpty
        // Without anything on the ground, the biggest piece is what the others belong to.
        if nothingStands, let main = boxes.indices.max(by: { boxes[$0].diagonal < boxes[$1].diagonal }) { held = [main] }
        if nothingStands, lowest <= Swift.min(0.08 * scene.diagonal, 0.25),
           let i = mine.first(where: { boxes[$0].min.y <= lowest + 1e-9 }) {
            note(.floating, [pieces[i].id], "Everything hangs \(Self.length(lowest)) above the ground, starting with '\(pieces[i].name)'. Move it down by \(Self.length(lowest)) if it should stand at y = 0.",
                 "Everything hangs \(Self.length(lowest)) above the ground")
        }
        var known = Set<Int>()
        for start in mine where !held.contains(start) && !known.contains(start) {
            guard hasTime else { skipped.append(pieces[start].name); continue }
            guard let group = hanging(from: start, held: &held) else { continue }
            known.formUnion(group)
            checkGap(group, mostly: start)
        }
    }

    /// Everything that hangs together with an object, or nil when something holds it or it could not be decided.
    private mutating func hanging(from start: Int, held: inout Set<Int>) -> Set<Int>? {
        var group: Set = [start], next = [start]
        while let i = next.popLast() {
            for j in boxes.indices where !group.contains(j) {
                let near = Swift.min(Self.slack(boxes[i].diagonal), Self.slack(boxes[j].diagonal))
                guard Self.apart(boxes[i], boxes[j]) <= near else { continue }
                // A piece too big to measure holds whatever reaches into its box.
                let tooBig = !Self.canMeasure(pieces[i].mesh) || !Self.canMeasure(pieces[j].mesh)
                if !tooBig {
                    guard hasTime else { return nil }
                    if let gap = distance(skin(i), skin(j), upTo: near), gap.length > near { continue }
                }
                if held.contains(j) { held.formUnion(group); return nil }
                group.insert(j)
                next.append(j)
            }
        }
        return group
    }

    private mutating func checkGap(_ group: Set<Int>, mostly start: Int) {
        let box = group.reduce(BoundingBox3d.empty) { $0.union(boxes[$1]) }
        let limit = Swift.min(0.08 * box.diagonal, 0.25)
        var best: (gap: Gap, from: Int, to: Int)?
        for i in group.sorted() {
            for j in boxes.indices where !group.contains(j) && Self.canMeasure(pieces[j].mesh) {
                let most = best?.gap.length ?? limit
                guard Self.apart(boxes[i], boxes[j]) <= most else { continue }
                guard hasTime else { return }
                if let gap = distance(skin(i), skin(j), upTo: most), gap.length < most { best = (gap, i, j) }
            }
        }
        let name = pieces[start].name, many = group.count == 1 ? "'\(name)'" : "'\(name)' and \(group.count - 1) more that hang together with it"
        if let best {
            let own = best.from == start || group.count == 1 ? "" : " to '\(pieces[best.from].name)'"
            note(.gap, [pieces[start].id, pieces[best.to].id],
                 "\(many) \(group.count == 1 ? "touches" : "touch") nothing. The closest\(own) is '\(pieces[best.to].name)', \(Self.length(best.gap.length)) away. Move by \(Self.vector(best.gap.way)), or a little more, to join them.",
                 "\(name) hangs \(Self.length(best.gap.length)) away from \(pieces[best.to].name)")
        } else if box.min.y > 0, box.min.y <= limit {
            note(.floating, [pieces[start].id], "\(many) \(group.count == 1 ? "hangs" : "hang") \(Self.length(box.min.y)) above the ground. Move down by \(Self.length(box.min.y)) to stand at y = 0.",
                 "\(name) hangs \(Self.length(box.min.y)) above the ground")
        }
    }

    // MARK: Distances

    /// How close two things have to be to count as touching.
    static func slack(_ size: Double) -> Double { Swift.min(Swift.max(0.003 * size, 0.0002), 0.003) }

    private static func apart(_ a: BoundingBox3d, _ b: BoundingBox3d) -> Double {
        simd_length(simd_max(simd_max(a.min - b.max, b.min - a.max), .zero))
    }

    private mutating func skin(_ i: Int) -> Skin {
        if let known = skins[i] { return known }
        let new = Skin(pieces[i].mesh, pieces[i].world)
        skins[i] = new
        return new
    }

    struct Gap {
        var length: Double
        /// From the first surface to the second.
        var way: SIMD3<Double>
    }

    /// The triangles of an object in the scene.
    struct Skin {
        var triangles: [(SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)] = []
        var boxes: [(low: SIMD3<Double>, high: SIMD3<Double>)] = []
        private(set) var low = SIMD3<Double>(repeating: .infinity), high = SIMD3<Double>(repeating: -.infinity)

        init(_ mesh: MeshHandle, _ world: simd_double4x4) {
            defer { withExtendedLifetime(mesh) {} }
            let vertices = mesh.vertices, corners = mesh.corners, place = Places(vertices.lazy.map(\.id), count: vertices.count)
            let points = vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
            let order = corners.map { place[$0.vertexID] ?? 0 }
            triangles.reserveCapacity(corners.count)
            boxes.reserveCapacity(corners.count)
            for face in mesh.faces where face.cornerCount >= 3 {
                let first = Int(face.cornerStart), a = points[order[first]]
                for k in 1..<Int(face.cornerCount) - 1 {
                    let b = points[order[first + k]], c = points[order[first + k + 1]]
                    let low = simd_min(simd_min(a, b), c), high = simd_max(simd_max(a, b), c)
                    triangles.append((a, b, c))
                    boxes.append((low, high))
                    (self.low, self.high) = (simd_min(self.low, low), simd_max(self.high, high))
                }
            }
        }

        /// Whether a point lies inside, by the faces that a line to one side passes.
        func holds(_ p: SIMD3<Double>) -> Bool {
            guard all(p .>= low), all(p .<= high) else { return false }
            var passed = 0
            for (i, box) in boxes.enumerated() where box.high.x >= p.x && box.low.y <= p.y && box.high.y >= p.y && box.low.z <= p.z && box.high.z >= p.z {
                let (a, b, c) = triangles[i]
                if let hit = StepCheck.pierce(p, p + SIMD3(2 * (high.x - low.x) + 1, 1.37e-7, 2.11e-7), (a, b, c)), hit >= 0 { passed += 1 }
            }
            return passed % 2 == 1
        }
    }

    /// The smallest distance between two surfaces if it is at most `limit`. A length above the limit means that they are farther apart, 0 that they
    /// touch or that one lies inside the other, and nil that there was too much to measure.
    func distance(_ a: Skin, _ b: Skin, upTo limit: Double) -> Gap? {
        guard let first = a.triangles.first, let other = b.triangles.first else { return nil }
        var best = Gap(length: limit, way: .zero), isFound = false
        if limit == .infinity {
            // Any two points give a distance to begin with.
            best = Gap(length: simd_distance(first.0, other.0), way: other.0 - first.0)
            isFound = true
        }
        func near(_ skin: Skin, _ low: SIMD3<Double>, _ high: SIMD3<Double>) -> [Int] {
            let reach = SIMD3(repeating: best.length)
            return skin.boxes.indices.filter { all(skin.boxes[$0].low .<= high + reach) && all(skin.boxes[$0].high .>= low - reach) }.sorted { skin.boxes[$0].low.x < skin.boxes[$1].low.x }
        }
        let ours = near(a, b.low, b.high), theirs = near(b, a.low, a.high)
        let widest = theirs.reduce(0) { Swift.max($0, b.boxes[$1].high.x - b.boxes[$1].low.x) }
        var start = 0, tried = 0
        for i in ours {
            guard hasTime else { return nil }
            let box = a.boxes[i]
            while start < theirs.count, b.boxes[theirs[start]].low.x < box.low.x - best.length - widest { start += 1 }
            for j in theirs[start...] {
                let next = b.boxes[j]
                if next.low.x > box.high.x + best.length { break }
                let between = simd_length(simd_max(simd_max(box.low - next.high, next.low - box.high), .zero))
                guard between <= best.length else { continue }
                tried += 1
                guard tried <= Self.mostPairs else { return nil }
                let way = Self.between(a.triangles[i], b.triangles[j]), length = simd_length(way)
                if length < best.length || (!isFound && length <= best.length) { (best, isFound) = (Gap(length: length, way: way), true) }
                if best.length <= 1e-9 { return Gap(length: 0, way: .zero) }
            }
        }
        if a.holds(other.0) || b.holds(first.0) { return Gap(length: 0, way: .zero) }
        return isFound ? best : Gap(length: .infinity, way: .zero)
    }

    typealias Triangle = (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)

    /// The shortest way from one triangle to another.
    private static func between(_ s: Triangle, _ t: Triangle) -> SIMD3<Double> {
        let a = [s.0, s.1, s.2], b = [t.0, t.1, t.2]
        for k in 0..<3 where crosses(a[k], a[(k + 1) % 3], t) || crosses(b[k], b[(k + 1) % 3], s) { return .zero }
        var best = SIMD3<Double>(repeating: .infinity), shortest = Double.infinity
        func take(_ way: SIMD3<Double>) {
            let length = simd_length_squared(way)
            if length < shortest { (best, shortest) = (way, length) }
        }
        for k in 0..<3 {
            if let foot = foot(of: a[k], on: t) { take(foot - a[k]) }
            if let foot = foot(of: b[k], on: s) { take(b[k] - foot) }
            for m in 0..<3 { take(between(a[k], a[(k + 1) % 3], b[m], b[(m + 1) % 3])) }
        }
        return best
    }

    private static func crosses(_ p: SIMD3<Double>, _ q: SIMD3<Double>, _ t: Triangle) -> Bool { pierce(p, q, t).map { $0 >= 0 && $0 <= 1 } ?? false }

    /// Where the line through p and q meets a triangle: 0 at p, 1 at q.
    static func pierce(_ p: SIMD3<Double>, _ q: SIMD3<Double>, _ t: Triangle) -> Double? {
        let way = q - p, a = t.1 - t.0, b = t.2 - t.0, h = simd_cross(way, b), d = simd_dot(a, h)
        guard abs(d) > 1e-15 * simd_length(way) * simd_length(a) * simd_length(b) else { return nil }
        let s = p - t.0, u = simd_dot(s, h) / d, k = simd_cross(s, a), v = simd_dot(way, k) / d
        return u >= 0 && v >= 0 && u + v <= 1 ? simd_dot(b, k) / d : nil
    }

    /// The point straight below or above p, if it lies on the triangle.
    private static func foot(of p: SIMD3<Double>, on t: Triangle) -> SIMD3<Double>? {
        let a = t.1 - t.0, b = t.2 - t.0, n = simd_cross(a, b), size = simd_length_squared(n)
        guard size > 0 else { return nil }
        let d = p - t.0, u = simd_dot(simd_cross(d, b), n) / size, v = simd_dot(simd_cross(a, d), n) / size
        return u >= 0 && v >= 0 && u + v <= 1 ? p - n * (simd_dot(d, n) / size) : nil
    }

    /// The shortest way between two lines with ends.
    private static func between(_ p: SIMD3<Double>, _ q: SIMD3<Double>, _ r: SIMD3<Double>, _ s: SIMD3<Double>) -> SIMD3<Double> {
        let a = q - p, b = s - r, c = p - r, aa = simd_length_squared(a), bb = simd_length_squared(b), bc = simd_dot(b, c), ab = simd_dot(a, b), ac = simd_dot(a, c)
        func within(_ x: Double) -> Double { Swift.min(Swift.max(x, 0), 1) }
        var x = 0.0, y = 0.0
        if aa <= 1e-24 {
            y = bb > 1e-24 ? within(bc / bb) : 0
        } else if bb <= 1e-24 {
            x = within(-ac / aa)
        } else {
            let d = aa * bb - ab * ab
            x = d > 1e-24 ? within((ab * bc - ac * bb) / d) : 0
            y = (ab * x + bc) / bb
            if y < 0 { (x, y) = (within(-ac / aa), 0) } else if y > 1 { (x, y) = (within((ab - ac) / aa), 1) }
        }
        return (r + b * y) - (p + a * x)
    }

    // MARK: Words

    static func length(_ meters: Double) -> String {
        func number(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...2)).grouping(.never).locale(Locale(identifier: "en_US"))) }
        return meters < 0.01 ? "\(number(meters * 1000)) mm" : meters < 1 ? "\(number(meters * 100)) cm" : meters < 1000 ? "\(number(meters)) m" : "\(number(meters / 1000)) km"
    }

    private static func vector(_ way: SIMD3<Double>) -> String {
        "[" + (0..<3).map { way[$0].formatted(.number.precision(.fractionLength(0...4)).grouping(.never).locale(Locale(identifier: "en_US"))) }.map { $0 == "-0" ? "0" : $0 }.joined(separator: ", ") + "]"
    }
}

/// Finds records by their IDs. Most meshes number them in order, which needs no dictionary.
private struct Places {
    private var dense: [Int32] = [], sparse: [UInt64: Int] = [:]

    init(_ ids: some Sequence<UInt64>, count: Int) {
        let ids = Array(ids)
        if let most = ids.max(), most < UInt64(4 * count + 64) {
            dense = [Int32](repeating: -1, count: Int(most) + 1)
            for (i, id) in ids.enumerated() { dense[Int(id)] = Int32(i) }
        } else {
            sparse = Dictionary(zip(ids, ids.indices), uniquingKeysWith: { a, _ in a })
        }
    }

    subscript(id: UInt64) -> Int? {
        if dense.isEmpty { return sparse[id] }
        guard id < UInt64(dense.count), dense[Int(id)] >= 0 else { return nil }
        return Int(dense[Int(id)])
    }
}

/// What one agent was told already, and what it said is on purpose.
public struct StepNoteBook: Sendable {
    private var told: [String: Set<ObjectID>] = [:]
    /// By kind, the objects that are meant to be this way.
    private var meant: [StepNote.Kind: Set<ObjectID>] = [:]

    public init() {}

    /// The notes that are news. A fault that was repaired and comes back is told again.
    public mutating func news(_ notes: [StepNote], changed: Set<ObjectID>) -> [StepNote] {
        let now = Set(notes.map(\.key))
        told = told.filter { now.contains($0.key) || $0.value.isDisjoint(with: changed) }
        return notes.filter { note in
            guard let subject = note.objects.first, meant[note.kind]?.contains(subject) != true, told[note.key] == nil else { return false }
            told[note.key] = Set(note.objects)
            return true
        }
    }

    /// Without kinds, everything about these objects is on purpose.
    public mutating func isMeant(_ objects: Set<ObjectID>, _ kinds: [StepNote.Kind] = []) {
        for kind in kinds.isEmpty ? StepNote.Kind.allCases : kinds { meant[kind, default: []].formUnion(objects) }
    }
}
