import Foundation
import PolyCore
import simd

// How joints are described, made and placed, without interface code, so that the unit tests can check it.

extension PhysicsJoint.Kind {
    var title: String {
        switch self {
        case .fixed: "Fixed"
        case .hinge: "Hinge"
        case .ball: "Ball"
        case .slider: "Slider"
        case .spring: "Spring"
        case .distance: "Distance"
        }
    }

    var line: String {
        switch self {
        case .fixed: "Glues them together. Set a breaking force to let them come apart."
        case .hinge: "Turns about one axis, like a door or a wheel."
        case .ball: "Swings and turns every way, like a shoulder or a chain link."
        case .slider: "Moves along one line, like a drawer or a piston."
        case .spring: "Pulls back to its place, like a shock absorber."
        case .distance: "Keeps them a set length apart, like a rod or a rope."
        }
    }

    var symbol: String {
        switch self {
        case .fixed: "link"
        case .hinge: "arrow.triangle.2.circlepath"
        case .ball: "circle.circle"
        case .slider: "arrow.left.and.right"
        case .spring: "alternatingcurrent"
        case .distance: "ruler"
        }
    }

    /// What the axis buttons are called. Nil for kinds that work the same in every direction.
    var axisTitle: String? {
        switch self {
        case .hinge: "Turns About"
        case .ball: "Points Along"
        case .slider: "Slides Along"
        case .fixed, .spring, .distance: nil
        }
    }

    var hasMotor: Bool { self == .hinge || self == .slider }

    struct Limits {
        /// The switch that turns them on.
        let title: String
        let help: String
        /// Nil when only the upper value counts.
        let lower: String?
        let upper: String
        let isAngle: Bool
        let range: ClosedRange<Double>
        let starting: ClosedRange<Double>
    }

    var limits: Limits? {
        switch self {
        case .hinge: Limits(title: "Limit the Turn", help: "Off, it turns all the way around", lower: "From", upper: "To",
                            isAngle: true, range: -Double.pi ... .pi, starting: -Double.pi / 2 ... .pi / 2)
        case .ball: Limits(title: "Limit the Swing", help: "Off, it swings every way", lower: nil, upper: "Up To",
                           isAngle: true, range: 0 ... .pi, starting: 0 ... .pi / 4)
        case .slider: Limits(title: "Limit the Travel", help: "Off, it slides without end", lower: "From", upper: "To",
                             isAngle: false, range: -1e6...1e6, starting: -0.5...0.5)
        case .distance: Limits(title: "Choose the Length", help: "Off, it keeps the length it starts with", lower: "Shortest", upper: "Longest",
                               isAngle: false, range: 0...1e6, starting: 0...1)
        case .fixed, .spring: nil
        }
    }
}

extension PhysicsJoint.Kind {
    /// Springs and distance joints hold each object at a point of its own. The others hold both at one.
    var hasSecondPoint: Bool { self == .spring || self == .distance }
}

extension PhysicsJoint {
    var hasLimits: Bool { kind.limits != nil && (upperLimit != nil || (kind.limits?.lower != nil && lowerLimit != nil)) }

    mutating func setLimits(_ on: Bool) {
        guard on, let limits = kind.limits else { (lowerLimit, upperLimit) = (nil, nil); return }
        lowerLimit = limits.lower == nil ? nil : limits.starting.lowerBound
        upperLimit = limits.starting.upperBound
    }

    /// Drops what the new kind reads in another unit or not at all.
    mutating func change(to new: Kind) {
        guard new != kind else { return }
        if name == kind.title || name.hasPrefix(kind.title + " ") { name = new.title + name.dropFirst(kind.title.count) }
        kind = new
        setLimits(false)
        motorSpeed = nil
        if !new.hasSecondPoint { secondPosition = nil }
    }

    /// A point of the old object means nothing on the new one.
    mutating func join(to new: ObjectID?) {
        guard new != second else { return }
        second = new
        secondPosition = nil
    }

