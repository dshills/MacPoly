import Foundation
import PolyCore
import PolyEvaluation
import simd

// What the smoke, fire and fog controls decide, without interface code, so that the unit tests can check it.

extension SceneVolume.Kind {
    var title: String {
        switch self {
        case .smoke: "Smoke"
        case .fire: "Fire"
        case .fog: "Fog"
        }
    }

    var line: String {
        switch self {
        case .smoke: "Rises from a shape and flows around others"
        case .fire: "Flames that glow and give off smoke"
        case .fog: "Hangs in the air. It needs no bake"
        }
    }

    var symbol: String {
        switch self {
        case .smoke: "smoke.fill"
        case .fire: "flame.fill"
        case .fog: "cloud.fog.fill"
        }
    }
}

/// How finely smoke is worked out.
enum VolumeDetail: CaseIterable {
    case draft, normal, fine, finest

    var title: String {
        switch self {
        case .draft: "Draft"
        case .normal: "Normal"
        case .fine: "Fine"
        case .finest: "Finest"
        }
    }

    var line: String {
        switch self {
        case .draft: "Quick, for finding the motion."
        case .normal: "Right for most scenes."
        case .fine: "Smaller whirls and thinner wisps. Takes much longer than Normal."
        case .finest: "As many cells as this box can have. For the final picture."
        }
    }

    func cells(for size: SIMD3<Double>) -> Int {
        let most = Self.largestCells(for: size)
        return switch self {
        case .draft: min(32, most)
        case .normal: min(64, most)
        case .fine: min(128, most)
        case .finest: most
        }
    }

    /// The most cells the longest side may have before the whole box has too many.
    static func largestCells(for size: SIMD3<Double>) -> Int {
        let probe = GasSettings()
        func fits(_ cells: Int) -> Bool {
            var settings = probe
            settings.cells = cells
            let d = settings.dimensions(for: size)
            return Int(d.x) * Int(d.y) * Int(d.z) <= SceneVolume.maximumCells
        }
        return stride(from: SceneVolume.maximumSide, to: 8, by: -1).first(where: fits) ?? 8
    }
}

extension SceneVolume {
    /// Nil when the cells were typed in.
    var detail: VolumeDetail? {
        guard let cells = simulation?.cells else { return nil }
        return VolumeDetail.allCases.first { $0.cells(for: size) == cells }
    }

    /// The same volume in another box. A box that would get too many cells gets fewer.
    func resized(to new: SIMD3<Double>) -> SceneVolume {
        var next = self
        for axis in 0..<3 { next.size[axis] = min(max(new[axis], Self.sizeRange.lowerBound), Self.sizeRange.upperBound) }
        if let cells = simulation?.cells { next.simulation?.cells = min(cells, VolumeDetail.largestCells(for: next.size)) }
        return next
    }
}

/// The two lists of objects that act on smoke.
enum VolumeSourceList: Equatable {
    case emitters, obstacles

    var other: Self { self == .emitters ? .obstacles : .emitters }

    /// Why an object cannot join. Nil when it can. One that is in the other list moves over.
    func refusal(of id: ObjectID, for volume: SceneVolume, in snapshot: DocumentSnapshot) -> String? {
        guard let object = snapshot.objects[id] else { return "That object is gone." }
        guard object.kind.meshData != nil else {
            return "‘\(object.name)’ has no surface. Pick a mesh object."
        }
        let ids = ids(in: volume)
        if ids.contains(id) { return "‘\(object.name)’ is in the list already." }
        if ids.count >= SceneVolume.maximumSources {
            return "The list is full. A volume takes at most \(SceneVolume.maximumSources) \(self == .emitters ? "emitters" : "obstacles")."
        }
        return nil
    }

    func ids(in volume: SceneVolume) -> [ObjectID] {
        self == .emitters ? volume.simulation?.emitters.map(\.objectID) ?? [] : volume.simulation?.obstacles.map(\.objectID) ?? []
    }

    func adding(_ id: ObjectID, to volume: SceneVolume) -> SceneVolume {
        var next = other.removing(id, from: volume)
        if self == .emitters { next.simulation?.emitters.append(GasEmitter(objectID: id, for: volume.kind)) }
        else { next.simulation?.obstacles.append(GasObstacle(objectID: id)) }
        return next
    }

    func removing(_ id: ObjectID, from volume: SceneVolume) -> SceneVolume {
        var next = volume
        if self == .emitters { next.simulation?.emitters.removeAll { $0.objectID == id } }
        else { next.simulation?.obstacles.removeAll { $0.objectID == id } }
        return next
    }

