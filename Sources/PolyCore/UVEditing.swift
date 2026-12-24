import Foundation
import PolyGeometry
import simd

/// What an edit works on. Corners decide. Edges are given when they were picked as edges, because two selected points
/// do not always mean the edge between them.
public struct UVSelection: Sendable, Equatable {
    public var corners: Set<UInt64>
    public var edges: Set<UInt64>?
    public var active: UInt64?

    public init(corners: Set<UInt64> = [], edges: Set<UInt64>? = nil, active: UInt64? = nil) {
        self.corners = corners
        self.edges = edges
        self.active = active
    }

    /// Reads whatever is selected on either canvas.
    public init(_ selection: SelectionState, on mesh: MeshHandle) {
        self.init()
        if !selection.selectedCornerIDs.isEmpty {
            corners = selection.selectedCornerIDs
            if selection.selectedFaceIDs.isEmpty, !selection.selectedEdgeIDs.isEmpty { edges = selection.selectedEdgeIDs }
        } else if !selection.selectedFaceIDs.isEmpty {
            corners = Self.corners(of: selection.selectedFaceIDs, on: mesh)
        } else if !selection.selectedEdgeIDs.isEmpty {
            let ends = Set(mesh.edges.filter { selection.selectedEdgeIDs.contains($0.id) }.flatMap { [$0.v0, $0.v1] })
            corners = Set(mesh.corners.filter { ends.contains($0.vertexID) }.map(\.id))
            edges = selection.selectedEdgeIDs
        } else if !selection.selectedVertexIDs.isEmpty {
            corners = Set(mesh.corners.filter { selection.selectedVertexIDs.contains($0.vertexID) }.map(\.id))
        }
        active = selection.activeElementID.flatMap { selection.selectedFaceIDs.contains($0) ? $0 : nil }
    }

    public static func corners(of faces: Set<UInt64>, on mesh: MeshHandle) -> Set<UInt64> {
        let records = mesh.corners
        var ids = Set<UInt64>()
        for face in mesh.faces where faces.contains(face.id) {
            for c in Int(face.cornerStart)..<(Int(face.cornerStart) + Int(face.cornerCount)) { ids.insert(records[c].id) }
        }
        return ids
    }
}

public extension DocumentSnapshot {
    /// The world up direction, as a gradient in the space of an object's mesh.
    func localUp(of object: ObjectID) -> SIMD3<Double> {
        let m = worldMatrix(objectID: object)
        return SIMD3(m.columns.0.y, m.columns.1.y, m.columns.2.y)
    }
}

public enum UVAlignment: String, CaseIterable, Sendable { case left, right, top, bottom, centerU, centerV }
public enum UVAxis: String, CaseIterable, Sendable { case u, v }

public struct UVPackSettings: Sendable, Equatable {
    public enum Rotation: String, CaseIterable, Sendable { case none, quarter, any }
    public var rotation = Rotation.any
    /// The area to fill. Tile 1001 by default.
    public var min = SIMD2<Double>(0, 0)
    public var max = SIMD2<Double>(1, 1)
    public var textureSize: UInt32 = 2048
    public var paddingPixels: UInt32 = 4
    public var keepScale = false
    public var equalize = false
    public var keepStacks = false

    public init() {}

    public mutating func fill(tile: Int) {
        min = SIMD2(Double((tile - 1001) % 10), Double((tile - 1001) / 10))
        max = min + 1
    }
}

/// One change to the edit map of a mesh. The canvas and automation share these.
public enum UVEdit: Sendable {
    /// Scale, then turn in radians, both around the pivot, then move.
    case transform(move: SIMD2<Float>, radians: Float, scale: SIMD2<Float>, pivot: SIMD2<Float>?)
    /// Put corners at exact places. Every corner of the same point follows.
    case place([UInt64: SIMD2<Float>])
    /// Cut the selected faces loose from their neighbors.
    case split
    /// Open the piece along the selected edges.
    case rip
    /// Bring the piece on the other side of the selected outline edges here and join it.
    case stitch
    /// Join the selected outline edges halfway, without moving the rest of the pieces.
    case weld
    case relax(keepBorders: Bool)
    /// The relax brush along a path in UV space, one dab for each place.
    case relaxBrush(path: [SIMD2<Float>], radius: Float, strength: Float, keepBorders: Bool)
    /// Move pinned points and unfold their pieces around them.
    case movePins([UInt64: SIMD2<Float>])
    case straighten(follow: Bool)
    case align(UVAlignment)
    case distribute(UVAxis)
    case turnToLongestEdge
    /// `up` is the world up direction in the space of the mesh.
    case turnUpright(up: SIMD3<Double>)
    case pack(UVPackSettings)
    /// Lay matching pieces on the active one.
    case stack

    public struct Output: Sendable {
        public let mesh: MeshHandle
        /// The corners to select next, when they differ from before.
        public var corners: Set<UInt64>?
        /// Something the artist should know.
        public var note: String?
    }

    public var label: String {
        switch self {
        case .transform, .place: "Move UVs"
        case .split: "Split Off UVs"
        case .rip: "Rip UVs"
        case .stitch: "Stitch UVs"
        case .weld: "Weld UVs"
        case .relax, .relaxBrush: "Relax UVs"
        case .movePins: "Move UV Pins"
        case .straighten(let follow): follow ? "Straighten Connected UVs" : "Straighten UVs"
        case .align: "Align UV Pieces"
        case .distribute: "Distribute UV Pieces"
        case .turnToLongestEdge: "Turn UVs to Longest Edge"
        case .turnUpright: "Turn UVs Upright"
        case .pack: "Pack UV Pieces"
        case .stack: "Stack UV Pieces"
        }
    }

    public func apply(to mesh: MeshHandle, selection: UVSelection, keepGoing: UVContinue? = nil) throws -> Output {
        let layout = try UVLayout(mesh)
        return try apply(to: layout, selection: selection, keepGoing: keepGoing)
    }

