import Foundation
import simd

/// A brush for the colors that a mesh carries itself, without an image or a UV map.
public struct ColorBrush: Sendable, Hashable {
    public enum Mode: String, CaseIterable, Sendable, Identifiable {
        case paint, erase, smooth
        public var id: String { rawValue }
    }

    /// World meters.
    public var radius: Double
    /// What one stroke puts down at most. Passing again within a stroke does not add more.
    public var strength: Double
    /// The share of the radius that is painted at full strength. The rest fades out.
    public var hardness: Double
    /// Linear RGB.
    public var color: SIMD3<Double>
    public var mode: Mode
    /// Gives each face one flat color in place of a soft change between points.
    public var wholeFaces: Bool
    /// Paints the other side too, across the X axis of the object.
    public var mirrored: Bool
    /// Where no point lies under a soft brush, it takes the nearest one of the face that is pointed at.
    public var findsPoints = false
    /// The palette color that is painted with. It only ties the paint to the palette; `color` is what gets painted.
    public var paletteSlot: Int?

    public init(radius: Double = 0.1, strength: Double = 1, hardness: Double = 0.5, color: SIMD3<Double> = .init(0.8, 0.2, 0.15),
                mode: Mode = .paint, wholeFaces: Bool = false, mirrored: Bool = false, paletteSlot: Int? = nil) {
        self.radius = radius
        self.strength = strength
        self.hardness = hardness
        self.color = color
        self.mode = mode
        self.wholeFaces = wholeFaces
        self.mirrored = mirrored
        self.paletteSlot = paletteSlot
    }

    /// White leaves the material as it is, so erasing means white, or the color that lay under the paint.
    var ink: SIMD4<Float> { mode == .erase ? .one : SIMD4(Float(color.x), Float(color.y), Float(color.z), 1) }

    var key: SIMD4<Float> { mode == .paint ? paletteSlot.map(PaletteKeys.key) ?? PaletteKeys.outside : PaletteKeys.outside }

    func share(at distance: Double) -> Float {
        let u = distance / radius, edge = min(1, max(0, hardness))
        guard u < 1 else { return 0 }
        let t = u <= edge ? 0 : (u - edge) / (1 - edge)
        return Float(min(1, max(0, strength)) * (1 - t * t * (3 - 2 * t)))
    }

    public func validate() throws {
        guard radius.isFinite, radius > 0, strength.isFinite, (0...1).contains(strength), hardness.isFinite, (0...1).contains(hardness),
              color.isFinite, color.min() >= 0, color.max() <= 1 else {
            throw PolyCoreError.invalidOperation("A brush needs a radius above 0, and a strength, hardness and color from 0 to 1.")
        }
    }
}

/// Painting the colors of one mesh by dragging. It prepares the mesh once, then every move touches only what lies under
/// the brush. The document changes once, when the finished stroke is committed.
public final class ColorStroke {
    public static let layerName = "Color"

    public private(set) var mesh: MeshHandle
    /// Linear RGBA of every corner, as painted so far.
    public private(set) var colors: [SIMD4<Float>]
    /// Ties the colors to the palette. Nil until palette paint is there.
    public private(set) var keys: [SIMD4<Float>]?
    /// World place of every corner, posed when a pose was given.
    public let cornerPositions: [SIMD3<Double>]
    /// Triangles between corners, for showing the colors.
    public let triangles: [SIMD3<Int32>]
    /// World normal of the face of every corner.
    public let cornerNormals: [SIMD3<Float>]
    public let size: Double

    private let graph: WeightGraph
    private let nodes: PointGrid
    private let centers: PointGrid
    /// The largest distance from the center of a face to one of its corners.
    private let faceReach: Double
    private let cornerNode: [Int32]
    private let cornerFace: [Int32]
    private let nodeStarts: [Int32], nodeCorners: [Int32]
    private let faceStarts: [Int32]
    private let allowed: [Bool]?
    private let ground: [SIMD4<Float>]?
    private let groundKeys: [SIMD4<Float>]?
    private let mirror: simd_double4x4
    private let mirrorNormal: simd_double3x3
    /// Colors when the stroke began, and how much of the brush each corner has taken since.
    private var before: [SIMD4<Float>]
    private var keysBefore: [SIMD4<Float>]?
    private var covered: [Int32: Float] = [:]
    private let lineWeight: Bool
    private var last: SIMD3<Double>?
    private var lastNormal: SIMD3<Double>?
    public private(set) var hasChanges = false