    /// Meshes that can still join, in the order of the scene list.
    func choices(for volume: SceneVolume, in snapshot: DocumentSnapshot) -> [SceneObject] {
        snapshot.objectOrder.compactMap { refusal(of: $0, for: volume, in: snapshot) == nil ? snapshot.objects[$0] : nil }
    }
}

/// How the bake of one volume is doing, in the words that physics uses.
enum VolumeBakeState: Equatable {
    case neverBaked, current, outOfDate
    case running(Double)
    case failed(PhysicsFailure)

    var title: String {
        switch self {
        case .neverBaked: "Ready to bake"
        case .current: "Up to date"
        case .outOfDate: "Out of date"
        case .running: "Baking…"
        case .failed: "The bake could not finish"
        }
    }

    func detail(_ kind: SceneVolume.Kind) -> String {
        let name = kind.title.lowercased()
        return switch self {
        case .neverBaked: "Works out how the \(name) moves, then plays it."
        case .current: "The \(name) matches its settings."
        case .outOfDate: "Something changed after the bake. The old \(name) still plays."
        case .running: "You can keep working. The look can change while it bakes."
        case .failed(let failure): failure.message
        }
    }

    var symbol: String {
        switch self {
        case .neverBaked: "play.circle"
        case .current: "checkmark.circle.fill"
        case .outOfDate: "exclamationmark.triangle.fill"
        case .running: "gearshape.2"
        case .failed: "xmark.octagon.fill"
        }
    }

    /// The button that starts a bake. Nil when there is no need to.
    var bakeTitle: String? {
        switch self {
        case .neverBaked: "Bake"
        case .outOfDate: "Update"
        case .failed: "Try Again"
        case .current, .running: nil
        }
    }

    var isAlert: Bool {
        switch self {
        case .outOfDate, .failed: true
        default: false
        }
    }
}

extension VolumeRun.Estimate {
    static func bytes(_ count: Int) -> String { count.formatted(.byteCount(style: .memory).locale(Locale(identifier: "en_US"))) }

    var cellText: String { "\(dimensions.x) × \(dimensions.y) × \(dimensions.z) cells, \(frameCount.formatted()) \(frameCount == 1 ? "frame" : "frames")" }

    var sizeText: String {
        surelyFits ? "Takes up to \(Self.bytes(maximumBytes)) in the project, and usually much less."
            : "Could take \(Self.bytes(maximumBytes)), and \(isLimitedByProject ? "the project has room for" : "one bake may take up to") \(Self.bytes(availableBytes)). Most bakes are much smaller. If it does not fit, the bake stops and changes nothing."
    }
}

// MARK: - The box on the canvas

extension GasSettings.Side {
    var axis: Int {
        switch self {
        case .left, .right: 0
        case .bottom, .top: 1
        case .back, .front: 2
        }
    }
    var sign: Double {
        switch self {
        case .left, .bottom, .back: -1
        case .right, .top, .front: 1
        }
    }
    var title: String { rawValue.capitalized }
}

/// Places in the world as points on the canvas, from its upper left corner.
struct VolumeView {
    let viewProjection: simd_double4x4
    let size: SIMD2<Double>

    private func clip(_ point: SIMD3<Double>) -> SIMD4<Double> { viewProjection * SIMD4(point, 1) }
    private func screen(_ p: SIMD4<Double>) -> SIMD2<Double> { SIMD2((p.x / p.w + 1) / 2 * size.x, (1 - p.y / p.w) / 2 * size.y) }

    /// Nil behind the camera.
    func point(_ place: SIMD3<Double>) -> SIMD2<Double>? {
        let p = clip(place)
        return p.w > 1e-6 && p.z >= 0 ? screen(p) : nil
    }

    /// A line of the world with the part behind the camera cut off.
    func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> (SIMD2<Double>, SIMD2<Double>)? {
        var p = clip(a), q = clip(b)
        if p.z < 0, q.z < 0 { return nil }
        if p.z < 0 { p += (q - p) * (p.z / (p.z - q.z)) } else if q.z < 0 { q += (p - q) * (q.z / (q.z - p.z)) }
        guard p.w > 1e-9, q.w > 1e-9 else { return nil }
        return (screen(p), screen(q))
    }

    func ray(_ point: SIMD2<Double>) -> (origin: SIMD3<Double>, direction: SIMD3<Double>)? {
        CameraMath.screenRay(screenPoint: point, inverseViewProjection: viewProjection.inverse, viewportSize: size)
    }
}