    public func apply(to layout: UVLayout, selection: UVSelection, keepGoing: UVContinue? = nil) throws -> Output {
        let mesh = layout.mesh
        let marks = layout.marks(selection.corners)
        func need(_ message: String) throws { guard marks.contains(true) else { throw PolyCoreError.invalidOperation(message) } }
        switch self {
        case .transform(let move, let radians, let scale, let pivot):
            try need("Select UV points, edges, faces or pieces first.")
            guard Swift.min(abs(scale.x), abs(scale.y)) >= 1e-6 else {
                throw PolyCoreError.invalidOperation("A scale of zero would collapse the selection for good. Use a larger scale.")
            }
            guard let center = pivot ?? UVLayout.center(of: layout.points, marks: marks) else { return Output(mesh: mesh) }
            let moved = Self.transform(layout.points, marks: marks, move: move, radians: radians, scale: scale, pivot: center)
            return Output(mesh: try layout.mesh(withPoints: moved))
        case .place(let places):
            var moved = layout.points
            for (p, place) in try layout.pointPlaces(places) { moved[Int(p)] = place }
            return Output(mesh: try layout.mesh(withPoints: moved))
        case .split:
            return try layout.splitFaces(selection)
        case .rip:
            try need("Select the edges to open first.")
            return try layout.rip(selection, marks: marks)
        case .stitch:
            try need("Select edges on the outline of a piece first.")
            return try layout.stitch(selection, marks: marks)
        case .weld:
            try need("Select edges on the outline of a piece first.")
            let sides = layout.outline(selection, marks: marks)
            guard !sides.isEmpty else { throw PolyCoreError.invalidOperation("The selected edges are already joined, or have nothing on their other side.") }
            return Output(mesh: try layout.joining(sides, at: layout.points) { _ in false })
        case .relaxBrush(let path, let radius, let strength, let keepBorders):
            guard !path.isEmpty, path.count <= 10_000, path.allSatisfy({ $0.x.isFinite && $0.y.isFinite }), radius > 0, radius.isFinite, (0...1).contains(strength) else {
                throw PolyCoreError.invalidOperation("Give a brush path of up to 10,000 places, a radius above zero and a strength from 0 to 1.")
            }
            let kept = layout.points.indices.map { layout.isPinned($0) || (keepBorders && layout.isBorder($0)) }
            var moved = layout.points
            for place in path {
                if let keepGoing, !keepGoing() { throw CancellationError() }
                moved = layout.relaxing(moved, at: place, radius: radius, strength: strength, kept: kept)
            }
            return Output(mesh: try layout.mesh(withPoints: moved))
        case .relax(let keepBorders):
            return try layout.relax(marks.contains(true) ? marks : nil, keepBorders: keepBorders, keepGoing: keepGoing)
        case .movePins(let pins):
            return try layout.unfold(movingPins: pins, keepGoing: keepGoing)
        case .straighten(let follow):
            return try layout.straighten(selection, follow: follow, keepGoing: keepGoing)
        case .align(let side):
            try need("Select at least two pieces first.")
            return Output(mesh: try layout.align(marks, side))
        case .distribute(let axis):
            try need("Select at least three pieces first.")
            return Output(mesh: try layout.distribute(marks, axis))
        case .turnToLongestEdge:
            try need("Select the pieces to turn first.")
            return Output(mesh: try layout.turnToLongestEdge(selection, marks: marks))
        case .turnUpright(let up):
            try need("Select the pieces to turn first.")
            return try layout.turnUpright(marks, up: up)
        case .pack(let settings):
            return Output(mesh: try mesh.packingUVs(settings, faces: selection.corners.isEmpty ? [] : layout.faces(owning: marks), keepGoing: keepGoing))
        case .stack:
            try need("Select the pieces to stack first.")
            return try layout.stack(selection, marks: marks, keepGoing: keepGoing)
        }
    }

    public static func transform(_ points: [SIMD2<Float>], marks: [Bool], move: SIMD2<Float>, radians: Float,
                                 scale: SIMD2<Float>, pivot: SIMD2<Float>) -> [SIMD2<Float>] {
        var result = points
        let c = cos(radians), s = sin(radians)
        // A pure move adds only, so whole tiles stay exact.
        let turns = radians != 0 || scale != .one
        for i in points.indices where marks[i] {
            if turns {
                let d = (points[i] - pivot) * scale
                result[i] = pivot + SIMD2(d.x * c - d.y * s, d.x * s + d.y * c) + move
            } else { result[i] = points[i] + move }
        }
        return result
    }
}

public extension MeshHandle {
    /// Packs the pieces that own `faces`, or all pieces. Everything else stays and is avoided.
    func packingUVs(_ settings: UVPackSettings, faces: Set<UInt64> = [], keepGoing: UVContinue? = nil) throws -> MeshHandle {
        guard (1...16384).contains(settings.textureSize) else { throw PolyCoreError.invalidOperation("Choose an image size from 1 to 16384 pixels.") }
        let pixel = 1 / Double(settings.textureSize)
        let rotation = switch settings.rotation { case .none: PG_UV_ROTATE_NONE; case .quarter: PG_UV_ROTATE_QUARTER; case .any: PG_UV_ROTATE_ANY }
        var options = PGUVPackOptions(min: PGVec2d(x: settings.min.x, y: settings.min.y), max: PGVec2d(x: settings.max.x, y: settings.max.y),
                                      gap: Double(settings.paddingPixels) * pixel, pixel: pixel, rotation: rotation, keepScale: settings.keepScale,
                                      equalize: settings.equalize, keepStacks: settings.keepStacks)
        var result: PGMeshRef?
        var list = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&list) }
        let ids = faces.sorted()
        let status = withContinue(keepGoing) { pg_uv_pack(rawRef, ids, ids.count, &options, $0, $1, &result, &list) }
        if status == PG_ERR_CANCELLED { throw CancellationError() }
        guard status == PG_OK, let result else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(list), fallback: "The pieces could not be packed")
        }
        return MeshHandle(takingOwnership: result)
    }

    /// Takes the edit map of a mesh with the same faces in the same order. Pins and other maps stay.
    func copyingUVs(from source: MeshHandle) throws -> MeshHandle {
        let different = PolyCoreError.invalidOperation("The two shapes are built differently, so their UVs cannot be copied. Both need the same faces in the same order.")
        guard faceCount == source.faceCount, cornerCount == source.cornerCount, vertexCount == source.vertexCount else { throw different }
        guard zip(faces, source.faces).allSatisfy({ $0.cornerCount == $1.cornerCount && $0.cornerStart == $1.cornerStart }) else { throw different }
        var there = [UInt64: UInt64](), back = [UInt64: UInt64]()
        for (mine, other) in zip(corners, source.corners) {
            guard there.updateValue(mine.vertexID, forKey: other.vertexID) ?? mine.vertexID == mine.vertexID,
                  back.updateValue(other.vertexID, forKey: mine.vertexID) ?? other.vertexID == other.vertexID else { throw different }
        }
        return try replacingActiveUVs(source.corners.map { SIMD2($0.uv.x, $0.uv.y) })
    }
}

