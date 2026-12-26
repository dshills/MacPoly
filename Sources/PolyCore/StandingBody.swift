import Foundation
import simd

/// How a body stands and falls, which is all that the motion check has to know about it: its legs, the floor below them and its weight.
/// People are found by the names of their bones. Another kind of body describes itself here, in `init?(_:in:)`, and is then checked everywhere.
public struct StandingBody: Sendable {
    public struct Leg: Sendable {
        /// As in "the left foot".
        public let name: String
        /// The bones whose skin touches the floor, such as a foot and its toes.
        public let bones: [JointID]

        public init(name: String, bones: [JointID]) {
            self.name = name
            self.bones = bones
        }
    }

    public let legs: [Leg]
    /// The bone that carries the body along.
    public let hips: JointID
    /// The way it walks, and the height of the floor at rest. `legLength` is the measure for what counts as a slide or a lift.
    public let forward: SIMD3<Double>, floor: Double, legLength: Double
    /// The point that follows gravity while no foot stands, from where the joints are.
    public let balance: @Sendable ((JointID) -> SIMD3<Double>) -> SIMD3<Double>

    public init(legs: [Leg], hips: JointID, forward: SIMD3<Double>, floor: Double, legLength: Double, balance: @escaping @Sendable ((JointID) -> SIMD3<Double>) -> SIMD3<Double>) {
        self.legs = legs
        self.hips = hips
        self.forward = forward
        self.floor = floor
        self.legLength = legLength
        self.balance = balance
    }

    public init(_ body: HumanBones, in scene: DocumentSnapshot) {
        let size = BodyMeasure(body, in: scene)
        self.init(legs: [true, false].map { isLeft in
            let side = body.side(isLeft: isLeft)
            return Leg(name: isLeft ? "left foot" : "right foot", bones: [side.foot, side.toes].compactMap { $0 })
        }, hips: body.hips, forward: body.forward, floor: size.floor, legLength: size.leg, balance: { body.balance($0) })
    }

    /// The body of an armature, or nil when nothing here knows its bones.
    public init?(_ rig: SkeletonResource, in scene: DocumentSnapshot) {
        if let human = try? HumanBones(rig) { self.init(human, in: scene) }
        else if let animal = try? AnimalBones(rig) { self.init(animal) }
        else { return nil }
    }
}