    /// `posed` holds the deformed positions in object space, in mesh order. `faces` keeps the paint on those faces.
    /// `lineWeight` paints how heavy ink lines are, as shades of gray, in place of colors.
    public init(mesh: MeshHandle, world: simd_double4x4, posed: [SIMD3<Double>]? = nil, faces only: Set<UInt64>? = nil, lineWeight: Bool = false) throws {
        guard mesh.vertexCount <= WeightGraph.maximumVertices else {
            throw PolyCoreError.invalidOperation("Colors can be painted on meshes with up to \(WeightGraph.maximumVertices.formatted()) points.")
        }
        self.mesh = mesh
        graph = try WeightGraph(mesh: mesh, world: world, posed: posed)
        size = graph.size
        let corners = mesh.corners, faces = mesh.faces
        self.lineWeight = lineWeight
        colors = (lineWeight ? mesh.lineWeightLayerID : mesh.activeColorLayerID).flatMap { mesh.cornerColors(layerID: $0) } ?? Array(repeating: .one, count: corners.count)
        before = colors
        ground = lineWeight ? nil : mesh.groundColors
        groundKeys = lineWeight ? nil : mesh.groundLayerID.flatMap { mesh.paletteKeys(layerID: $0) }
        keys = lineWeight ? nil : mesh.activeColorLayerID.flatMap { mesh.paletteKeys(layerID: $0) }
        keysBefore = keys
        let vertexNode = Dictionary(uniqueKeysWithValues: zip(graph.ids, graph.nodeOfVertex))
        let owners = corners.map { vertexNode[$0.vertexID] ?? 0 }
        cornerNode = owners
        let points = graph.positions, places = owners.map { points[Int($0)] }
        cornerPositions = places

        var starts = [Int32](repeating: 0, count: graph.nodeCount + 1), slots = [Int32](repeating: 0, count: corners.count)
        for node in owners { starts[Int(node) + 1] += 1 }
        for i in 1..<starts.count { starts[i] += starts[i - 1] }
        var next = starts
        for (corner, node) in owners.enumerated() { slots[Int(next[Int(node)])] = Int32(corner); next[Int(node)] += 1 }
        nodeStarts = starts
        nodeCorners = slots

        var faceOf = [Int32](repeating: 0, count: corners.count), normals = [SIMD3<Float>](repeating: .zero, count: corners.count)
        var middle = [SIMD3<Double>](), first = [Int32](), tris = [SIMD3<Int32>](), reach = 0.0
        middle.reserveCapacity(faces.count)
        // A mirrored object turns its faces the other way round.
        let turn = world.determinant < 0 ? -1.0 : 1.0
        for (f, face) in faces.enumerated() {
            let start = Int(face.cornerStart), count = Int(face.cornerCount), range = start..<start + count
            first.append(Int32(start))
            let center = range.reduce(SIMD3<Double>.zero) { $0 + places[$1] } / Double(max(1, count))
            var normal = SIMD3<Double>.zero
            for i in range {
                normal += simd_cross(places[i] - center, places[i + 1 == range.upperBound ? start : i + 1] - center)
                reach = max(reach, simd_distance(center, places[i]))
                faceOf[i] = Int32(f)
            }
            let length = simd_length(normal), unit = length > 1e-30 ? SIMD3<Float>(normal * (turn / length)) : .zero
            for i in range { normals[i] = unit }
            middle.append(center)
            if count >= 3 { for k in 1..<count - 1 {
                tris.append(turn > 0 ? [Int32(start), Int32(start + k), Int32(start + k + 1)] : [Int32(start), Int32(start + k + 1), Int32(start + k)])
            } }
        }
        first.append(Int32(corners.count))
        cornerFace = faceOf
        cornerNormals = normals
        faceStarts = first
        triangles = tris
        faceReach = reach
        nodes = PointGrid(graph.positions, cell: max(graph.size / 48, 1e-6))
        centers = PointGrid(middle, cell: max(graph.size / 48, 1e-6))
        allowed = only.map { chosen in faces.map { chosen.contains($0.id) } }
        mirror = world * simd_double4x4(diagonal: [-1, 1, 1, 1]) * world.inverse
        let m = mirror.columns
        mirrorNormal = simd_double3x3([m.0.x, m.0.y, m.0.z], [m.1.x, m.1.y, m.1.z], [m.2.x, m.2.y, m.2.z]).inverse.transpose
    }