/// The box of a volume in the world.
struct VolumeBox: Equatable {
    let world: simd_double4x4
    let size: SIMD3<Double>

    static let handleReach = 12.0
    static let outlineReach = 6.0

    private func place(_ share: SIMD3<Double>) -> SIMD3<Double> { world.transformPoint(share * size / 2) }

    var corners: [SIMD3<Double>] {
        (0..<8).map { place([$0 & 1 == 0 ? -1 : 1, $0 & 2 == 0 ? -1 : 1, $0 & 4 == 0 ? -1 : 1]) }
    }

    /// Twelve lines, each with the two sides that meet there.
    var edges: [(a: SIMD3<Double>, b: SIMD3<Double>, sides: [GasSettings.Side])] {
        (0..<3).flatMap { axis in
            let (u, v) = ((axis + 1) % 3, (axis + 2) % 3)
            return [(-1.0, -1.0), (-1, 1), (1, -1), (1, 1)].map { s, t in
                var a = SIMD3<Double>.zero
                (a[axis], a[u], a[v]) = (-1, s, t)
                var b = a
                b[axis] = 1
                return (place(a), place(b), GasSettings.Side.allCases.filter { ($0.axis == u && $0.sign == s) || ($0.axis == v && $0.sign == t) })
            }
        }
    }

    func handle(_ side: GasSettings.Side) -> SIMD3<Double> {
        var share = SIMD3<Double>.zero
        share[side.axis] = side.sign
        return place(share)
    }

    /// Outwards, as long as one metre of the box is in the world. Zero for a box without a size.
    func outward(_ side: GasSettings.Side) -> SIMD3<Double> {
        let c = world.columns
        let column = [c.0, c.1, c.2][side.axis]
        return SIMD3(column.x, column.y, column.z) * side.sign
    }

    /// True when the camera looks at the outside of a side.
    func faces(_ side: GasSettings.Side, _ view: VolumeView) -> Bool {
        let place = handle(side)
        guard let at = view.point(place), let ray = view.ray(at) else { return false }
        // The outside of a mirrored or slanted side is where the box is not.
        let others = [outward(side == .left || side == .right ? .top : .right), outward(side.axis == 2 ? .top : .front)]
        let normal = simd_cross(others[0], others[1])
        return simd_dot(normal, ray.direction) * simd_dot(normal, outward(side)) < 0
    }

    /// The handle under a point. Of two that overlap, the one that faces the camera wins.
    func handle(at point: SIMD2<Double>, _ view: VolumeView) -> GasSettings.Side? {
        GasSettings.Side.allCases.compactMap { side -> (side: GasSettings.Side, away: Double)? in
            guard simd_length(outward(side)) > 0, let at = view.point(handle(side)) else { return nil }
            let away = simd_distance(at, point)
            return away <= Self.handleReach ? (side, faces(side, view) ? away : away + Self.handleReach) : nil
        }.min { $0.away < $1.away }?.side
    }

    /// True on a dot that is well away from the arrows' middle. There the dot comes before an arrow that crosses it. On a small box the
    /// dots lie close together around the middle, and the arrows need the room.
    func isOnClearHandle(_ point: SIMD2<Double>, _ view: VolumeView) -> Bool {
        guard let side = handle(at: point, view), let at = view.point(handle(side)), let middle = view.point(place(.zero)) else { return false }
        return simd_distance(at, point) <= 8 && simd_distance(at, middle) >= 40
    }

    /// How far a point is from the nearest line of the box, in points.
    func distance(to point: SIMD2<Double>, _ view: VolumeView) -> Double {
        edges.compactMap { edge in
            guard let (a, b) = view.line(edge.a, edge.b) else { return nil }
            let along = b - a, length = simd_length_squared(along)
            let t = length > 0 ? min(max(simd_dot(point - a, along) / length, 0), 1) : 0
            return simd_distance(point, a + along * t)
        }.min() ?? .infinity
    }
}

/// One drag of a side. It measures from where the pointer went down, so that nothing jumps.
struct VolumeBoxDrag {
    let side: GasSettings.Side
    let box: VolumeBox
    private let start: Double
    private let pressed: SIMD2<Double>
    /// Metres of the box for each point up, while the side is seen end on and a line along it has no direction on screen.
    private let endOn: Double?