    /// Who is joined, such as "Door and Frame".
    func ends(in snapshot: DocumentSnapshot) -> String {
        let name = snapshot.objects[first]?.name ?? "Missing"
        guard let second else { return "\(name) and the world" }
        return "\(name) and \(snapshot.objects[second]?.name ?? "Missing")"
    }

    /// Why the joint does nothing, or nil when it works.
    func problem(in snapshot: DocumentSnapshot) -> String? {
        let ids = [first, second].compactMap { $0 }, ends = ids.compactMap { snapshot.objects[$0] }
        guard ends.count == ids.count else { return "An object it joined is gone. Remove the joint, or join it to something else." }
        guard ends.allSatisfy({ $0.physics?.isDeformable != true }) else {
            return "Joints hold solid objects. Choose Falls instead of Cloth or Soft."
        }
        guard ends.contains(where: { $0.physics?.kind == .rigid && $0.physics?.isEnabled == true }) else {
            return "Neither end can move. Choose Falls for at least one of them."
        }
        return nil
    }
}

/// Makes joints from a selection and places their frames.
struct PhysicsJointPlacement {
    let snapshot: DocumentSnapshot

    /// The ends of a new joint, with the one that moves first. Nil with a reason when the selection does not fit.
    func ends(of selection: PhysicsSelection, active: ObjectID?) -> Result<(first: SceneObject, second: SceneObject?), PhysicsFailure> {
        let objects = selection.objects
        guard let one = objects.first else { return .failure(.init(message: "Select one or two shapes to join.")) }
        guard objects.count <= 2 else { return .failure(.init(message: "Select one shape, or two to join them to each other.")) }
        if let soft = objects.first(where: { $0.physics?.isDeformable == true }) {
            return .failure(.init(message: "‘\(soft.name)’ is \(soft.physics?.kind == .cloth ? "cloth" : "soft"). Joints hold solid objects.", objectID: soft.id))
        }
        guard objects.count == 2 else {
            guard one.physics?.kind != .obstacle else {
                return .failure(.init(message: "‘\(one.name)’ already stays put. Select the object that should hang on it too.", objectID: one.id))
            }
            return .success((one, nil))
        }
        let other = objects[1]
        guard one.physics?.kind != .obstacle || other.physics?.kind != .obstacle else {
            return .failure(.init(message: "Both objects are obstacles, so a joint would do nothing."))
        }
        // What moves carries the frame. Between equals it is the active object.
        let otherLeads = one.physics?.kind == .obstacle || (other.physics?.kind == .rigid && one.physics == nil)
            || (other.id == active && other.physics?.kind != .obstacle && !(one.physics?.kind == .rigid && other.physics == nil))
        return .success(otherLeads ? (other, one) : (one, other))
    }

    /// Settings that the ends of a joint still need: the first falls and the second holds it.
    func missingSettings(first: SceneObject, second: SceneObject?) -> [ObjectID: ObjectPhysics?] {
        var result = [ObjectID: ObjectPhysics?]()
        if first.physics == nil { result[first.id] = .some(ObjectPhysics(kind: .rigid)) }
        if let second, second.physics == nil { result[second.id] = .some(ObjectPhysics(kind: .obstacle)) }
        return result
    }

