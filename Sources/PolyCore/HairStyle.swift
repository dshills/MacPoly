import Foundation
import simd

/// A hairstyle from a few settings. The same style can be finished as shaped locks, as cards or as fine strands.
public struct HairStyle: Sendable, Hashable, Codable {
    public enum Cut: String, Sendable, CaseIterable, Codable, Identifiable {
        case short, swept, spiky, curly, bob, long, ponytail, bun, braid
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    /// How the hair is built.
    public enum Finish: String, Sendable, CaseIterable, Codable, Identifiable {
        /// Solid shaped locks, for low meshes.
        case locks
        /// Curved strips with a picture of strands, for detailed game characters.
        case cards
        /// Thousands of fine hairs, for close-ups and pictures. Games do not get these.
        case strands
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    public var cut: Cut
    public var finish: Finish
    /// Shares of what is usual for the cut: 1 is as drawn.
    public var length: Double, volume: Double
    /// Where the hair parts: -1 at the figure's right, 0 in the middle, 1 at its left.
    public var part: Double
    /// 0 is straight and tidy.
    public var curl: Double, mess: Double
    /// Linear color.
    public var color: SIMD3<Double>
    /// How many locks: 1 is as drawn.
    public var density: Double
    public var seed: UInt64
    /// Hair drawn in layers of locks and braids along guides. Without them the cut and its settings decide.
    public var layers: [HairLayer]?
    /// The drawn style that the layers started from.
    public var drawn: LayeredCut?
    /// How braids and long locks of drawn hair swing behind the head. Without it they swing as usual.
    public var swing: HairSwing?
    /// Linear color of the ribbons of drawn hair. Without one they are red, or keep the color their material was given.
    public var ribbonColor: SIMD3<Double>?
    /// See `overEyes`.
    var eyeShare: Double?
    /// See `tones`.
    var ownTones: HairTones?

    public init(_ cut: Cut = .short, finish: Finish = .locks, length: Double = 1, volume: Double = 1, part: Double? = nil, curl: Double? = nil, mess: Double? = nil,
                color: SIMD3<Double> = [0.13, 0.055, 0.03], density: Double = 1, seed: UInt64 = 1) {
        self.cut = cut
        self.finish = finish
        self.length = length
        self.volume = volume
        self.part = part ?? (cut == .swept || cut == .bob || cut == .short ? 0.4 : 0)
        self.curl = curl ?? (cut == .curly ? 0.8 : cut == .long ? 0.25 : 0)
        self.mess = mess ?? (cut == .short || cut == .spiky ? 0.4 : 0.2)
        self.color = color
        self.density = density
        self.seed = seed
    }

    /// Whether the hair can be long enough to lie on clothes.
    var reachesShoulders: Bool {
        if layers != nil { return true }
        return switch cut {
        case .bob, .long, .ponytail, .braid: true
        case .short, .swept, .spiky, .curly, .bun: length > 1.4
        }
    }

    /// What has to change before hair can be made, in words.
    public var problem: String? {
        guard (0.3...3).contains(length) else { return "The length goes from 0.3 to 3, where 1 is usual for the cut." }
        guard (0.3...2.5).contains(volume) else { return "The volume goes from 0.3 to 2.5, where 1 is usual for the cut." }
        guard (-1...1).contains(part) else { return "The part goes from -1 at the right to 1 at the left." }
        guard (0...1).contains(curl), (0...1).contains(mess) else { return "Curl and mess go from 0 to 1." }
        guard (0.3...4).contains(density) else { return "The density goes from 0.3 to 4, where 1 is usual." }
        guard color.isFinite, color.min() >= 0, color.max() <= 1 else { return "Color values go from 0 to 1." }
        if let layers {
            guard finish == .locks else { return "Drawn hair is made of locks. Choose another style for cards or strands." }
            if let problem = swing?.problem { return problem }
            guard (0...1).contains(overEyes) else { return "Over the Eyes goes from 0, where the eyes stay free, to 1, where hair falls as drawn." }
            if let problem = tones.problem { return problem }
            if let ribbonColor, !ribbonColor.isFinite || ribbonColor.min() < 0 || ribbonColor.max() > 1 { return "Color values go from 0 to 1." }
            return Self.problem(of: layers)
        }
        return nil
    }
}

/// The shape of a head in its own measure: 1 is its height from chin to crown, x goes to its left, y up and z to its face.
public struct HairHead: Sendable {
    /// From that measure to the mesh.
    public let place: simd_double4x4
    private let radii: [Double]
    /// How low hair starts around the head, in degrees. Where hair is painted on the forehead, it starts at the edge of the paint.
    private let line: [Double]
    private let paintLine: [Double]
    /// How far down a fringe goes: just above the brows when they are raised, or above the eyes of a head without brows.
    let brow: Double
    /// Where the eyes show.
    let eyes: [HairEye]
    private static let turns = 48, tilts = 25
    private let body: MeshSurfaceIndex
    private let inverse: simd_double4x4
    /// What the figure wears below its head. Long hair lies on it. In the space of the mesh.
    var clothes: [MeshSurfaceIndex] = []
    /// Whether a hat sits on the head. Drawn hair lies flat under it.
    var hasHat = false