// MARK: - Cutting and joining

extension UVLayout {
    private var cornerUVs: [SIMD2<Float>] { mesh.corners.map { SIMD2($0.uv.x, $0.uv.y) } }

    func faces(owning marks: [Bool]) -> Set<UInt64> {
        var ids = Set<UInt64>()
        for (f, face) in mesh.faces.enumerated() where corners(of: f).contains(where: { marks[Int(cornerPoints[$0])] }) { ids.insert(face.id) }
        return ids
    }

    /// Faces whose corners are all selected, by index.
    private func wholeFaces(_ selection: UVSelection) -> [Int] {
        let records = mesh.corners
        return mesh.faces.indices.filter { f in
            let range = corners(of: f)
            return !range.isEmpty && range.allSatisfy { selection.corners.contains(records[$0].id) }
        }
    }

    /// Selected sides of outline edges that have something on the other side.
    func outline(_ selection: UVSelection, marks: [Bool]) -> [Int] {
        let records = mesh.corners
        return records.indices.filter { c in
            guard joined[c] == 0, twins[c] != .max else { return false }
            if let edges = selection.edges, !edges.contains(records[c].edgeID) { return false }
            return marks[Int(cornerPoints[c])] && marks[Int(cornerPoints[Int(next[c])])]
        }
    }

    func splitFaces(_ selection: UVSelection) throws -> UVEdit.Output {
        let faces = wholeFaces(selection)
        guard !faces.isEmpty else { throw PolyCoreError.invalidOperation("Select the faces to split off first.") }
        var inside = [Bool](repeating: false, count: facePieces.count)
        for f in faces { inside[f] = true }
        var open = [Bool](repeating: false, count: cornerPoints.count)
        var cuts = false
        for f in faces {
            for c in corners(of: f) where joined[c] != 0 && !inside[Int(cornerFaces[Int(twins[c])])] {
                open[c] = true
                open[Int(twins[c])] = true
                cuts = true
            }
        }
        guard cuts else { throw PolyCoreError.invalidOperation("The selected faces are already a piece of their own.") }
        let records = mesh.corners
        return UVEdit.Output(mesh: try separate(open, movers: inside), corners: Set(faces.flatMap { corners(of: $0).map { records[$0].id } }))
    }

    func rip(_ selection: UVSelection, marks: [Bool]) throws -> UVEdit.Output {
        let records = mesh.corners
        var open = [Bool](repeating: false, count: cornerPoints.count)
        // Whole faces are cut out along their outline. Loose points stand for the edges between them.
        var inside = [Bool](repeating: false, count: facePieces.count), covered = [Bool](repeating: false, count: points.count)
        if selection.edges == nil {
            for f in wholeFaces(selection) { inside[f] = true; for c in corners(of: f) { covered[Int(cornerPoints[c])] = true } }
        }
        let onlyFaces = points.indices.allSatisfy { !marks[$0] || covered[$0] }
        for c in records.indices where joined[c] != 0 {
            if let edges = selection.edges { open[c] = edges.contains(records[c].edgeID); continue }
            let here = inside[Int(cornerFaces[c])], there = inside[Int(cornerFaces[Int(twins[c])])]
            open[c] = onlyFaces ? here != there : marks[Int(cornerPoints[c])] && marks[Int(cornerPoints[Int(next[c])])] && !(here && there)
        }
        guard open.contains(true) else { throw PolyCoreError.invalidOperation("The selected edges are already open. Select edges inside a piece.") }
        return UVEdit.Output(mesh: try separate(open))
    }