    init?(_ side: GasSettings.Side, of box: VolumeBox, at point: SIMD2<Double>, _ view: VolumeView) {
        let outward = box.outward(side)
        guard simd_length_squared(outward) > 1e-18, outward.isFinite, let ray = view.ray(point) else { return nil }
        self.side = side
        self.box = box
        pressed = point
        let place = box.handle(side)
        if abs(simd_dot(simd_normalize(outward), ray.direction)) > 0.97 {
            let up = simd_normalize(SIMD3(view.viewProjection.transpose.columns.1.x, view.viewProjection.transpose.columns.1.y,
                                          view.viewProjection.transpose.columns.1.z))
            guard let a = view.point(place), let b = view.point(place + up), simd_distance(a, b) > 1e-9 else { return nil }
            endOn = 1 / simd_distance(a, b) / simd_length(outward)
            start = 0
        } else {
            endOn = nil
            guard let along = Self.along(place, outward, ray) else { return nil }
            start = along
        }
    }

    /// Where on a line a ray passes closest, in lengths of the line's direction.
    private static func along(_ place: SIMD3<Double>, _ line: SIMD3<Double>, _ ray: (origin: SIMD3<Double>, direction: SIMD3<Double>)) -> Double? {
        let d = simd_normalize(ray.direction), w = place - ray.origin
        let a = simd_dot(line, line), b = simd_dot(line, d), scale = a - b * b
        guard scale > a * 1e-4 else { return nil }
        let t = (b * simd_dot(d, w) - simd_dot(line, w)) / scale
        // A ray that turns away meets the line behind the camera.
        guard t.isFinite, simd_dot(w + line * t, d) > 0 else { return nil }
        return t
    }

    /// The side's new length. Nil when the pointer is somewhere that gives none.
    func length(at point: SIMD2<Double>, _ view: VolumeView, bothSides: Bool, rounded: Bool) -> Double? {
        let moved: Double
        if let endOn { moved = (pressed.y - point.y) * endOn } else {
            guard let ray = view.ray(point), let now = Self.along(box.handle(side), box.outward(side), ray) else { return nil }
            moved = now - start
        }
        let length = box.size[side.axis] + moved * (bothSides ? 2 : 1)
        let range = SceneVolume.sizeRange
        return min(max(rounded ? (length * 10).rounded() / 10 : length, range.lowerBound), range.upperBound)
    }
}

enum VolumeResize {
    /// Something else decides where the object or what hangs on it is, so the middle has to stay.
    static func keepsMiddle(_ id: ObjectID, in snapshot: DocumentSnapshot) -> Bool {
        guard let object = snapshot.objects[id] else { return true }
        return !object.constraints.isEmpty || snapshot.hasTransformAnimationTracks(for: id) || snapshot.objects.values.contains {
            $0.parentID == id && (snapshot.effectiveLocked(objectID: $0.id) || snapshot.hasTransformAnimationTracks(for: $0.id))
        }
    }

    /// Gives one axis a new length. `side` moves and the one across from it stays, or both move when `side` is nil.
    /// What hangs on the box keeps its place in the world.
    static func command(_ id: ObjectID, axis: Int, to length: Double, moving side: GasSettings.Side?, in snapshot: DocumentSnapshot) -> DocumentCommand? {
        guard let object = snapshot.objects[id], let volume = object.volume else { return nil }
        var size = volume.size
        size[axis] = length
        let next = volume.resized(to: size)
        guard next != volume else { return nil }
        let label = "Resize \(volume.kind.title)"
        var commands = [DocumentCommand.setVolume(objectID: id, next)]
        if let side, !keepsMiddle(id, in: snapshot) {
            var shift = SIMD3<Double>.zero
            shift[axis] = side.sign * (next.size[axis] - volume.size[axis]) / 2
            var moved = [id: object.transform]
            moved[id]!.translation += object.transform.rotation.rotate(object.transform.scale * shift)
            for child in snapshot.objects.values where child.parentID == id {
                moved[child.id] = child.transform
                moved[child.id]!.translation -= shift
            }
            commands.append(.transformObjects(transforms: moved, label: label))
        }
        return .batch(commands: commands, label: label)
    }
}

// MARK: - Adding

/// A new volume that looks right with one bake: it has something to rise from, and room to rise.
struct VolumeAddition {
    let command: DocumentCommand
    let id: ObjectID
    /// What the artist should read next.
    let message: String

    /// Larger things, and the ground, would fill the whole box with smoke.
    private static func canEmit(_ bounds: BoundingBox3d) -> Bool {
        guard bounds.isValid else { return false }
        let e = bounds.extents
        return simd_reduce_max(e) <= 20 && !isGround(bounds)
    }
    private static func isGround(_ bounds: BoundingBox3d) -> Bool {
        let e = bounds.extents
        return max(e.x, e.z) > 4 && e.y < 0.02 * max(e.x, e.z)
    }