    /// Average length of the edges, in world meters. A brush smaller than this can miss every point.
    public var pointSpacing: Double {
        var total = 0.0, count = 0.0
        for node in 0..<graph.nodeCount { for other in graph.adjacent(node) {
            total += simd_distance(graph.positions[node], graph.positions[Int(other)])
            count += 1
        } }
        return count > 0 ? total / count : size
    }

    // MARK: - Strokes

    /// Starts a stroke. What was painted before becomes what the new stroke covers.
    public func begin() {
        before = colors
        keysBefore = keys
        covered = [:]
        last = nil
        lastNormal = nil
        hasChanges = false
    }

    /// The pointer left the surface. The stroke goes on where it comes back, without a line across the gap.
    public func lift() {
        last = nil
        lastNormal = nil
    }

    /// Continues the stroke to a world place and returns the corners that changed. Parts that face away from `normal`
    /// are left alone, so paint does not come through a thin wall.
    @discardableResult
    public func move(to place: SIMD3<Double>, normal: SIMD3<Double>? = nil, brush: ColorBrush) -> [Int] {
        guard place.isFinite, brush.radius.isFinite, brush.radius > 0 else { return [] }
        let from = last ?? place, oldNormal = lastNormal ?? normal
        last = place
        lastNormal = normal
        // Smoothing works step by step, so that one long move does as much as many short ones.
        let steps = brush.mode == .smooth ? min(64, max(1, Int((simd_distance(from, place) / (brush.radius * 0.35)).rounded(.up)))) : 1
        var changed = Set<Int>()
        for i in 1...steps {
            let a = from + (place - from) * (Double(i - 1) / Double(steps)), b = from + (place - from) * (Double(i) / Double(steps))
            let facing = [normal, oldNormal].compactMap { $0 }
            paint(from: brush.mode == .smooth ? b : a, to: b, facing: facing, brush: brush, changed: &changed)
            if brush.mirrored {
                let across = facing.map { simd_normalize(mirrorNormal * $0) }
                paint(from: mirror.transformPoint(brush.mode == .smooth ? b : a), to: mirror.transformPoint(b), facing: across, brush: brush, changed: &changed)
            }
        }
        if !changed.isEmpty { hasChanges = true }
        return Array(changed)
    }

    private func isOpen(_ corner: Int, _ facing: [SIMD3<Double>]) -> Bool {
        if let allowed, !allowed[Int(cornerFace[corner])] { return false }
        let normal = SIMD3<Double>(cornerNormals[corner])
        return facing.isEmpty || facing.contains { simd_dot(normal, $0) > -0.2 }
    }

    private func paint(from a: SIMD3<Double>, to b: SIMD3<Double>, facing: [SIMD3<Double>], brush: ColorBrush, changed: inout Set<Int>) {
        if brush.mode == .smooth { smooth(b, facing, brush, &changed); return }
        let middle = (a + b) / 2, half = simd_distance(a, b) / 2
        var shares = [(corner: Int, share: Float)]()
        if brush.wholeFaces {
            for face in faces(from: a, to: b, radius: brush.radius) {
                let range = Int(faceStarts[face])..<Int(faceStarts[face + 1])
                guard let first = range.first, isOpen(first, facing) else { continue }
                for corner in range { shares.append((corner, Float(min(1, max(0, brush.strength))))) }
            }
        } else {
            nodes.within(brush.radius + half, of: middle) { node, _ in
                let share = brush.share(at: Self.distance(graph.positions[node], a, b))
                guard share > 1e-6 else { return }
                for i in Int(nodeStarts[node])..<Int(nodeStarts[node + 1]) {
                    let corner = Int(nodeCorners[i])
                    if isOpen(corner, facing) { shares.append((corner, share)) }
                }
            }
        }
        if shares.isEmpty, brush.findsPoints, !brush.wholeFaces, let face = faces(from: b, to: b, radius: brush.radius, onlyPointed: true).first {
            let range = Int(faceStarts[face])..<Int(faceStarts[face + 1])
            if let near = range.min(by: { simd_distance_squared(cornerPositions[$0], b) < simd_distance_squared(cornerPositions[$1], b) }) {
                let node = Int(cornerNode[near]), share = Float(min(1, max(0, brush.strength)))
                for i in Int(nodeStarts[node])..<Int(nodeStarts[node + 1]) where isOpen(Int(nodeCorners[i]), facing) { shares.append((Int(nodeCorners[i]), share)) }
            }
        }
        let plain = brush.ink, under = brush.mode == .erase ? ground : nil, plainKey = brush.key, underKeys = brush.mode == .erase ? groundKeys : nil
        if keys == nil, plainKey != PaletteKeys.outside || underKeys != nil {
            keys = Array(repeating: PaletteKeys.outside, count: colors.count)
            keysBefore = keys
        }
        for (corner, share) in shares where share > covered[Int32(corner)] ?? 0 {
            covered[Int32(corner)] = share
            let key = underKeys?[corner] ?? plainKey, ink = under?[corner] ?? plain, value = share == 1 ? ink : before[corner] + (ink - before[corner]) * share
            if value != colors[corner] { colors[corner] = value; changed.insert(corner) }
            if let old = keysBefore?[corner] {
                // Two palette colors can look the same now and differ in another look.
                let value = share == 1 ? key : old + (key - old) * share
                if value != keys![corner] { keys![corner] = value; changed.insert(corner) }
            }
        }
    }