    /// Moves one side of the open edges away by a hair. Coordinates alone keep pieces apart, so no cut mark is needed
    /// and the other maps are not affected. Pinned corners never move. `movers` are the faces to move, else the largest side stays.
    private func separate(_ open: [Bool], movers: [Bool]? = nil) throws -> MeshHandle {
        // Corners of one point that still hang together across a joined, closed edge stay together.
        var parent = Array(0..<cornerPoints.count)
        func root(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
        for c in cornerPoints.indices where joined[c] != 0 && !open[c] {
            let t = Int(twins[c]), a = root(c), b = root(Int(next[t]))
            if a != b { parent[Swift.max(a, b)] = Swift.min(a, b) }
        }
        var touched = [Bool](repeating: false, count: points.count)
        for c in open.indices where open[c] { touched[Int(cornerPoints[c])] = true; touched[Int(cornerPoints[Int(next[c])])] = true }
        struct Side { var center = SIMD2<Float>.zero, count = 0, pinned = false, moves = false }
        var groups = [Int: Set<Int>](), sides = [Int: Side]()
        let records = mesh.corners, pin = UInt32(PG_CORNER_UV_PINNED.rawValue)
        for f in facePieces.indices {
            let range = corners(of: f)
            guard range.contains(where: { touched[Int(cornerPoints[$0])] }) else { continue }
            var middle = SIMD2<Float>.zero
            for c in range { middle += points[Int(cornerPoints[c])] }
            middle /= Float(range.count)
            for c in range where touched[Int(cornerPoints[c])] {
                groups[Int(cornerPoints[c]), default: []].insert(root(c))
                sides[root(c), default: Side()].center += middle
                sides[root(c)]!.count += 1
                if records[c].flags & pin != 0 { sides[root(c)]!.pinned = true }
                if movers?[f] == true { sides[root(c)]!.moves = true }
            }
        }
        var offsets = [Int: SIMD2<Float>](), hasGroups = false
        // Two places are one point within 0.0001 on both axes, so this is just enough on one of them.
        let gap: Float = 0.00013
        for (p, group) in groups where group.count > 1 {
            hasGroups = true
            var moving = group.filter { !sides[$0]!.pinned }
            if moving.count == group.count {
                let chosen = moving.filter { sides[$0]!.moves }
                if !chosen.isEmpty, chosen.count < group.count { moving = chosen } else {
                    moving.remove(group.max { (sides[$0]!.count, -$0) < (sides[$1]!.count, -$1) }!)
                }
            }
            for side in moving {
                let toward = sides[side]!.center / Float(sides[side]!.count) - points[p], size = Swift.max(abs(toward.x), abs(toward.y))
                offsets[side] = size > 1e-9 ? toward / size * Swift.min(gap, size * 0.5) : .zero
            }
        }
        guard hasGroups else { throw PolyCoreError.invalidOperation("One edge inside a piece cannot open alone. Select at least two edges in a row, or one that reaches the outline.") }
        var uv = cornerUVs
        for c in uv.indices where touched[Int(cornerPoints[c])] { if let offset = offsets[root(c)] { uv[c] = points[Int(cornerPoints[c])] + offset } }
        let result = try mesh.replacingActiveUVs(uv)
        // Pins, and tiny or folded faces, can leave both sides in one place.
        let check = try UVLayout(result), opened = open.indices.filter { open[$0] && check.joined[$0] == 0 }.count
        guard opened > 0, movers == nil || opened == open.count(where: { $0 }) else {
            throw PolyCoreError.invalidOperation(sides.values.contains(where: \.pinned) ? "Pins hold both sides of the cut in place. Unpin some of them first."
                                                 : "These faces are too small on the map to pull apart. Scale the piece up first.")
        }
        return result
    }

    func stitch(_ selection: UVSelection, marks: [Bool]) throws -> UVEdit.Output {
        let sides = outline(selection, marks: marks)
        guard !sides.isEmpty else { throw PolyCoreError.invalidOperation("The selected edges are already joined, or have nothing on their other side.") }
        var uv = cornerUVs
        var home = Array(0..<pieceCount), members = (0..<pieceCount).map { [$0] }, sizes = [Int](repeating: 0, count: pieceCount)
        var pinned = [Bool](repeating: false, count: pieceCount), area = [Float](repeating: 0, count: pieceCount)
        var pieceCorners = [[Int]](repeating: [], count: pieceCount), selected = [Int](repeating: 0, count: pieceCount)
        for f in facePieces.indices {
            let piece = Int(facePieces[f])
            sizes[piece] += 1
            for c in corners(of: f) {
                pieceCorners[piece].append(c)
                if isPinned(Int(cornerPoints[c])) { pinned[piece] = true }
                let a = uv[c], b = uv[Int(next[c])]
                area[piece] += a.x * b.y - b.x * a.y
            }
        }
        for c in sides { selected[Int(facePieces[Int(cornerFaces[c])])] += 1 }
        // Each edge once, from its lower corner.
        let edges = Set(sides.map { Swift.min($0, Int(twins[$0])) }).sorted()
        func piece(_ c: Int) -> Int { home[Int(facePieces[Int(cornerFaces[c])])] }
        var blocked = false
        while true {
            // The pair with the most edges in common moves together best.
            var shared = [SIMD2<Int>: [Int]]()
            for c in edges {
                let a = piece(c), b = piece(Int(twins[c]))
                if a != b { shared[SIMD2(Swift.min(a, b), Swift.max(a, b)), default: []].append(c) }
            }
            guard let (pair, along) = shared.filter({ !(pinned[$0.key.x] && pinned[$0.key.y]) })
                .max(by: { ($0.value.count, -$0.key.x, -$0.key.y) < ($1.value.count, -$1.key.x, -$1.key.y) }) else {
                blocked = !shared.isEmpty
                break
            }
            // Pins stay, then the piece the artist picked, then the larger one.
            func rank(_ p: Int) -> (Int, Int, Int, Int) {
                let other = p == pair.x ? pair.y : pair.x
                return (pinned[p] ? 1 : 0, selected[p] > 0 && selected[other] == 0 ? 1 : 0, sizes[p], -p)
            }
            let still = rank(pair.x) > rank(pair.y) ? pair.x : pair.y, mover = still == pair.x ? pair.y : pair.x
            var from = [SIMD2<Float>](), to = [SIMD2<Float>]()
            for c in along {
                let t = Int(twins[c]), n = Int(next[c]), tn = Int(next[t])
                let (a, b, x, y) = piece(c) == mover ? (c, n, tn, t) : (tn, t, c, n)
                from += [uv[a], uv[b]]
                to += [uv[x], uv[y]]
            }
            let mirror = area[mover] * area[still] < 0
            let place = Self.similarity(from: from, to: to, mirror: mirror)
            for member in members[mover] { for c in pieceCorners[member] { uv[c] = place(uv[c]) } }
            for member in members[mover] { home[member] = still }
            members[still] += members[mover]
            sizes[still] += sizes[mover]
            selected[still] += selected[mover]
            pinned[still] = pinned[still] || pinned[mover]
            members[mover] = []
        }
        // Two pinned pieces that already lie together, as after a cut, need no move.
        func meets(_ c: Int) -> Bool {
            let t = Int(twins[c]), a = uv[c] - uv[Int(next[t])], b = uv[Int(next[c])] - uv[t]
            return Swift.max(abs(a.x), abs(a.y), abs(b.x), abs(b.y)) < 0.0005
        }
        let closed = edges.filter { piece($0) == piece(Int(twins[$0])) || meets($0) }
        if closed.count == edges.count { blocked = false }
        guard !closed.isEmpty else { throw PolyCoreError.invalidOperation("Both pieces are pinned, so neither can move. Unpin one, or use Weld.") }
        var places = points
        for c in uv.indices { places[Int(cornerPoints[c])] = uv[c] }
        // The piece that stayed keeps its outline exactly.
        var keeps = [Bool](repeating: false, count: points.count)
        for c in uv.indices { let own = Int(facePieces[Int(cornerFaces[c])]); if home[own] == own { keeps[Int(cornerPoints[c])] = true } }
        return UVEdit.Output(mesh: try joining(closed, at: places) { keeps[$0] }, note: blocked ? "Pinned pieces stayed where they are." : nil)
    }

    /// Joins both ends of each edge into one place and removes the cut marks on them. A pinned point decides the place,
    /// then a point that `keeps`, then the middle.
    func joining(_ sides: [Int], at places: [SIMD2<Float>], keeps: (Int) -> Bool) throws -> MeshHandle {
        var parent = Array(points.indices)
        func root(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
        for c in sides {
            let t = Int(twins[c])
            for (a, b) in [(c, Int(next[t])), (Int(next[c]), t)] {
                let x = root(Int(cornerPoints[a])), y = root(Int(cornerPoints[b]))
                if x != y { parent[Swift.max(x, y)] = Swift.min(x, y) }
            }
        }
        var groups = [Int: [Int]]()
        for c in sides { for p in [c, Int(next[c]), Int(twins[c]), Int(next[Int(twins[c])])].map({ Int(cornerPoints[$0]) }) { groups[root(p), default: []].append(p) } }
        var moved = places
        for list in groups.values {
            let all = Set(list), pinned = all.filter(isPinned)
            guard Set(pinned.map { places[$0] }).count <= 1 else {
                throw PolyCoreError.invalidOperation("Two pins at different places meet on a selected edge. Unpin one of them first.")
            }
            let deciding = pinned.isEmpty ? all.filter(keeps) : pinned, chosen = (deciding.isEmpty ? all : deciding).sorted()
            let place = chosen.reduce(SIMD2<Float>.zero) { $0 + places[$1] } / Float(chosen.count)
            for p in all { moved[p] = place }
        }
        let seam = UInt32(PG_EDGE_SEAM.rawValue), ids = Set(sides.map { mesh.corners[$0].edgeID })
        let marked = mesh.edges.filter { ids.contains($0.id) && $0.flags & seam != 0 }.map(\.id)
        let open = marked.isEmpty ? mesh : try mesh.setEdgeFlags(edgeIDs: marked, setFlags: 0, clearFlags: seam).get().mesh
        return try open.replacingActiveUVs(coordinates(moved))
    }

    /// Best move, turn and even scale, optionally mirrored.
    private static func similarity(from: [SIMD2<Float>], to: [SIMD2<Float>], mirror: Bool) -> (SIMD2<Float>) -> SIMD2<Float> {
        func flip(_ p: SIMD2<Double>) -> SIMD2<Double> { mirror ? SIMD2(-p.x, p.y) : p }
        let a = from.map { flip(SIMD2<Double>($0)) }, b = to.map { SIMD2<Double>($0) }
        let ca = a.reduce(.zero, +) / Double(a.count), cb = b.reduce(.zero, +) / Double(b.count)
        var c = 0.0, s = 0.0, size = 0.0
        for (p, q) in zip(a, b) {
            let x = p - ca, y = q - cb
            c += simd_dot(x, y)
            s += x.x * y.y - x.y * y.x
            size += simd_length_squared(x)
        }
        let turned = hypot(c, s)
        if size < 1e-18 || turned < 1e-18 { (c, s) = (1, 0) } else { c /= size; s /= size }
        return { point in
            let d = flip(SIMD2<Double>(point)) - ca
            return SIMD2<Float>(cb + SIMD2(d.x * c - d.y * s, d.x * s + d.y * c))
        }
    }
}

// MARK: - Relaxing and unfolding

extension UVLayout {
    func relax(_ marks: [Bool]?, keepBorders: Bool, keepGoing: UVContinue?) throws -> UVEdit.Output {
        let movable = points.indices.map { (marks?[$0] ?? true) && !isPinned($0) && !(keepBorders && isBorder($0)) }
        guard movable.contains(true) else {
            throw PolyCoreError.invalidOperation(keepBorders ? "Every selected point is pinned or on an outline. Select points inside a piece, or let outlines move."
                                                             : "Every selected point is pinned.")
        }
        let solver = try UVSolver(self, movable: movable)
        try solver.step(rounds: 60, inner: 60, keepGoing: keepGoing)
        return UVEdit.Output(mesh: try mesh(withPoints: solver.points(guarded: true)), note: solver.note)
    }

    /// Everything a live drag of pins needs: which points follow, and which hold still.
    public func movableAroundPins(of moved: Set<UInt32>) throws -> [Bool] {
        var pieces = [Bool](repeating: false, count: pieceCount), pointPieces = [UInt32](repeating: 0, count: points.count)
        for f in facePieces.indices { for c in corners(of: f) { pointPieces[Int(cornerPoints[c])] = facePieces[f] } }
        for p in moved {
            guard Int(p) < points.count, isPinned(Int(p)) else { throw PolyCoreError.invalidOperation("Pin the points you want to drag first.") }
            pieces[Int(pointPieces[Int(p)])] = true
        }
        return points.indices.map { pieces[Int(pointPieces[$0])] && !isPinned($0) }
    }

    func unfold(movingPins pins: [UInt64: SIMD2<Float>], keepGoing: UVContinue?) throws -> UVEdit.Output {
        let places = try pointPlaces(pins), order = places.keys.sorted()
        let solver = try UVSolver(self, movable: movableAroundPins(of: Set(order)), scales: true)
        try solver.move(order, to: order.map { places[$0]! })
        try solver.step(rounds: 80, inner: 60, keepGoing: keepGoing)
        return UVEdit.Output(mesh: try mesh(withPoints: solver.points(guarded: false)))
    }

    /// Places by point, from places by corner.
    func pointPlaces(_ pins: [UInt64: SIMD2<Float>]) throws -> [UInt32: SIMD2<Float>] {
        guard !pins.isEmpty else { throw PolyCoreError.invalidOperation("Give at least one point to move.") }
        var places = [UInt32: SIMD2<Float>]()
        var known = Set<UInt64>()
        for (c, record) in mesh.corners.enumerated() {
            guard let place = pins[record.id] else { continue }
            guard places[cornerPoints[c]] == nil || places[cornerPoints[c]] == place else {
                throw PolyCoreError.invalidOperation("Two corners of one point were sent to different places.")
            }
            places[cornerPoints[c]] = place
            known.insert(record.id)
        }
        guard known.count == pins.count else { throw PolyCoreError.invalidOperation("A point is no longer part of this shape.") }
        return places
    }
}

// MARK: - Straightening

extension UVLayout {
    /// Lays selected quads out as an even grid whose columns and rows keep their average size on the shape.
    func straighten(_ selection: UVSelection, follow: Bool, keepGoing: UVContinue?) throws -> UVEdit.Output {
        let seeds = wholeFaces(selection)
        guard !seeds.isEmpty else { throw PolyCoreError.invalidOperation("Select a strip or grid of four-sided faces first.") }
        let faces = mesh.faces, records = mesh.corners
        guard seeds.allSatisfy({ faces[$0].cornerCount == 4 }) else {
            throw PolyCoreError.invalidOperation("Only four-sided faces can be straightened. The selection has faces with \(seeds.map { faces[$0].cornerCount }.first { $0 != 4 } ?? 3) sides.")
        }
        let seam = UInt32(PG_EDGE_SEAM.rawValue)
        let seams = Set(mesh.edges.filter { $0.flags & seam != 0 }.map(\.id))
        var allowed = [Bool](repeating: false, count: faces.count)
        for f in seeds { allowed[f] = true }
        let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) })
        func length(_ c: Int) -> Double { simd_distance(positions[records[c].vertexID]!, positions[records[Int(next[c])].vertexID]!) }

