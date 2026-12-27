import Foundation
import PolyCore
import simd

extension StudioCharacter {
    /// Signed arm directions in the frontal plane, measured out from
    /// straight down on the wearer's side. The native solver supplies depth.
    public struct Posture: Codable, Sendable, Equatable {
        public var leftArm = 12.0, leftForearm = 8.0
        public var rightArm = 12.0, rightForearm = 8.0
        public var tilt = 0.0, stance = 0.14
        public init() {}

        func pose() throws -> PicturePose {
            func arm(_ upper: Double, _ lower: Double, _ sign: Double) -> PicturePose.Arm? {
                func direction(_ degrees: Double) -> SIMD2<Double> {
                    let a = degrees * .pi / 180
                    return [sign * sin(a), -cos(a)]
                }
                return PicturePose.Arm(upper: direction(upper) * 0.18, lower: direction(lower) * 0.145)
            }
            guard [leftArm, rightArm].allSatisfy({ (0...140).contains($0) }),
                  [leftForearm, rightForearm].allSatisfy({ (-75...175).contains($0) }),
                  (-18...18).contains(tilt), (0.10...0.36).contains(stance),
                  let left = arm(leftArm, leftForearm, 1), let right = arm(rightArm, rightForearm, -1),
                  let result = PicturePose(left: left, right: right, tiltDegrees: tilt, stanceWidth: stance) else {
                throw PolyCoreError.invalidOperation("Check the pose angles and foot spacing.")
            }
            return result
        }
    }

    func posedRig(_ rig: SkeletonResource, in scene: DocumentSnapshot) throws -> SkeletonResource {
        let bones = try HumanBones(rig), size = BodyMeasure(bones, in: scene)
        let change = try posture?.pose().change(bones, height: height, size: size) ?? bones.stance(size: size)
        return rig.applying(change)
    }

    public struct Fingers: Codable, Sendable, Equatable {
        public var curl = 0.0, spread = 0.0, thumb = 0.0
        public init() {}
    }

    public struct Adjustments: Codable, Sendable, Equatable {
        public var upperArm = 1.0, forearm = 1.0, knee = 0.5
        public var left = Fingers(), right = Fingers()
        public var style = HumanMove.Style.natural
        public var squintSide = 0.0
        public init() {}
        var resizesLimbs: Bool { upperArm != 1 || forearm != 1 || knee != 0.5 }
        var valid: Bool {
            (0.8...1.2).contains(upperArm) && (0.8...1.2).contains(forearm) && (0.42...0.58).contains(knee)
                && [left.curl, left.spread, left.thumb, right.curl, right.spread, right.thumb, squintSide]
                    .allSatisfy { (-1...1).contains($0) }
        }
    }