    /// Faces with their middle under the brush, and the one that the pointer is on however large it is.
    private func faces(from a: SIMD3<Double>, to b: SIMD3<Double>, radius: Double, onlyPointed: Bool = false) -> Set<Int> {
        var found = Set<Int>()
        let half = simd_distance(a, b) / 2
        if !onlyPointed { centers.within(radius + half, of: (a + b) / 2) { face, _ in
            if Self.distance(centers.points[face], a, b) <= radius { found.insert(face) }
        } }
        let steps = min(32, max(1, Int((half * 2 / radius).rounded(.up))))
        for i in 0...steps {
            let place = a + (b - a) * (Double(i) / Double(steps))
            var best = -1, distance = Double.infinity
            centers.within(faceReach * 1.001 + radius, of: place) { face, _ in
                let d = surfaceDistance(place, face)
                if d < distance || (d == distance && face < best) { best = face; distance = d }
            }
            if best >= 0, distance <= radius { found.insert(best) }
        }
        return found
    }

    /// The place on this mesh that belongs to a place on its finished surface, which modifiers have moved. Nil when it is farther away than `reach`.
    public func place(near p: SIMD3<Double>, reach: Double) -> SIMD3<Double>? {
        var best: SIMD3<Double>?, distance = reach * reach
        centers.within(faceReach * 1.001 + reach, of: p) { face, _ in
            let start = Int(faceStarts[face]), end = Int(faceStarts[face + 1])
            guard end - start >= 3 else { return }
            for k in start + 1..<end - 1 {
                let q = Self.nearest(p, cornerPositions[start], cornerPositions[k], cornerPositions[k + 1]), d = simd_distance_squared(p, q)
                if d < distance { best = q; distance = d }
            }
        }
        return best
    }

    private func surfaceDistance(_ p: SIMD3<Double>, _ face: Int) -> Double {
        let start = Int(faceStarts[face]), end = Int(faceStarts[face + 1])
        guard end - start >= 3 else { return .infinity }
        var best = Double.infinity
        for k in start + 1..<end - 1 {
            best = min(best, Self.distance(p, cornerPositions[start], cornerPositions[k], cornerPositions[k + 1]))
        }
        return best
    }

    private func smooth(_ place: SIMD3<Double>, _ facing: [SIMD3<Double>], _ brush: ColorBrush, _ changed: inout Set<Int>) {
        func mean(_ node: Int, _ values: [SIMD4<Float>]) -> SIMD4<Float> {
            let range = Int(nodeStarts[node])..<Int(nodeStarts[node + 1])
            guard !range.isEmpty else { return .one }
            return range.reduce(SIMD4<Float>.zero) { $0 + values[Int(nodeCorners[$1])] } / Float(range.count)
        }
        var next = [(Int, SIMD4<Float>)](), nextKeys = [(Int, SIMD4<Float>)]()
        nodes.within(brush.radius, of: place) { node, distance in
            let share = brush.share(at: distance), around = graph.adjacent(node)
            guard share > 1e-6, !around.isEmpty else { return }
            func goal(_ values: [SIMD4<Float>]) -> SIMD4<Float> { around.reduce(mean(node, values)) { $0 + mean(Int($1), values) } / Float(around.count + 1) }
            let color = goal(colors), key = keys.map(goal)
            for i in Int(nodeStarts[node])..<Int(nodeStarts[node + 1]) {
                let corner = Int(nodeCorners[i])
                guard isOpen(corner, facing) else { continue }
                next.append((corner, colors[corner] + (color - colors[corner]) * share))
                if let key, let keys { nextKeys.append((corner, keys[corner] + (key - keys[corner]) * share)) }
            }
        }
        for (corner, value) in next where value != colors[corner] { colors[corner] = value; changed.insert(corner) }
        for (corner, value) in nextKeys where value != keys![corner] { keys![corner] = value; changed.insert(corner) }
    }