        var uv = cornerUVs
        var placed = [Bool](repeating: false, count: faces.count)
        var done = [UInt32: SIMD2<Float>]() // New place of each point
        var skipped = 0
        let start = selection.active.flatMap { id in seeds.first { faces[$0].id == id } }
        for seed in (start.map { [$0] } ?? []) + seeds where !placed[seed] {
            // Walk from quad to quad. Each cell remembers which corner of its face lies at its lower left.
            var cells = [Int: (cell: SIMD2<Int>, first: Int)](), owner = [SIMD2<Int>: Int](), queue = [seed], wraps = [SIMD2<Int>]()
            cells[seed] = (.zero, faceStarts[seed])
            owner[.zero] = seed
            let steps = [SIMD2(0, -1), SIMD2(1, 0), SIMD2(0, 1), SIMD2(-1, 0)]
            var head = 0
            while head < queue.count {
                let f = queue[head]
                head += 1
                if head & 255 == 0, keepGoing?() == false { throw CancellationError() }
                let (cell, first) = cells[f]!
                for k in 0..<4 {
                    let c = faceStarts[f] + (first - faceStarts[f] + k) % 4
                    guard twins[c] != .max, !seams.contains(records[c].edgeID) else { continue }
                    let t = Int(twins[c]), g = Int(cornerFaces[t])
                    guard faces[g].cornerCount == 4, allowed[g] || (follow && joined[c] != 0), !placed[g] else { continue }
                    // The twin runs along side k + 2 of its own cell, so its lower left corner is k + 2 steps back.
                    let there = cell &+ steps[k], base = faceStarts[g] + ((t - faceStarts[g]) - (k + 2) + 8) % 4
                    if let known = cells[g] {
                        if known.cell == there && known.first == base { continue }
                        // A tube comes back to itself, shifted along one direction. Anything else is not a grid.
                        let shift = there &- known.cell
                        if known.first == base && (shift.x == 0 || shift.y == 0) { wraps.append(shift); continue }
                        if follow && !(allowed[g] && allowed[f]) { continue }
                        throw Self.notAGrid
                    }
                    if owner[there] != nil {
                        if follow && !allowed[g] { skipped += 1; continue }
                        throw Self.notAGrid
                    }
                    cells[g] = (there, base)
                    owner[there] = g
                    queue.append(g)
                }
            }
            // Cut a tube straight across instead of along the ragged edge where the walk met itself.
            for axis in 0..<2 {
                guard let period = wraps.map({ abs($0[axis]) }).filter({ $0 > 0 }).min() else { continue }
                guard wraps.allSatisfy({ $0[axis] % period == 0 }) else { throw Self.notAGrid }
                for f in cells.keys {
                    let value = cells[f]!.cell[axis] + period / 2
                    cells[f]!.cell[axis] = ((value % period) + period) % period
                }
                guard Set(cells.values.map(\.cell)).count == cells.count else { throw Self.notAGrid }
            }
            // Column widths and row heights from the shape.
            var widths = [Int: (Double, Double)](), heights = [Int: (Double, Double)]()
            var oldArea = 0.0, signed = 0.0
            for (f, place) in cells {
                func side(_ k: Int) -> Double { length(faceStarts[f] + (place.first - faceStarts[f] + k) % 4) }
                let w = widths[place.cell.x] ?? (0, 0), h = heights[place.cell.y] ?? (0, 0)
                widths[place.cell.x] = (w.0 + side(0) + side(2), w.1 + 2)
                heights[place.cell.y] = (h.0 + side(1) + side(3), h.1 + 2)
                var area = 0.0
                for c in corners(of: f) { let a = SIMD2<Double>(uv[c]), b = SIMD2<Double>(uv[Int(next[c])]); area += a.x * b.y - b.x * a.y }
                oldArea += abs(area) / 2
                signed += area
            }
            func edges(_ sizes: [Int: (Double, Double)]) -> [Int: Double] {
                let low = sizes.keys.min()!, high = sizes.keys.max()!
                let known = sizes.values.map { $0.0 / $0.1 }, average = Swift.max(known.reduce(0, +) / Double(known.count), 1e-9)
                var at = [low: 0.0]
                for i in low...high { at[i + 1] = at[i]! + Swift.max(sizes[i].map { $0.0 / $0.1 } ?? average, average * 1e-3) }
                return at
            }
            let columns = edges(widths), rows = edges(heights)
            let total = SIMD2(columns.values.max()!, rows.values.max()!)
            var newArea = 0.0
            for place in cells.values {
                newArea += (columns[place.cell.x + 1]! - columns[place.cell.x]!) * (rows[place.cell.y + 1]! - rows[place.cell.y]!)
            }
            let scale = oldArea > 1e-12 ? sqrt(oldArea / newArea) : 1 / Swift.max(total.x, total.y)
            let mirrored = signed > 0
            // V points down, so the grid is turned over for faces seen from outside.
            var fresh = [(corner: Int, place: SIMD2<Double>)]()
            for f in cells.keys.sorted() {
                let place = cells[f]!
                for k in 0..<4 {
                    let c = faceStarts[f] + (place.first - faceStarts[f] + k) % 4
                    let x = columns[place.cell.x + (k == 1 || k == 2 ? 1 : 0)]! * scale, y = rows[place.cell.y + (k >= 2 ? 1 : 0)]! * scale
                    fresh.append((c, SIMD2(x, mirrored ? y : -y)))
                }
            }
            // Of the four upright ways to place it, take the one closest to the present layout.
            let count = Double(fresh.count)
            let middleNew = fresh.reduce(SIMD2<Double>.zero) { $0 + $1.place } / count
            let middleOld = fresh.reduce(SIMD2<Double>.zero) { $0 + SIMD2<Double>(uv[$1.corner]) } / count
            var along = 0.0, across = 0.0
            for item in fresh {
                let a = item.place - middleNew, b = SIMD2<Double>(uv[item.corner]) - middleOld
                along += simd_dot(a, b)
                across += a.x * b.y - a.y * b.x
            }
            let turns = Int((atan2(across, along) / (.pi / 2)).rounded())
            let (c, s) = [(1.0, 0.0), (0.0, 1.0), (-1.0, 0.0), (0.0, -1.0)][((turns % 4) + 4) % 4]
            func land(_ p: SIMD2<Double>) -> SIMD2<Double> { let d = p - middleNew; return middleOld + SIMD2(d.x * c - d.y * s, d.x * s + d.y * c) }
            // Pins hold as well as an even grid allows.
            var hold = SIMD2<Double>.zero, pins = 0.0
            for item in fresh where isPinned(Int(cornerPoints[item.corner])) { hold += SIMD2<Double>(uv[item.corner]) - land(item.place); pins += 1 }
            if pins > 0 { hold /= pins }
            for item in fresh {
                let place = SIMD2<Float>(land(item.place) + hold)
                uv[item.corner] = place
                if done[cornerPoints[item.corner]] == nil { done[cornerPoints[item.corner]] = place }
            }
            for f in cells.keys { placed[f] = true }
        }
        // Neighbors stay attached, and the rest of the piece eases into its new outline.
        var rest = false
        for f in facePieces.indices where !placed[f] {
            for c in corners(of: f) { if let place = done[cornerPoints[c]] { uv[c] = place; rest = true } }
        }
        var result = try mesh.replacingActiveUVs(uv)
        if rest {
            let after = try UVLayout(result)
            var movable = [Bool](repeating: false, count: after.points.count), fixed = movable
            for f in facePieces.indices { for c in corners(of: f) { if placed[f] { fixed[Int(after.cornerPoints[c])] = true } else { movable[Int(after.cornerPoints[c])] = true } } }
            let touched = Set(done.keys)
            var pieces = Set<UInt32>()
            for c in cornerPoints.indices where touched.contains(cornerPoints[c]) { pieces.insert(after.facePieces[Int(cornerFaces[c])]) }
            for c in cornerPoints.indices where !pieces.contains(after.facePieces[Int(cornerFaces[c])]) { movable[Int(after.cornerPoints[c])] = false }
            for p in movable.indices where fixed[p] || after.isPinned(p) { movable[p] = false }
            if movable.contains(true) {
                let solver = try UVSolver(after, movable: movable)
                try solver.step(rounds: 60, inner: 60, keepGoing: keepGoing)
                result = try after.mesh(withPoints: solver.points(guarded: true))
            }
        }
        let chosen = Set(placed.indices.filter { placed[$0] }.flatMap { corners(of: $0).map { records[$0].id } })
        return UVEdit.Output(mesh: result, corners: chosen, note: skipped > 0 ? "Stopped where the faces no longer form a grid." : nil)
    }

    private static var notAGrid: PolyCoreError {
        .invalidOperation("These faces do not form a strip or a grid. Leave out faces around a point where three or five edges meet.")
    }
}