    /// Fit the native joint template to the same breakpoints as the mesh.
    /// Keep the original joint order, IDs, carrier, finger rig and skin weights.
    func resizeLimbs(_ mesh: MeshHandle, skin: MeshSkinBinding, keys: inout [ShapeKey],
                     rig: inout SkeletonResource, at place: SIMD3<Double>) throws -> MeshHandle {
        let bones = try HumanBones(rig), worlds = rig.restWorldMatrices()
        guard let spine = bones.spine, let neck = bones.neck else {
            throw PolyCoreError.invalidOperation("Missing spine or neck for limb fitting.")
        }
        func point(_ id: JointID) throws -> SIMD3<Double> {
            guard let world = worlds[id] else { throw PolyCoreError.invalidOperation("Missing limb joint.") }
            return world.transformPoint(.zero) - place
        }
        let shoulder = try point(bones.left.upperArm), elbow = try point(bones.left.forearm)
        let wrist = try point(bones.left.hand), knee = try point(bones.left.shin)
        let hip = try point(bones.left.thigh), ankle = try point(bones.left.foot)
        let upper = (elbow.x - shoulder.x) * (controls.upperArm - 1)
        let lower = (wrist.x - elbow.x) * (controls.forearm - 1)
        let shift = (hip.y - ankle.y) * (controls.knee - 0.5)
        let extent = wrist.x + upper + lower + height * 0.16
        let markers = try HumanRigMarkers(points: [
            .hips: point(bones.hips), .spine: point(spine), .neck: point(neck),
            .shoulder: shoulder, .elbow: elbow + [upper, 0, 0], .wrist: wrist + [upper + lower, 0, 0],
            .knee: knee + [0, shift, 0], .ankle: ankle
        ], bounds: BoundingBox3d(min: [-extent, 0, -height * 0.1], max: [extent, height, height * 0.1]), center: 0)
        let template = try markers.skeleton(name: rig.name)
        let replacements = Dictionary(uniqueKeysWithValues: template.joints.map { ($0.name, $0) })
        for i in rig.joints.indices {
            let name = rig.joints[i].name
            if name.hasPrefix("Forearm Twist."), let parent = replacements["Forearm." + name.suffix(1)] {
                rig.joints[i].restLocalTransform.translation = [0, parent.boneLength * 0.6, 0]
                rig.joints[i].boneLength = parent.boneLength * 0.4
            } else if name.contains("."), let joint = replacements[name] {
                rig.joints[i].restLocalTransform = joint.restLocalTransform
                rig.joints[i].boneLength = joint.boneLength
            }
        }
        // The palm and fingers translate as one piece past the wrist. Keep
        // their original world orientation when the elbow angle changes.
        let fitted = rig.restWorldMatrices()
        for i in rig.joints.indices {
            let joint = rig.joints[i]
            guard joint.name.hasPrefix("Hand.") || joint.name.hasPrefix("Forearm Twist."),
                  let parent = joint.parentJointID, let above = fitted[parent], let old = worlds[joint.id] else { continue }
            rig.joints[i].restLocalTransform.rotation = Quatd.fromRotationMatrix((above.inverse * old).upperLeft3x3)
        }
        // Bend correctives were generated for the unscaled rest pose. Keep
        // each target's original rotation relative to its rest joint.
        var correctives = rig.rigAuthoring?.correctives ?? []
        for i in correctives.indices {
            let id = correctives[i].jointID
            guard let joint = rig.joints.first(where: { $0.id == id }),
                  let old = bones.skeleton.joints.first(where: { $0.id == id }) else { continue }
            let turn = old.restLocalTransform.rotation.inverse * correctives[i].rotation
            correctives[i].rotation = joint.restLocalTransform.rotation * turn
        }
        rig.rigAuthoring?.correctives = correctives
        for i in rig.ikConstraints.indices {
            guard let goal = template.ikConstraints.first(where: { $0.name == rig.ikConstraints[i].name }) else { continue }
            rig.ikConstraints[i].targetWorldPosition = goal.targetWorldPosition + place
            rig.ikConstraints[i].poleTargetPosition = goal.poleTargetPosition.map { $0 + place }
        }
        rig.poseOverrides.removeAll()
        try rig.repairBindMatrices()
        var arm = Set([bones.left.upperArm, bones.right.upperArm])
        for joint in rig.joints where joint.parentJointID.map(arm.contains) == true { arm.insert(joint.id) }
        let indices = Set(rig.joints.indices.filter { arm.contains(rig.joints[$0].id) }.map { UInt16($0) })
        func ramp(_ t: Double) -> Double { max(0, min(1, t)) }
        func resized(_ original: SIMD3<Double>, id: UInt64) -> SIMD3<Double> {
            var p = original
            let x = abs(p.x)
            if x > shoulder.x, let weights = skin.vertexWeights[id],
               weights.slots.contains(where: { weights.share($0) > 0 && indices.contains(weights.joint($0)) }) {
                let u = ramp((x - shoulder.x) / (elbow.x - shoulder.x))
                let v = ramp((x - elbow.x) / (wrist.x - elbow.x))
                p.x += (p.x < 0 ? -1 : 1) * (upper * u + lower * v)
            } else if p.y > ankle.y, p.y < hip.y {
                p.y += shift * min((p.y - ankle.y) / (knee.y - ankle.y), (hip.y - p.y) / (hip.y - knee.y))
            }
            return p
        }
        let positions = mesh.vertices.map { resized(SIMD3(pgVec3d: $0.position), id: $0.id) }
        if !correctives.isEmpty {
            let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
            let ids = Set(correctives.map(\.shapeKeyID))
            for i in keys.indices where ids.contains(keys[i].id) {
                for (id, delta) in keys[i].vertexDeltas {
                    guard let point = points[id] else { continue }
                    keys[i].vertexDeltas[id] = resized(point + delta, id: id) - resized(point, id: id)
                }
            }
        }
        return try mesh.rebuildingWithPositions(positions).get()
    }

    public struct Skirt: Sendable, Codable, Equatable {
        public var count = 4, length = 1.0, fullness = 2.2, flare = 0.22, gathers = 0.5
        public var swing = 0.55, stiffness = 0.35
        public var edge = Ruffle.Edge.lace
        public var trim = SIMD3(0.90, 0.83, 0.71)
        public init() {}

        func fitted(to body: CharacterBody) -> Ruffle {
            var result = NewFigure.Skirt.layeredSkirt.fitted(to: body)
            result.layers = count
            result.length = length
            result.fullness = fullness
            result.flare = flare
            result.gathers = gathers
            result.swing = swing
            result.stiffness = stiffness
            result.edge = edge
            result.trim = trim
            return result
        }
    }

    /// Offsets from the fitted guides, in head heights. Keep the roots on
    /// the new scalp when face and proportion controls change.
    public struct Groom: Sendable, Codable, Equatable {
        public var numbers = [String: Double]()
        public var tips = [Int: SIMD3<Double>]()
        public init() {}
        public subscript(tip index: Int) -> SIMD3<Double> {
            get { tips[index] ?? .zero }
            set { tips[index] = newValue == .zero ? nil : newValue }
        }
        var valid: Bool {
            numbers.allSatisfy { key, value in
                guard let setting = HairLayerSetting.all.first(where: { $0.key == key }) else { return false }
                return setting.range.contains(value) && (!setting.isWhole || value.rounded() == value)
            } && tips.allSatisfy { index, value in
                (0..<HairLayer.mostGuides).contains(index) && value.isFinite && simd_abs(value).max() <= 0.5
            }
        }