    /// The mesh with everything painted so far. A mesh without colors gets its first layer. Later strokes go on from it.
    public func finished() throws -> MeshHandle {
        mesh = lineWeight ? try mesh.settingLineWeights(colors.map { min(max($0.x, 0), 1) }) : try mesh.settingActiveColors(colors, keys: keys)
        return mesh
    }

    // MARK: - Distances

    private static func distance(_ p: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let line = b - a, length = simd_length_squared(line)
        let t = length > 0 ? min(1, max(0, simd_dot(p - a, line) / length)) : 0
        return simd_distance(p, a + line * t)
    }

    private static func nearest(_ p: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> SIMD3<Double> {
        let ab = b - a, ac = c - a, normal = simd_cross(ab, ac), area = simd_length_squared(normal)
        if area > 1e-60 {
            let ap = p - a, v = simd_dot(simd_cross(ap, ac), normal) / area, w = simd_dot(simd_cross(ab, ap), normal) / area
            if v >= 0, w >= 0, v + w <= 1 { return a + ab * v + ac * w }
        }
        func onLine(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
            let line = b - a, length = simd_length_squared(line)
            return a + line * (length > 0 ? min(1, max(0, simd_dot(p - a, line) / length)) : 0)
        }
        return [onLine(a, b), onLine(b, c), onLine(c, a)].min { simd_distance_squared($0, p) < simd_distance_squared($1, p) }!
    }

    private static func distance(_ p: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> Double {
        let ab = b - a, ac = c - a, normal = simd_cross(ab, ac), area = simd_length_squared(normal)
        if area > 1e-60 {
            let ap = p - a
            let v = simd_dot(simd_cross(ap, ac), normal) / area, w = simd_dot(simd_cross(ab, ap), normal) / area
            if v >= 0, w >= 0, v + w <= 1 { return abs(simd_dot(ap, normal)) / area.squareRoot() }
        }
        return min(distance(p, a, b), distance(p, b, c), distance(p, c, a))
    }
}

public extension MeshHandle {
    /// Puts colors in the layer that is being edited, or in a new one when the mesh has none.
    internal func settingActiveColors(_ colors: [SIMD4<Float>], keys: [SIMD4<Float>]?) throws -> MeshHandle {
        if let id = activeColorLayerID { return try settingColors(colors, keys: keys, layerID: id) }
        if let id = colorLayers.first?.id { return try settingColors(colors, keys: keys, layerID: id).activatingColorLayer(id) }
        let made = try addingColorLayer(name: ColorStroke.layerName, colors: colors)
        guard let id = made.activeColorLayerID else { return made }
        return try made.settingColors(colors, keys: keys, layerID: id)
    }

    /// Fills all faces, or only some, with one linear color.
    func fillingColor(_ color: SIMD3<Double>, faces only: Set<UInt64>? = nil, paletteSlot: Int? = nil) throws -> MeshHandle {
        guard color.isFinite, color.min() >= 0, color.max() <= 1 else { throw PolyCoreError.invalidOperation("A color needs three numbers from 0 to 1.") }
        var colors = activeColorLayerID.flatMap { cornerColors(layerID: $0) } ?? Array(repeating: .one, count: cornerCount)
        var keys = activeColorLayerID.flatMap { paletteKeys(layerID: $0) }
        if keys == nil, paletteSlot != nil { keys = Array(repeating: PaletteKeys.outside, count: colors.count) }
        let ink = SIMD4<Float>(SIMD3<Float>(color), 1), key = paletteSlot.map(PaletteKeys.key) ?? PaletteKeys.outside
        var found = 0
        for face in faces where only?.contains(face.id) ?? true {
            found += 1
            for i in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) { colors[i] = ink; keys?[i] = key }
        }
        guard found > 0, found == only?.count ?? found else { throw PolyCoreError.invalidOperation("Some of these faces are not on the mesh. Read its faces again.") }
        return try settingActiveColors(colors, keys: keys)
    }
}

/// Changes to colors that tools and scripts ask for in one go.
public enum ColorPainting {
    /// The mesh objects of a scene that take color, each shared mesh once.
    public static func targets(_ ids: [ObjectID], in scene: DocumentSnapshot) throws -> [(object: ObjectID, mesh: MeshHandle)] {
        var seen = Set<MeshID>(), result = [(object: ObjectID, mesh: MeshHandle)]()
        for id in ids {
            guard let object = scene.objects[id], let data = object.kind.meshData, let mesh = scene.meshes[data.meshID] else {
                throw PolyCoreError.invalidOperation("Colors can only be painted on meshes.")
            }
            if let reason = obstacle(id, in: scene) { throw PolyCoreError.invalidOperation(reason) }
            if seen.insert(data.meshID).inserted { result.append((id, mesh)) }
        }
        guard !result.isEmpty else { throw PolyCoreError.invalidOperation("Choose at least one mesh to paint.") }
        return result
    }