// MARK: - Arranging pieces

extension UVLayout {
    private struct Piece { var points = Set<Int>(), min = SIMD2<Float>(repeating: .infinity), max = SIMD2<Float>(repeating: -.infinity), pinned = false }

    /// The pieces that own a selected point.
    private func pieces(_ marks: [Bool]) -> [Piece] {
        var table = [UInt32: Piece](), wanted = Set<UInt32>()
        for f in facePieces.indices {
            for c in corners(of: f) {
                let p = Int(cornerPoints[c])
                if marks[p] { wanted.insert(facePieces[f]) }
                table[facePieces[f], default: Piece()].points.insert(p)
            }
        }
        return wanted.sorted().map { id in
            var piece = table[id]!
            for p in piece.points { piece.min = simd_min(piece.min, points[p]); piece.max = simd_max(piece.max, points[p]); piece.pinned = piece.pinned || isPinned(p) }
            return piece
        }
    }

    private static let allPinned = PolyCoreError.invalidOperation("The selected pieces are pinned, so they stay where they are. Unpin them first.")

    func align(_ marks: [Bool], _ side: UVAlignment) throws -> MeshHandle {
        let chosen = pieces(marks)
        guard chosen.count >= 2 else { throw PolyCoreError.invalidOperation("Select at least two pieces to line up.") }
        guard chosen.contains(where: { !$0.pinned }) else { throw Self.allPinned }
        let low = chosen.map(\.min).reduce(chosen[0].min, simd_min), high = chosen.map(\.max).reduce(chosen[0].max, simd_max)
        var moved = points
        for piece in chosen where !piece.pinned {
            let shift: SIMD2<Float> = switch side {
            case .left: SIMD2(low.x - piece.min.x, 0)
            case .right: SIMD2(high.x - piece.max.x, 0)
            case .top: SIMD2(0, low.y - piece.min.y)
            case .bottom: SIMD2(0, high.y - piece.max.y)
            case .centerU: SIMD2((low.x + high.x - piece.min.x - piece.max.x) / 2, 0)
            case .centerV: SIMD2(0, (low.y + high.y - piece.min.y - piece.max.y) / 2)
            }
            for p in piece.points { moved[p] += shift }
        }
        return try mesh(withPoints: moved)
    }