    /// `isHead` picks the vertices that follow the head alone, `isPainted` the material slots with the color of hair, `isEye` those of the eyes and `isBrow` those of the brows. `rise` is how far a vertex goes up when the brows do. The axes are those of the mesh.
    public init(_ mesh: MeshHandle, isHead: (UInt64) -> Bool, isPainted: (UInt32) -> Bool = { _ in false }, isEye: (UInt32) -> Bool = { _ in false },
                isBrow: (UInt32) -> Bool = { _ in false }, rise: (UInt64) -> Double = { _ in 0 }, side: SIMD3<Double>, up: SIMD3<Double>, forward: SIMD3<Double>) throws {
        let vertices = mesh.vertices, points = vertices.map { SIMD3<Double>(pgVec3d: $0.position) }, chosen = vertices.map { isHead($0.id) }
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for (point, isIn) in zip(points, chosen) where isIn {
            let own = SIMD3(simd_dot(point, side), simd_dot(point, up), simd_dot(point, forward))
            low = simd_min(low, own)
            high = simd_max(high, own)
        }
        let height = high.y - low.y
        guard height.isFinite, height > 1e-6, high.x - low.x > height * 0.2 else {
            throw PolyCoreError.invalidOperation("No head was found. Hair needs a mesh whose head follows a bone named Head.")
        }
        // The widest part of the head counts, not the nose or an ear.
        var middle = SIMD2<Double>.zero, count = 0.0
        for (point, isIn) in zip(points, chosen) where isIn && simd_dot(point, up) > low.y + height * 0.55 {
            middle += [simd_dot(point, side), simd_dot(point, forward)]
            count += 1
        }
        middle /= max(count, 1)
        let center = side * middle.x + up * (low.y + height * 0.55) + forward * middle.y
        place = simd_double4x4(SIMD4(side * height, 0), SIMD4(up * height, 0), SIMD4(forward * height, 0), SIMD4(center, 1))
        inverse = place.inverse

        let all = mesh.corners
        var numbers = [UInt64: UInt32](), own = [SIMD3<Double>](), counts = [UInt32](), corners = [UInt32](), painted = [Bool](), seeing = [Bool](), sight = Set<UInt32>(), eyes = -Double.infinity, brows = -Double.infinity
        for (i, vertex) in vertices.enumerated() where chosen[i] { numbers[vertex.id] = UInt32(own.count); own.append(points[i]) }
        for face in mesh.faces {
            let ids = all[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map(\.vertexID)
            let mine = ids.compactMap { numbers[$0] }
            guard mine.count == ids.count else { continue }
            counts.append(UInt32(mine.count))
            painted.append(isPainted(face.materialSlot))
            seeing.append(isEye(face.materialSlot))
            if isEye(face.materialSlot) { sight.formUnion(mine); for i in mine { eyes = max(eyes, simd_dot(own[Int(i)] - center, up) / height) } }
            if isBrow(face.materialSlot) { for (id, i) in zip(ids, mine) { brows = max(brows, (simd_dot(own[Int(i)] - center, up) + max(0, rise(id))) / height) } }
            corners += mine
        }
        brow = brows.isFinite ? min(max(brows + 0.012, -0.12), 0.22) : eyes.isFinite ? min(max(eyes + 0.015, -0.12), 0.12) : -0.085
        guard !counts.isEmpty else { throw PolyCoreError.invalidOperation("The head has no faces of its own.") }
        // Where faces of the head touch in one point only, each gets points of its own. The surface is only measured.
        let shell = try (try? MeshHandle.buildFromRaw(positions: own, faceCornerCounts: counts, faceVertexIndices: corners).get().mesh)
            ?? MeshHandle.buildFromRaw(positions: corners.map { own[Int($0)] }, faceCornerCounts: counts, faceVertexIndices: Array(0..<UInt32(corners.count))).get().mesh
        let skull = try shell.makeSurfaceIndex().get()
        let marked = Set(zip(shell.faces, painted).filter(\.1).map(\.0.id))
        body = try mesh.makeSurfaceIndex().get()
        let open = Set(zip(shell.faces, seeing).filter(\.1).map(\.0.id))
        let space = place, back = inverse
        self.eyes = HairEye.open(in: sight.sorted().map { back.transformPoint(own[Int($0)]) }) { at in
            skull.raycast(origin: space.transformPoint([at.x, at.y, 3]), direction: -forward).map { open.contains($0.faceID) } ?? false
        }
        var table = [Double](repeating: 0, count: Self.turns * Self.tilts)
        for i in 0..<Self.turns {
            var last = 0.42
            for j in (0..<Self.tilts).reversed() {
                let way = Self.way(Double(i) / Double(Self.turns) * 2 * .pi, (Double(j) / Double(Self.tilts - 1) - 0.5) * .pi)
                let out = place.transformVector(way), start = center + out * 3
                if let hit = skull.raycast(origin: start, direction: -simd_normalize(out)) { last = min(simd_distance(hit.point, center) / height, 0.9) }
                table[j * Self.turns + i] = last
            }
        }
        radii = table

        var edge = (0..<Self.turns).map { HairGrowth.hairline(Double($0) / Double(Self.turns) * 2 * .pi) }
        var under = edge
        for i in 0..<Self.turns where !marked.isEmpty {
            let turn = Double(i) / Double(Self.turns) * 2 * .pi, off = abs(atan2(sin(turn), cos(turn))) * 180 / .pi
            func isMarked(_ tilt: Double) -> Bool {
                let out = space.transformVector(Self.way(turn, tilt * .pi / 180))
                return skull.raycast(origin: center + out * 3, direction: -simd_normalize(out)).map { marked.contains($0.faceID) } ?? false
            }
            guard isMarked(edge[i] + 8) else { continue }
            // Down to the edge of the paint, but never over the eyes, and not below the jaw or the nape.
            let lowest = off < 62 ? -8.0 : off < 115 ? -40 : -58
            while edge[i] > lowest, isMarked(edge[i] - 1) { edge[i] -= 1 }
            under[i] = edge[i]
            while under[i] > -72, isMarked(under[i] - 1) { under[i] -= 1 }
        }
        line = edge
        paintLine = under
    }

    func hairline(_ turn: Double) -> Double { Self.along(line, turn) }

    /// Where the painted hair of the head ends, which can be lower than hair grows.
    func paint(_ turn: Double) -> Double { Self.along(paintLine, turn) }

    private static func along(_ line: [Double], _ turn: Double) -> Double {
        let at = turn / (2 * .pi), a = (at - at.rounded(.down)) * Double(Self.turns), i = Int(a) % Self.turns
        return line[i] + (line[(i + 1) % Self.turns] - line[i]) * (a - a.rounded(.down))
    }

    /// A direction from the middle of the head. `turn` starts at the face and goes to the left.
    static func way(_ turn: Double, _ tilt: Double) -> SIMD3<Double> { [sin(turn) * cos(tilt), sin(tilt), cos(turn) * cos(tilt)] }

    /// How far the skin is from the middle in this direction.
    @_spi(Automation) public func radius(_ way: SIMD3<Double>) -> Double {
        let turn = atan2(way.x, way.z) / (2 * .pi), tilt = asin(max(-1, min(1, way.y))) / .pi + 0.5
        let a = (turn < 0 ? turn + 1 : turn) * Double(Self.turns), b = tilt * Double(Self.tilts - 1)
        let i = Int(a) % Self.turns, j = min(Int(b), Self.tilts - 2), u = a - a.rounded(.down), v = b - Double(j)
        func at(_ i: Int, _ j: Int) -> Double { radii[j * Self.turns + i % Self.turns] }
        return (at(i, j) * (1 - u) + at(i + 1, j) * u) * (1 - v) + (at(i, j + 1) * (1 - u) + at(i + 1, j + 1) * u) * v
    }

    /// Moves a point out of the head, and out of the shoulders below it.
    func clear(_ point: SIMD3<Double>, by gap: Double, ofClothes: Bool = true) -> SIMD3<Double> {
        var point = point
        let distance = simd_length(point)
        guard distance > 1e-6 else { return point }
        let way = point / distance
        if point.y > -0.5 {
            let skin = radius(way) + gap
            if distance < skin { point = way * skin }
        } else if let hit = surface(body, near: point), hit.depth < gap { point += hit.out * (gap - hit.depth) }
        if ofClothes, point.y < Self.collar {
            for cloth in clothes { if let hit = surface(cloth, near: point), hit.depth < gap { point += hit.out * (gap - hit.depth) } }
        }
        return point
    }

    /// Above this no clothes but a hat are worn.
    private static let collar = -0.35

    /// How far a point lies above a surface, and which way is out there.
    private func surface(_ index: MeshSurfaceIndex, near point: SIMD3<Double>) -> (depth: Double, out: SIMD3<Double>)? {
        guard let hit = index.nearest(to: place.transformPoint(point)) else { return nil }
        let at = inverse.transformPoint(hit.point), out = simd_normalize(inverse.transformVector(hit.normal))
        return simd_distance(point, at) < 0.35 ? (simd_dot(point - at, out), out) : nil
    }

    /// How far a point below the chin is from the nearest skin or cloth, and the way that leads off it. Inside, the distance is below zero. Beside a hem or the edge of a collar the way leads around the edge, so that hair bends over it.
    func gap(_ point: SIMD3<Double>) -> (depth: Double, out: SIMD3<Double>)? {
        let all = (point.y < -0.5 ? [body] : []) + (point.y < -0.2 ? clothes : []), at = place.transformPoint(point), reach = 0.4 * simd_length(place.transformVector([0, 1, 0]))
        return all.compactMap { index -> (depth: Double, out: SIMD3<Double>)? in
            guard let hit = index.nearest(to: at, maxDistance: reach) else { return nil }
            let way = point - inverse.transformPoint(hit.point), far = simd_length(way), out = simd_normalize(inverse.transformVector(hit.normal)), over = simd_dot(way, out)
            guard far < 0.4 else { return nil }
            guard far > 1e-6 else { return (0, out) }
            // Only a point that the surface itself faces away from is inside. Beside an edge it is not.
            return over < -0.6 * far ? (-far, -way / far) : (far, over > 0.02 || far > 0.02 ? way / far : out)
        }.min { $0.depth < $1.depth }
    }

    /// The skin or cloth that a point below the chin is closest to, or deepest in.
    func ground(_ point: SIMD3<Double>) -> (depth: Double, out: SIMD3<Double>)? {
        guard point.y < Self.collar else { return nil }
        let all = (point.y < -0.5 ? [body] : []) + clothes
        return all.compactMap { surface($0, near: point) }.min { $0.depth < $1.depth }
    }

    /// Which way the skin of the head faces in this direction. A simple head has flat sides, so this is not the direction itself.
    func normal(_ way: SIMD3<Double>) -> SIMD3<Double> {
        let side = simd_normalize(simd_cross(abs(way.y) < 0.95 ? [0, 1, 0] : [1, 0, 0], way)), up = simd_cross(way, side)
        func skin(_ v: SIMD3<Double>) -> SIMD3<Double> { let v = simd_normalize(v); return v * radius(v) }
        let out = simd_cross(skin(way + side * 0.15) - skin(way - side * 0.15), skin(way + up * 0.15) - skin(way - up * 0.15))
        guard simd_length(out) > 1e-9 else { return way }
        return simd_dot(out, way) < 0 ? -simd_normalize(out) : simd_normalize(out)
    }
}

private extension simd_double4x4 {
    func transformVector(_ v: SIMD3<Double>) -> SIMD3<Double> { (self * SIMD4(v, 0)).xyz }
}

private extension SIMD4<Double> { var xyz: SIMD3<Double> { [x, y, z] } }
