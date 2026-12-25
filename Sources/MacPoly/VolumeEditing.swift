import Foundation
import PolyCore
import PolyEvaluation
import simd

// What the smoke, fire and fog controls decide, without interface code, so that the unit tests can check it.

extension SceneVolume.Kind {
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

extension VolumeDetail {
    var line: String {
        switch self {
        case .draft: "Quick, for finding the motion."
        case .normal: "Right for most scenes."
        case .fine: "Smaller whirls and thinner wisps. Takes much longer than Normal."
        case .finest: "As many cells as this box can have. For the final picture."
        }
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

/// What the card says while the finished bake of an agent waits for the person.
struct VolumeOfferText: Equatable {
    let title: String, line: String

    init(_ offer: VolumeController.Offer, of id: ObjectID, in snapshot: DocumentSnapshot) {
        let name = (snapshot.objects[id]?.volume?.kind ?? .smoke).title.lowercased()
        title = "\(offer.agentName) finished this \(name)"
        if offer.isOutOfDate {
            line = "Something changed since, so it no longer fits the settings. Keep it or throw it away."
        } else if snapshot.volumeBakes[id] != nil {
            line = "Keep it in place of the \(name) you have, or throw it away."
        } else {
            line = "Keep it or throw it away."
        }
    }
}

/// Work on smoke and fire that is not in the project yet, and that closing it would throw away.
struct VolumeLoss: Equatable {
    /// `agent` is nil for a bake of the person.
    struct Finished { let agent: String?, kind: SceneVolume.Kind }
    let title: String, text: String

    init?(finished: [Finished], running: SceneVolume.Kind?) {
        var sentences = [String]()
        if finished.count > 1 {
            sentences.append("\(finished.count) finished bakes are not in the project yet. Closing now loses them.")
        } else if let one = finished.first {
            let what = one.kind == .fire ? "a fire" : "smoke"
            sentences.append((one.agent.map { "\($0) finished \(what) that" } ?? "The finished \(one.kind.title.lowercased())") + " is not in the project yet. Closing now loses it.")
        }
        if let running { sentences.append("The \(running.title.lowercased()) is still being worked out. Closing now stops it.") }
        guard !sentences.isEmpty else { return nil }
        title = finished.isEmpty ? "A bake is still running" : "A finished bake is not in the project yet"
        text = sentences.joined(separator: "\n\n")
    }
}

extension VolumeBake {
    var cellText: String { "\(dimensions.x) × \(dimensions.y) × \(dimensions.z) cells, \(frameCount.formatted()) \(frameCount == 1 ? "frame" : "frames")" }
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

    /// The place of a line of the world that comes closest to a point on screen, how far away it is there in points, and how far into the
    /// picture. The part behind the camera is cut off.
    func nearest(_ a: SIMD3<Double>, _ b: SIMD3<Double>, to point: SIMD2<Double>, along ray: (origin: SIMD3<Double>, direction: SIMD3<Double>)) -> (away: Double, depth: Double)? {
        var p = clip(a), q = clip(b), from = a, to = b
        if p.z < 0, q.z < 0 { return nil }
        if p.z < 0 {
            let cut = p.z / (p.z - q.z)
            (p, from) = (p + (q - p) * cut, a + (b - a) * cut)
        } else if q.z < 0 {
            let cut = q.z / (q.z - p.z)
            (q, to) = (q + (p - q) * cut, b + (a - b) * cut)
        }
        guard p.w > 1e-9, q.w > 1e-9 else { return nil }
        let start = screen(p), along = screen(q) - start, length = simd_length_squared(along)
        let t = length > 0 ? min(max(simd_dot(point - start, along) / length, 0), 1) : 0
        // Even steps on screen are not even in the world.
        let place = from + (to - from) * (t * p.w / (t * p.w + (1 - t) * q.w))
        return (simd_distance(point, start + along * t), simd_dot(place - ray.origin, ray.direction))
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

    /// How far a click is from the outline, in points. Nil when it is out of reach, or when a solid object lies in front of the outline there.
    /// `solid` is the place on that object, and is only asked for near the outline. Where both are equally far, the object wins.
    func click(at point: SIMD2<Double>, _ view: VolumeView, solid: () -> SIMD3<Double>?) -> Double? {
        guard let ray = view.ray(point) else { return nil }
        let near = edges.compactMap { view.nearest($0.a, $0.b, to: point, along: ray) }.filter { $0.away <= Self.outlineReach }
        guard !near.isEmpty else { return nil }
        let wall = solid().map { simd_dot($0 - ray.origin, ray.direction) } ?? .infinity
        return near.filter { $0.depth < wall - 1e-3 * abs(wall) || wall == .infinity }.map(\.away).min()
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