    /// Even gaps between pieces. The outer two stay.
    func distribute(_ marks: [Bool], _ axis: UVAxis) throws -> MeshHandle {
        let i = axis == .u ? 0 : 1
        let chosen = pieces(marks).sorted { ($0.min[i] + $0.max[i], $0.min[1 - i]) < ($1.min[i] + $1.max[i], $1.min[1 - i]) }
        guard chosen.count >= 3 else { throw PolyCoreError.invalidOperation("Select at least three pieces to space out.") }
        let inner = chosen.dropFirst().dropLast()
        guard inner.contains(where: { !$0.pinned }) else { throw Self.allPinned }
        var moved = points, from = 0
        // Pinned pieces stay, so the gaps are even between each two that hold still.
        for to in chosen.indices.dropFirst() where to == chosen.count - 1 || chosen[to].pinned {
            let run = chosen[(from + 1)..<to]
            let room = chosen[to].min[i] - chosen[from].max[i] - run.reduce(0) { $0 + $1.max[i] - $1.min[i] }
            let gap = room / Float(run.count + 1)
            var at = chosen[from].max[i] + gap
            for piece in run {
                for p in piece.points { moved[p][i] += at - piece.min[i] }
                at += piece.max[i] - piece.min[i] + gap
            }
            from = to
        }
        return try mesh(withPoints: moved)
    }