    /// Why an object cannot take color now, in words for the person.
    public static func obstacle(_ id: ObjectID, in scene: DocumentSnapshot) -> String? {
        guard let object = scene.objects[id], let data = object.kind.meshData else { return "Select a shape first." }
        if scene.effectiveLocked(objectID: id) { return "‘\(object.name)’ is locked. Unlock it in the scene panel first." }
        if scene.geometrySources[data.meshID] != nil { return "‘\(object.name)’ is still a text or curve. Convert it to a mesh first." }
        if scene.sculpts[data.meshID] != nil { return "‘\(object.name)’ has sculpting detail levels. Apply them first, then paint colors." }
        return nil
    }

    /// One stroke through world places, over every object given.
    public static func stroke(_ ids: [ObjectID], through places: [SIMD3<Double>], brush: ColorBrush, faces: Set<UInt64>? = nil, lineWeight: Bool = false,
                              in scene: DocumentSnapshot, isCancelled: () -> Bool = { false }) throws -> (command: DocumentCommand, corners: Int) {
        try brush.validate()
        guard (1...4096).contains(places.count), places.allSatisfy(\.isFinite) else { throw PolyCoreError.invalidOperation("A stroke needs 1 to 4096 places.") }
        var commands = [DocumentCommand](), corners = 0
        let label = lineWeight ? "Paint Line Weight" : "Paint Colors"
        var painted = [Shape]()
        for shape in lineWeight ? try targets(ids, in: scene).map({ Shape(object: $0.object, meshID: $0.mesh.meshID, mesh: $0.mesh, slots: []) }) : try shapes(ids, in: scene) {
            let stroke = try ColorStroke(mesh: shape.mesh, world: scene.worldMatrix(objectID: shape.object), faces: faces, lineWeight: lineWeight)
            var changed = Set<Int>()
            for place in places {
                if isCancelled() { throw CancellationError() }
                changed.formUnion(stroke.move(to: place, brush: brush))
            }
            guard !changed.isEmpty else { continue }
            corners += changed.count
            painted.append(shape)
            commands.append(.replaceMesh(meshID: shape.meshID, newMesh: try stroke.finished(), label: label))
        }
        guard !commands.isEmpty else {
            throw PolyCoreError.invalidOperation("The stroke changed nothing. Give places on the surface in world meters, use a larger radius, or paint whole faces.")
        }
        return (.batch(commands: try (lineWeight ? [] : whitening(painted, in: scene)) + commands, label: label), corners)
    }

    /// One color for whole meshes, or for some faces of one mesh.
    public static func fill(_ ids: [ObjectID], color: SIMD3<Double>, faces: Set<UInt64>? = nil, paletteSlot: Int? = nil, in scene: DocumentSnapshot) throws -> DocumentCommand {
        let list = try shapes(ids, in: scene)
        guard faces == nil || list.count == 1 else { throw PolyCoreError.invalidOperation("Faces can only be named for one mesh at a time.") }
        return .batch(commands: try whitening(list, in: scene) + list.map { .replaceMesh(meshID: $0.meshID, newMesh: try $0.mesh.fillingColor(color, faces: faces, paletteSlot: paletteSlot), label: "Fill Colors") },
                      label: "Fill Colors")
    }
}