        func edit(_ name: String, in style: HairStyle) throws -> HairLayerEdit {
            guard let layer = style.layers?.first(where: { $0.name == name }),
                  tips.keys.allSatisfy(layer.guides.indices.contains) else {
                throw PolyCoreError.invalidOperation("A hair guide is missing from \(name).")
            }
            var edit = HairLayerEdit(name)
            edit.numbers = numbers
            if !tips.isEmpty {
                var guides = layer.guides
                for (index, delta) in tips {
                    let last = guides[index].count - 1
                    for point in 1...last {
                        let t = Double(point) / Double(last)
                        guides[index][point] += delta * (t * t * (3 - 2 * t))
                    }
                }
                edit.guides = guides
            }
            return edit
        }
    }

    /// Kept optional in the file so that the first Studio documents remain readable.
    public struct Fittings: Sendable, Codable, Equatable {
        public enum Outerwear: String, CaseIterable, Codable, Sendable {
            case none, shirt, blouse, jacket
        }
        public var shoulders = 0.0, chest = 0.0, waist = 0.0, hips = 0.0
        public var outerwear = Outerwear.none
        public var ease = 0.36, sleeves = 0.8, boots = false, gloves = false
        public var trim = SIMD3(0.37, 0.17, 0.072)
        public var tones = HairStyle.usualTones
        public var leftHand: HandPose.Ready?, rightHand: HandPose.Ready?
        public var wink = 0.0, asymmetricSmile = 0.0, lookUp = 0.0, squint = 0.0
        public init() {}

        var valid: Bool {
            [shoulders, chest, waist, hips, wink, asymmetricSmile, lookUp].allSatisfy { (-1...1).contains($0) }
                && [ease, sleeves, squint, tones.shineHeight, tones.shineStrength, tones.darkness,
                    trim.x, trim.y, trim.z].allSatisfy { (0...1).contains($0) }
                && leftHand != .hip && rightHand != .hip
        }
    }

    /// Shape only the trunk of the neutral mesh. Compact, smooth falloffs leave
    /// the neck, face, hands and lower legs unchanged. Joint centers stay fixed.
    func torso(_ mesh: MeshHandle) throws -> MeshHandle {
        let f = fittings
        guard f.shoulders != 0 || f.chest != 0 || f.waist != 0 || f.hips != 0 else { return mesh }
        let pelvis = height * legs
        let trunk = height * (1 - head - 0.022) - pelvis
        let half = min(height * 0.112 * width, trunk * 0.62)
        func falloff(_ value: Double) -> Double {
            let t = min(1, abs(value))
            return 1 - t * t * (3 - 2 * t)
        }
        let points: [SIMD3<Double>] = mesh.vertices.map { vertex in
            var p = SIMD3<Double>(pgVec3d: vertex.position)
            let t = (p.y - pelvis) / trunk
            guard t > -0.29, t < 1 else { return p }
            let shoulder = f.shoulders * falloff((t - 0.84) / 0.16)
            let chest = f.chest * falloff((t - 0.63) / 0.30)
            let waist = f.waist * falloff((t - 0.31) / 0.31)
            let hip = f.hips * falloff((t - 0.01) / 0.30)
            let side = falloff(max(0, abs(p.x) / half - 0.9) / 0.85)
            p.x *= 1 + (0.11 * shoulder + 0.12 * chest + 0.18 * waist + 0.14 * hip) * side
            p.z *= 1 + (0.04 * shoulder + 0.18 * chest + 0.16 * waist + 0.13 * hip) * side
            return p
        }
        return try mesh.rebuildingWithPositions(points).get()
    }

    var garments: [Garment] {
        let f = fittings
        var pieces = [Garment]()
        if f.outerwear != .none {
            pieces.append(Garment(f.outerwear == .jacket ? .jacket : .shirt,
                                  looseness: f.ease, sleeves: f.sleeves, color: top, trim: f.trim,
                                  shirt: f.outerwear == .blouse ? .blouse : nil))
        }
        if f.boots { pieces.append(Garment(.boots, looseness: 0.22, length: 0.72, color: shoes, trim: f.trim)) }
        if f.gloves { pieces.append(Garment(.gloves, looseness: 0.15, sleeves: 1, color: shoes, trim: f.trim)) }
        return pieces
    }

    /// Preserve automatic gesture keys unless a specific hand was overridden.
    func posingHands(_ start: DocumentSnapshot, rig: SkeletonID) throws -> DocumentSnapshot {
        var scene = start
        for (side, pose) in [(HandRequest.Side.left, fittings.leftHand), (.right, fittings.rightHand)] {
            guard let pose else { continue }
            try Task.checkCancellation()
            let tune = side == .left ? controls.left : controls.right
            let request = HandRequest(skeletonID: rig, side: side, pose: pose, curl: tune.curl,
                                      spread: tune.spread, thumb: tune.thumb, movesWrist: false)
            let change = try HandPosing.command(for: request, in: scene).command
            scene = try DocumentReducer.apply(command: change, to: scene, selection: .init(),
                                              nextRevision: start.revision).get().snapshot
        }
        return scene
    }
}