    /// `bounds` holds every visible mesh of the scene.
    init(_ kind: SceneVolume.Kind, selected: [ObjectID], bounds: [ObjectID: BoundingBox3d], in snapshot: DocumentSnapshot, name: (String) -> String) {
        let id = ObjectID(), title = kind.title, collection = snapshot.rootCollectionID
        func object(_ volume: SceneVolume, at place: SIMD3<Double>) -> SceneObject {
            SceneObject(id: id, name: name(title), collectionID: collection, transform: Transform(translation: place), kind: .empty, volume: volume)
        }
        func finish(_ commands: [DocumentCommand]) -> DocumentCommand {
            .batch(commands: commands + [.selectObjects(ids: [id])], label: "Add \(title)")
        }
        self.id = id
        let most = SceneVolume.sizeRange.upperBound

        if kind == .fog {
            let all = bounds.values.filter(\.isValid).reduce(BoundingBox3d.empty) { $0.union($1) }
            let e = all.extents
            let size = simd_min(SIMD3(max(10, e.x * 1.3), max(3, e.y * 1.3), max(10, e.z * 1.3)), SIMD3(repeating: most))
            var volume = SceneVolume(kind: .fog, size: size)
            // A wide box should not hide the far side of the scene.
            volume.look.density = min(volume.look.density, 1.5 / simd_reduce_max(size))
            let floor = all.isValid ? all.min.y : 0
            command = finish([.addObject(object: object(volume, at: [all.center.x, floor + size.y / 2, all.center.z]), mesh: nil)])
            message = "Fog fills the scene. Drag the dots on its sides to change where it hangs."
            return
        }

        let emitters = selected.filter { id in snapshot.objects[id]?.kind.meshData != nil && bounds[id].map(Self.canEmit) == true }
            .prefix(SceneVolume.maximumSources)
        let around = emitters.compactMap { bounds[$0] }.reduce(BoundingBox3d.empty) { $0.union($1) }
        if !emitters.isEmpty, simd_reduce_max(around.extents) <= 20 {
            let e = around.extents, wide = max(e.x, e.z, 0.4), side = max(0.4 * wide, 0.3), below = 0.05 * max(e.y, wide)
            let size = SIMD3(e.x + 2 * side, e.y + below + max(1.8 * wide, 0.8 * e.y), e.z + 2 * side)
            var volume = SceneVolume(kind: kind, size: size)
            volume.simulation?.emitters = emitters.map { GasEmitter(objectID: $0, for: kind) }
            command = finish([.addObject(object: object(volume.resized(to: size), at: [around.center.x, around.min.y - below + size.y / 2, around.center.z]),
                                         mesh: nil)])
            let what = emitters.count == 1 ? "‘\(snapshot.objects[emitters[0]]?.name ?? "")’" : "the \(emitters.count) selected shapes"
            message = "\(title) rises from \(what). Choose Bake on the right to see it."
            return
        }

        // A small source of its own, on the ground beside whatever stands in the middle.
        var volume = SceneVolume(kind: kind)
        let size = volume.size, radius = 0.25
        var place = SIMD3<Double>(0, size.y / 2, 0)
        let solids = bounds.values.filter { $0.isValid && !Self.isGround($0) && simd_reduce_max($0.extents) <= 20 }
        for _ in 0..<32 {
            guard let hit = solids.first(where: { b in
                (0..<3).allSatisfy { b.min[$0] < place[$0] + size[$0] / 2 && b.max[$0] > place[$0] - size[$0] / 2 }
            }) else { break }
            place.x = hit.max.x + size.x / 2 + 0.2
        }
        let mesh = MeshHandle.uvSphere(radius: radius, segments: 24, rings: 12)
        let source = SceneObject(name: name("\(title) Source"), collectionID: collection, parentID: id,
                                 transform: Transform(translation: [0, -size.y / 2 + 0.15, 0], scale: [1, 0.4, 1]), renderVisible: false,
                                 kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [nil])))
        // The object has to exist before the list can name it.
        let bare = volume
        volume.simulation?.emitters = [GasEmitter(objectID: source.id, for: kind)]
        command = finish([.addObject(object: object(bare, at: place), mesh: nil), .addObject(object: source, mesh: mesh), .setVolume(objectID: id, volume)])
        message = "\(title) rises from a small source that pictures do not show. Choose Bake on the right to see it."
    }
}