    func make(_ kind: PhysicsJoint.Kind, first: SceneObject, second: SceneObject?) -> PhysicsJoint {
        let mine = bounds(first)
        var place: SIMD3<Double>, axis: Int
        if let second {
            // The middle of the gap or of the overlap. Its longest side is where a hinge belongs.
            let other = bounds(second)
            let low = simd_max(mine.min, other.min), high = simd_min(mine.max, other.max)
            place = (low + high) / 2
            let touching = simd_max(high - low, .zero)
            axis = Self.longest(touching.max() > 0 ? touching : mine.extents)
        } else {
            place = kind == .fixed || kind == .slider ? mine.center : [mine.center.x, mine.max.y, mine.center.z]
            axis = kind == .slider ? Self.longest(mine.extents) : mine.extents.x >= mine.extents.z ? 0 : 2
        }
        if !place.isFinite { place = .zero }
        // A cone that opens downward suits things that hang.
        if kind == .ball { axis = 1 }
        var joint = PhysicsJoint(name: freeName(kind.title), kind: kind, first: first.id, second: second?.id)
        joint.position = local(place, on: first.id)
        joint.rotation = rotation(axis: axis, on: first.id)
        // With both ends in one place a rope to the world would have no length.
        if kind == .distance, second == nil, mine.extents.isFinite, mine.extents.max() > 0 {
            joint.secondPosition = place + [0, mine.extents.max(), 0]
        }
        return joint
    }

    func freeName(_ base: String) -> String {
        let taken = Set((snapshot.physics?.joints ?? []).map(\.name))
        guard taken.contains(base) else { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) }!
    }

    // MARK: - Frames

    func worldPosition(_ joint: PhysicsJoint) -> SIMD3<Double> { snapshot.worldMatrix(objectID: joint.first).transformPoint(joint.position) }

    /// Where the second end is held, in the world and as the joint stores it. Without a chosen point that is about
    /// the centre of the second object, or the place in the world where the first end starts.
    func secondPlace(_ joint: PhysicsJoint) -> (world: SIMD3<Double>, local: SIMD3<Double>) {
        guard let id = joint.second, let object = snapshot.objects[id] else {
            let world = joint.secondPosition ?? worldPosition(joint)
            return (world, world)
        }
        if let local = joint.secondPosition { return (snapshot.worldMatrix(objectID: id).transformPoint(local), local) }
        let center = bounds(object).center
        return (center, local(center, on: id))
    }

    func local(_ world: SIMD3<Double>, on id: ObjectID) -> SIMD3<Double> {
        let point = snapshot.worldMatrix(objectID: id).inverse.transformPoint(world)
        return point.isFinite ? point : .zero
    }

    /// The world axis the joint works along, or nil when it points somewhere else.
    func axis(_ joint: PhysicsJoint) -> Int? {
        let direction = (turn(joint.first) * joint.rotation).rotate([1, 0, 0])
        return (0..<3).first { abs(direction[$0]) > 0.99999 }
    }

    func rotation(axis: Int, on id: ObjectID) -> Quatd {
        let world: Quatd = switch axis {
        case 1: Quatd(axis: [0, 0, 1], angleRadians: .pi / 2)
        case 2: Quatd(axis: [0, 1, 0], angleRadians: -.pi / 2)
        default: .identity
        }
        return (turn(id).inverse * world).normalized() ?? .identity
    }

    private func turn(_ id: ObjectID) -> Quatd {
        (try? Transform.decompose(matrix: snapshot.worldMatrix(objectID: id)))?.rotation ?? .identity
    }

    /// The authored place, before any modifier and whatever the playhead shows.
    private func bounds(_ object: SceneObject) -> BoundingBox3d {
        let world = snapshot.worldMatrix(objectID: object.id)
        guard let id = object.kind.meshData?.meshID, let box = snapshot.meshes[id]?.bounds, box.isValid else {
            let origin = world.transformPoint(.zero)
            return BoundingBox3d(min: origin, max: origin)
        }
        return BoundingBox3d(points: (0..<8).map { corner in
            world.transformPoint([corner & 1 == 0 ? box.min.x : box.max.x, corner & 2 == 0 ? box.min.y : box.max.y,
                                  corner & 4 == 0 ? box.min.z : box.max.z])
        })
    }

    private static func longest(_ size: SIMD3<Double>) -> Int {
        size.y > size.x && size.y >= size.z ? 1 : size.z > size.x ? 2 : 0
    }
}