    private func turning(_ piece: Piece, by radians: Float, in moved: inout [SIMD2<Float>]) {
        let center = (piece.min + piece.max) / 2, c = cos(radians), s = sin(radians)
        for p in piece.points { let d = points[p] - center; moved[p] = center + SIMD2(d.x * c - d.y * s, d.x * s + d.y * c) }
    }

    func turnToLongestEdge(_ selection: UVSelection, marks: [Bool]) throws -> MeshHandle {
        let chosen = pieces(marks)
        guard chosen.contains(where: { !$0.pinned }) else { throw Self.allPinned }
        var owner = [Int: Int]()
        for (index, piece) in chosen.enumerated() { for p in piece.points { owner[p] = index } }
        var longest = [Int: SIMD2<Float>]()
        for line in lines where line.border {
            guard let index = owner[Int(line.a)] else { continue }
            let d = points[Int(line.b)] - points[Int(line.a)]
            if simd_length_squared(d) > simd_length_squared(longest[index] ?? .zero) { longest[index] = d }
        }
        var moved = points
        for (index, piece) in chosen.enumerated() where !piece.pinned {
            guard let d = longest[index] else { continue }
            let angle = atan2(d.y, d.x), quarter = Float.pi / 2
            let turn = (angle / quarter).rounded() * quarter - angle
            if abs(turn) > 1e-6 { turning(piece, by: turn, in: &moved) }
        }
        return try mesh(withPoints: moved)
    }

    func turnUpright(_ marks: [Bool], up: SIMD3<Double>) throws -> UVEdit.Output {
        guard up.x.isFinite, up.y.isFinite, up.z.isFinite, simd_length(up) > 1e-12 else { throw PolyCoreError.invalidOperation("The up direction is not valid.") }
        let chosen = pieces(marks)
        guard chosen.contains(where: { !$0.pinned }) else { throw Self.allPinned }
        let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) })
        let records = mesh.corners
        var climb = [UInt32: (sum: SIMD2<Double>, most: Double)]()
        for f in facePieces.indices {
            let range = Array(corners(of: f))
            guard range.count >= 3 else { continue }
            let a = SIMD2<Double>(points[Int(cornerPoints[range[0]])]), pa = positions[records[range[0]].vertexID]!
            for k in 1..<(range.count - 1) {
                let b = SIMD2<Double>(points[Int(cornerPoints[range[k]])]) - a, c = SIMD2<Double>(points[Int(cornerPoints[range[k + 1]])]) - a
                let pb = positions[records[range[k]].vertexID]! - pa, pc = positions[records[range[k + 1]].vertexID]! - pa
                let area = b.x * c.y - b.y * c.x, hb = simd_dot(up, pb), hc = simd_dot(up, pc)
                // The direction on the map in which the surface climbs, times the area.
                let old = climb[facePieces[f]] ?? (.zero, 0)
                let sign = area < 0 ? -1.0 : 1.0
                climb[facePieces[f]] = (old.sum + SIMD2(hb * c.y - hc * b.y, hc * b.x - hb * c.x) * sign,
                                        old.most + simd_length(up) * sqrt(simd_length(simd_cross(pb, pc)) * abs(area)))
            }
        }
        var home = [Int: UInt32]()
        for f in facePieces.indices { for c in corners(of: f) { home[Int(cornerPoints[c])] = facePieces[f] } }
        var moved = points, level = 0
        for piece in chosen where !piece.pinned {
            guard let first = piece.points.first, let id = home[first], let g = climb[id], simd_length(g.sum) > 0.02 * g.most else { level += 1; continue }
            // V points down, so up on the image is towards zero.
            let turn = Float(-Double.pi / 2 - atan2(g.sum.y, g.sum.x))
            turning(piece, by: turn, in: &moved)
        }
        guard level < chosen.filter({ !$0.pinned }).count else {
            throw PolyCoreError.invalidOperation("The selected pieces lie level, so none of their directions is up.")
        }
        return UVEdit.Output(mesh: try mesh(withPoints: moved), note: level > 0 ? "\(level) level \(level == 1 ? "piece" : "pieces") stayed as before." : nil)
    }

    func stack(_ selection: UVSelection, marks: [Bool], keepGoing: UVContinue?) throws -> UVEdit.Output {
        let faces = mesh.faces
        let ids = faces.indices.filter { f in corners(of: f).contains { marks[Int(cornerPoints[$0])] } }
        guard Set(ids.map { facePieces[$0] }).count >= 2 else { throw PolyCoreError.invalidOperation("Select at least two pieces to stack.") }
        // The active piece stays, else a pinned one, else the first.
        let active = selection.active.flatMap { id in ids.first { faces[$0].id == id } }
        let target = active ?? ids.first { f in corners(of: f).contains { isPinned(Int(cornerPoints[$0])) } } ?? ids[0]
        var result: PGMeshRef?
        var counts = [Int](repeating: 0, count: 3)
        var list = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&list) }
        let chosen = ids.map { faces[$0].id }
        let status = withContinue(keepGoing) { pg_uv_stack_pieces(mesh.rawRef, faces[target].id, chosen, chosen.count, 0.1, $0, $1, &result, &counts, &list) }
        if status == PG_ERR_CANCELLED { throw CancellationError() }
        guard status == PG_OK, let result else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(list), fallback: "The pieces could not be stacked")
        }
        let stacked = MeshHandle(takingOwnership: result)
        guard counts[0] > 0 else {
            throw PolyCoreError.invalidOperation(counts[2] > 0 && counts[1] == 0 ? "The other pieces are pinned. Unpin them first."
                                                                                : "None of the other pieces has the same faces and proportions.")
        }
        var notes = ["Stacked \(counts[0]) \(counts[0] == 1 ? "piece" : "pieces")."]
        if counts[1] > 0 { notes.append("\(counts[1]) did not match.") }
        if counts[2] > 0 { notes.append("\(counts[2]) pinned stayed.") }
        return UVEdit.Output(mesh: stacked, note: notes.joined(separator: " "))
    }
}
