import CryptoKit
import Foundation
import PolyAutomation
import PolyCore
import simd

extension StudioCharacter {
    /// Signed arm directions in the frontal plane, measured out from
    /// straight down on the wearer's side. The native solver supplies depth.
    public struct Posture: Codable, Sendable, Equatable {
        public var leftArm = 12.0, leftForearm = 8.0
        public var rightArm = 12.0, rightForearm = 8.0
        public var tilt = 0.0, stance = 0.14
        private var offsets: PicturePose.Articulation?
        public var joints: PicturePose.Articulation {
            get { offsets ?? .init() }
            set { offsets = newValue == .init() ? nil : newValue }
        }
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
                  joints.valid, var result = PicturePose(left: left, right: right, tiltDegrees: tilt, stanceWidth: stance) else {
                throw PolyCoreError.invalidOperation("Check the pose angles and foot spacing.")
            }
            result.articulation = joints
            return result
        }
    }

    func posedRig(_ rig: SkeletonResource, in scene: DocumentSnapshot, usePosture: Bool = true) throws -> SkeletonResource {
        let bones = try HumanBones(rig), size = BodyMeasure(bones, in: scene)
        let custom = usePosture ? posture : nil
        let change = try custom?.pose().change(bones, height: height, size: size) ?? bones.stance(size: size)
        return rig.applying(change)
    }

    public struct Fingers: Codable, Sendable, Equatable {
        public var curl = 0.0, spread = 0.0, thumb = 0.0
        /// Only explicitly edited axes override the gesture. Sparse values
        /// keep other joints responsive to the whole-hand controls.
        private var angles: [String: [Int: Double]]?
        public init() {}

        public static func limits(_ digit: HandModel.Finger, axis: Int) -> ClosedRange<Double> {
            guard (0..<4).contains(axis) else { return 0...0 }
            if digit == .thumb {
                return [0.0...100.0, -35...30, -10...60, -10...75][axis]
            }
            return [-10.0...95.0, 0...110, 0...75, -30...30][axis]
        }

        public func defaults(_ digit: HandModel.Finger, pose: HandPose.Ready) -> SIMD4<Double> {
            let base = pose.pose.adjusted(curl: curl, spread: spread, thumb: thumb)
            return digit == .thumb ? base.thumb : base.fingers[digit.rawValue - 1]
        }

        public subscript(_ digit: HandModel.Finger, axis axis: Int) -> Double? {
            get { angles?[digit.bone]?[axis] }
            set {
                var all = angles ?? [:], values = all[digit.bone] ?? [:]
                values[axis] = newValue
                all[digit.bone] = values.isEmpty ? nil : values
                angles = all.isEmpty ? nil : all
            }
        }

        public func customized(_ digit: HandModel.Finger) -> Bool { angles?[digit.bone] != nil }
        public mutating func reset(_ digit: HandModel.Finger) {
            angles?[digit.bone] = nil
            if angles?.isEmpty == true { angles = nil }
        }

        var valid: Bool {
            (angles ?? [:]).allSatisfy { name, values in
                guard let digit = HandModel.Finger.allCases.first(where: { $0.bone == name }) else { return false }
                return values.allSatisfy { axis, angle in
                    (0..<4).contains(axis) && Self.limits(digit, axis: axis).contains(angle)
                }
            }
        }

        func articulated(_ base: HandPose) -> HandPose {
            var result = base
            for digit in HandModel.Finger.allCases {
                for (axis, angle) in angles?[digit.bone] ?? [:] {
                    if digit == .thumb { result.thumb[axis] = angle }
                    else { result.fingers[digit.rawValue - 1][axis] = angle }
                }
            }
            return result
        }
    }

    public struct Adjustments: Codable, Sendable, Equatable {
        public var upperArm = 1.0, forearm = 1.0, knee = 0.5
        public var left = Fingers(), right = Fingers()
        public var style = HumanMove.Style.natural
        public var squintSide = 0.0
        public init() {}
        var resizesLimbs: Bool { upperArm != 1 || forearm != 1 || knee != 0.5 }
        var valid: Bool {
            left.valid && right.valid && (0.8...1.2).contains(upperArm) && (0.8...1.2).contains(forearm) && (0.42...0.58).contains(knee)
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
        /// Separate from the single-handle edits. Each change follows the
        /// current fitted curve, including its shared and asymmetric offsets.
        private struct Stroke: Sendable, Codable, Equatable {
            var sweep = SIMD3<Double>.zero
            var length = 1.0
            var valid: Bool {
                sweep.isFinite && simd_abs(sweep).max() <= 1 && (0.65...1.45).contains(length)
            }

            func apply(_ line: [SIMD3<Double>]) -> [SIMD3<Double>] {
                let total = zip(line, line.dropFirst()).reduce(0.0) { $0 + simd_distance($1.0, $1.1) }
                guard total > 1e-9 else { return line }
                var result = line, walked = 0.0
                for i in line.indices.dropFirst() {
                    let segment = line[i] - line[i - 1], d = simd_length(segment)
                    let from = walked / total
                    walked += d
                    let to = walked / total
                    // Anchor the crown. Distribute the entire change in arc
                    // length over just the free 60%, including partial spans.
                    guard to > 0.4, d > 1e-12 else {
                        result[i] = from > 0.4 ? result[i - 1] + segment : line[i]
                        continue
                    }
                    let fraction = (to - max(0.4, from)) / 0.6
                    let weight = (to - 0.4) / 0.6
                    let tangent = segment / d
                    let across = sweep - tangent * simd_dot(sweep, tangent)
                    let direction = simd_normalize(tangent + across * (weight * 1.8))
                    result[i] = result[i - 1] + direction * (d + (length - 1) * fraction * total)
                }
                return result
            }
        }
        private var strokes: [String: [Int: Stroke]]?

        /// A guide number covers the linked handles and both mirrored sides.
        /// Store only nonempty, sorted lists so unlocking restores the old recipe.
        public private(set) var lockedGuides: [Int]?

        public func isLocked(_ index: Int) -> Bool {
            lockedGuides?.contains(index) == true
        }

        public mutating func setLocked(_ locked: Bool, guides: Set<Int>) {
            var indices = Set(lockedGuides ?? [])
            if locked { indices.formUnion(guides) } else { indices.subtract(guides) }
            lockedGuides = indices.isEmpty ? nil : indices.sorted()
        }

        /// The comb map still needs the original lines beneath locked edits.
        public func uncombedLines(in layer: HairLayer, side: Side) -> [[SIMD3<Double>]] {
            var base = self
            base.strokes = nil
            return base.lines(in: layer, side: side)
        }

        public func lengthScale(_ index: Int, side: Side) -> Double {
            strokes?[side.rawValue]?[index]?.length ?? 1
        }

        public func combed(_ index: Int, side: Side) -> Bool {
            strokes?[side.rawValue]?[index] != nil
        }

        /// Mirror only the user's change. Never replace the other side's
        /// existing sweep, length, tip or bend with this side's values.
        public mutating func comb(_ indices: Set<Int>, side: Side, mirror: Bool = false,
                                  sweep: SIMD3<Double> = .zero, length: Double = 0, reset: Bool = false) {
            guard sweep.isFinite, length.isFinite, !indices.contains(where: isLocked) else { return }
            var all = strokes ?? [:]
            let targets: [Side] = mirror && side != .linked ? [.left, .right] : [side]
            for target in targets {
                var values = all[target.rawValue] ?? [:]
                var delta = sweep
                if target != side { delta.x = -delta.x }
                for index in indices {
                    var value = values[index] ?? Stroke()
                    value.sweep = simd_clamp(value.sweep + delta, SIMD3(repeating: -1), SIMD3(repeating: 1))
                    value.length = min(1.45, max(0.65, value.length + length))
                    if abs(value.length - 1) < 1e-12 { value.length = 1 }
                    values[index] = reset || value == Stroke() ? nil : value
                }
                all[target.rawValue] = values.isEmpty ? nil : values
            }
            strokes = all.isEmpty ? nil : all
        }

        /// The inspector and generation use exactly the same fitted guides.
        public func lines(in layer: HairLayer, side: Side) -> [[SIMD3<Double>]] {
            let linked = adjusted(layer.guides, side: .linked)
            if side == .linked { return linked }
            let base = side == .right ? linked.map { $0.map { SIMD3(-$0.x, $0.y, $0.z) } } : linked
            return adjusted(base, side: side)
        }

        private var handles: [String: [Int: SIMD3<Double>]]?
        public enum Side: String, CaseIterable, Sendable { case linked = "Linked", left = "Left", right = "Right" }
        private static func key(_ side: Side, _ bend: Bool) -> String {
            side.rawValue + (bend ? "Bend" : "Tip")
        }
        public subscript(guide index: Int, side side: Side, bend bend: Bool) -> SIMD3<Double> {
            get {
                if side == .linked && !bend { return self[tip: index] }
                return handles?[Self.key(side, bend)]?[index] ?? .zero
            }
            set {
                guard !isLocked(index) else { return }
                if side == .linked && !bend { self[tip: index] = newValue; return }
                let k = Self.key(side, bend)
                var all = handles ?? [:], points = all[k] ?? [:]
                points[index] = newValue == .zero ? nil : newValue
                all[k] = points.isEmpty ? nil : points
                handles = all.isEmpty ? nil : all
            }
        }
        public init() {}
        public subscript(tip index: Int) -> SIMD3<Double> {
            get { tips[index] ?? .zero }
            set {
                guard !isLocked(index) else { return }
                tips[index] = newValue == .zero ? nil : newValue
            }
        }
        var valid: Bool {
            numbers.allSatisfy { key, value in
                guard let setting = HairLayerSetting.all.first(where: { $0.key == key }) else { return false }
                return setting.range.contains(value) && (!setting.isWhole || value.rounded() == value)
            } && tips.allSatisfy { index, value in
                (0..<HairLayer.mostGuides).contains(index) && value.isFinite && simd_abs(value).max() <= 0.5
            } && (strokes ?? [:]).allSatisfy { name, edits in
                Side(rawValue: name) != nil && !edits.isEmpty && edits.allSatisfy {
                    (0..<HairLayer.mostGuides).contains($0.key) && $0.value.valid
                }
            } && (handles ?? [:]).allSatisfy { name, points in
                Side.allCases.contains { name == Self.key($0, true) || ($0 != .linked && name == Self.key($0, false)) }
                    && points.allSatisfy { (0..<HairLayer.mostGuides).contains($0.key) && $0.value.isFinite && simd_abs($0.value).max() <= 0.5 }
            }
        }

        var splitSides: Bool {
            strokes?[Side.left.rawValue] != nil || strokes?[Side.right.rawValue] != nil || (handles ?? [:]).contains { key, points in
                key != Self.key(.linked, true) && points.values.contains { $0 != .zero }
            }
        }

        func adjusted(_ guides: [[SIMD3<Double>]], side: Side) -> [[SIMD3<Double>]] {
            var adjusted = guides
            for i in guides.indices {
                let bend = self[guide: i, side: side, bend: true]
                let tip = self[guide: i, side: side, bend: false]
                guard bend != .zero || tip != .zero, guides[i].count > 1 else { continue }
                let last = guides[i].count - 1
                for point in 1...last {
                    let t = Double(point) / Double(last)
                    let tipWeight = t * t * (3 - 2 * t)
                    let bendWeight = 4 * t * (1 - t)
                    adjusted[i][point] += tip * tipWeight
                    adjusted[i][point] += bend * bendWeight
                }
            }
            for (index, stroke) in strokes?[side.rawValue] ?? [:] where adjusted.indices.contains(index) {
                adjusted[index] = stroke.apply(adjusted[index])
            }
            return adjusted
        }

        func edit(_ name: String, in style: HairStyle) throws -> HairLayerEdit {
            guard let layer = style.layers?.first(where: { $0.name == name }),
                  lockedGuides.map({ !$0.isEmpty && $0 == Set($0).sorted() && $0.allSatisfy(layer.guides.indices.contains) }) ?? true,
                  !splitSides || (layer.isMirrored && layer.kind == .locks),
                  (strokes ?? [:]).allSatisfy({ key, values in
                      layer.kind == .locks && (key == Side.linked.rawValue) != layer.isMirrored
                          && values.keys.allSatisfy(layer.guides.indices.contains)
                  }),
                  (handles ?? [:]).allSatisfy({ key, values in
                      values.keys.allSatisfy { layer.guides.indices.contains($0) && (!key.hasSuffix("Bend") || layer.guides[$0].count > 2) }
                  }),
                  tips.keys.allSatisfy(layer.guides.indices.contains) else {
                throw PolyCoreError.invalidOperation("A hair guide is missing from \(name).")
            }
            var edit = HairLayerEdit(name)
            edit.numbers = numbers
            if !tips.isEmpty || handles != nil || strokes != nil { edit.guides = lines(in: layer, side: .linked) }
            return edit
        }
    }

    func grooming(_ style: HairStyle, edits: [String: Groom]) throws -> HairStyle {
        var result = try style.applying(edits.keys.sorted().map { try edits[$0]!.edit($0, in: style) })
        guard let layers = result.layers, edits.values.contains(where: \.splitSides) else { return result }
        var expanded = [HairLayer]()
        for var layer in layers {
            guard let groom = edits[layer.name], groom.splitSides else { expanded.append(layer); continue }
            // Preserve the two independent variation sequences used by
            // HairLayerMesh.grow. Each side keeps its own attached roots.
            layer.isMirrored = false
            var right = layer
            right.id = UUID()
            right.name += " · R"
            right.seed &+= 911
            let mirror = layer.guides.map { $0.map { SIMD3(-$0.x, $0.y, $0.z) } }
            right.guides = groom.adjusted(mirror, side: .right)
            layer.guides = groom.adjusted(layer.guides, side: .left)
            expanded += [layer, right]
        }
        result.layers = expanded
        if let problem = result.problem { throw PolyCoreError.invalidOperation(problem) }
        return result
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

    /// The diagram and numeric controls edit the same version 1 properties.
    /// Locking and selection are transient editor state.
    public enum BodyFeature: String, Sendable, CaseIterable, Identifiable {
        case shoulders = "Shoulders", chest = "Chest", waist = "Waist", hips = "Hips"
        case upperArm = "Upper arm", forearm = "Forearm", knee = "Knee"
        case chestDepth = "Chest depth", waistDepth = "Waist depth", hipDepth = "Hip depth"
        public var isDepth: Bool { self == .chestDepth || self == .waistDepth || self == .hipDepth }
        public var horizontal: Bool { isWidth || isDepth }
        public static let front = allCases.filter { !$0.isDepth }
        public static let profile: [Self] = [.chestDepth, .waistDepth, .hipDepth]
        public static let figure: [Self] = [.shoulders, .waist, .hips]
        public var id: Self { self }
        public var isWidth: Bool {
            switch self {
            case .upperArm, .forearm, .knee, .chestDepth, .waistDepth, .hipDepth: false
            default: true
            }
        }
        public var range: ClosedRange<Double> {
            switch self {
            case .upperArm, .forearm: 0.8...1.2
            case .knee: 0.42...0.58
            default: -1...1
            }
        }
        public var neutral: Double { (range.lowerBound + range.upperBound) / 2 }
        var path: WritableKeyPath<StudioCharacter, Double> {
            switch self {
            case .shoulders: \.fittings.shoulders
            case .chest: \.fittings.chest
            case .waist: \.fittings.waist
            case .hips: \.fittings.hips
            case .upperArm: \.controls.upperArm
            case .forearm: \.controls.forearm
            case .knee: \.controls.knee
            case .chestDepth: \.bodyProfile.x
            case .waistDepth: \.bodyProfile.y
            case .hipDepth: \.bodyProfile.z
            }
        }
    }

    public subscript(shape part: BodyFeature) -> Double {
        get { self[keyPath: part.path] }
        set {
            guard newValue.isFinite else { return }
            self[keyPath: part.path] = min(part.range.upperBound, max(part.range.lowerBound, newValue))
        }
    }

    public struct BodyMeasurements: Sendable {
        public fileprivate(set) var metres = [BodyFeature: Double]()
        /// Negative and positive ends of each measured width in bind space.
        public fileprivate(set) var endpoints = [BodyFeature: SIMD2<UInt64>]()

        /// Skin under clothes can be omitted from the display triangles.
        /// Evaluate the same pose before that mask, without changing the scene.
        public func posedEndpoints(in scene: DocumentSnapshot, bodyID: ObjectID, packet: RenderPacket)
            -> [UInt64: SIMD3<Double>] {
            let rigs = Dictionary(uniqueKeysWithValues: packet.skeletons.map { ($0.id, $0) })
            guard let mesh = SceneEvaluator.posedMesh(bodyID, snapshot: scene, pose: packet.evaluatedPose,
                                                      quality: .full, matrices: packet.worldMatrices, skeletons: rigs)
            else { return [:] }
            defer { withExtendedLifetime(mesh) {} }
            let ids = Set(endpoints.values.flatMap { [$0.x, $0.y] })
            var result = [UInt64: SIMD3<Double>]()
            for v in mesh.vertices where ids.contains(v.id) {
                result[v.id] = SIMD3<Double>(pgVec3d: v.position)
            }
            return result
        }
    }

    /// Metres in the generated rest pose. Widths are sampled spans on
    /// the base figure, not circumferences, clothing sizes or joint spans.
    /// The four bands follow the centers of the torso shaping falloffs.
    public func bodyDimensions(in scene: DocumentSnapshot, bodyID: ObjectID) -> [BodyFeature: Double] {
        bodyMeasurements(in: scene, bodyID: bodyID).metres
    }

    public func bodyMeasurements(in scene: DocumentSnapshot, bodyID: ObjectID) -> BodyMeasurements {
        var measurements = BodyMeasurements()
        guard let data = scene.objects[bodyID]?.kind.meshData, let mesh = scene.meshes[data.meshID],
              let skin = data.skinBinding, let rig = scene.skeletons[skin.skeletonID],
              let bones = try? HumanBones(rig) else { return measurements }
        defer { withExtendedLifetime(mesh) {} }
        let rest = rig.restWorldMatrices()
        func point(_ id: JointID) -> SIMD3<Double>? { rest[id]?.transformPoint(.zero) }
        var result = [BodyFeature: Double]()
        if let shoulder = point(bones.left.upperArm), let elbow = point(bones.left.forearm),
           let wrist = point(bones.left.hand) {
            result[.upperArm] = simd_distance(shoulder, elbow)
            result[.forearm] = simd_distance(elbow, wrist)
        }
        if let knee = point(bones.left.shin) {
            let floor = mesh.bounds.transformed(by: scene.worldMatrix(objectID: bodyID)).min.y
            result[.knee] = knee.y - floor
        }
        // In a T-pose the arm continues through the shoulder band.
        // Include the blended shoulder seam, but not the free arm or hands.
        let trunk = Set([bones.hips, bones.spine, bones.chest, bones.left.shoulder, bones.right.shoulder].compactMap { $0 })
        let indices = Set(rig.joints.indices.filter { trunk.contains(rig.joints[$0].id) }.map { UInt16($0) })
        let span = height * (1 - head - 0.022 - legs)
        var lo = [BodyFeature: Double](), hi = lo
        var ends = [BodyFeature: SIMD2<UInt64>]()
        for vertex in mesh.vertices {
            let p = SIMD3<Double>(pgVec3d: vertex.position)
            let t = (p.y - height * legs) / span
            let band: BodyFeature
            switch t {
            case 0.79...0.89: band = .shoulders
            case 0.58...0.68: band = .chest
            case 0.26...0.36: band = .waist
            case -0.04...0.06: band = .hips
            default: continue
            }
            guard let pulls = skin.vertexWeights[vertex.id],
                  pulls.slots.contains(where: { pulls.share($0) >= 0.10 && indices.contains(pulls.joint($0)) }) else { continue }
            if p.x < (lo[band] ?? .infinity) {
                lo[band] = p.x
                ends[band, default: .zero].x = vertex.id
            }
            if p.x > (hi[band] ?? -.infinity) {
                hi[band] = p.x
                ends[band, default: .zero].y = vertex.id
            }
            if band != .shoulders {
                let depth: BodyFeature = band == .chest ? .chestDepth : band == .waist ? .waistDepth : .hipDepth
                lo[depth] = min(lo[depth] ?? p.z, p.z)
                hi[depth] = max(hi[depth] ?? p.z, p.z)
            }
        }
        for (band, left) in lo {
            if let right = hi[band], left < 0, right > 0 { result[band] = right - left }
        }
        measurements.metres = result
        measurements.endpoints = ends.filter { result[$0.key] != nil }
        return measurements
    }

    /// The native cut, trim and any sewn-in body strips share the wearer's
    /// local bind coordinates. Apply one continuous Z field to all of them.
    /// This keeps the original topology and coverage and avoids a new garment
    /// solve on every drag. Stored motion corrections belong to the new surface.
    func shapingProfile(_ scene: DocumentSnapshot, on bodyID: ObjectID) throws -> DocumentSnapshot {
        guard hasBodyProfile else { return scene }
        guard let skin = scene.objects[bodyID]?.kind.meshData?.skinBinding else {
            throw PolyCoreError.objectNotFound(bodyID)
        }
        let pelvis = height * legs, span = height * (1 - head - 0.022) - pelvis
        let half = min(height * 0.112 * width, span * 0.62)
        let depths = bodyProfile
        func smooth(_ t: Double) -> Double {
            let v = min(1, max(0, t))
            return v * v * (3 - 2 * v)
        }
        // Flat across each measured band. The transitions have zero slope
        // at both ends, so editing one span leaves the other two unchanged.
        func amount(_ t: Double) -> Double {
            let hips = smooth((t + 0.29) / 0.25)
            let waist = smooth((t - 0.06) / 0.20)
            let chest = smooth((t - 0.36) / 0.22)
            let neck = smooth((t - 0.68) / 0.25)
            return (hips - waist) * depths.z + (waist - chest) * depths.y + (chest - neck) * depths.x
        }
        var edits = [DocumentCommand]()
        for id in scene.objectOrder {
            guard let object = scene.objects[id], let data = object.kind.meshData,
                  id == bodyID || (object.parentID == bodyID && object.hair == nil
                        && data.skinBinding?.skeletonID == skin.skeletonID),
                  let mesh = scene.meshes[data.meshID] else { continue }
            try Task.checkCancellation()
            var changed = false
            let points = mesh.vertices.map { v -> SIMD3<Double> in
                var p = SIMD3<Double>(pgVec3d: v.position)
                let t = (p.y - pelvis) / span
                guard t > -0.29, t < 0.93 else { return p }
                let side = smooth((1.65 - abs(p.x) / half) / 0.75)
                let delta = 0.18 * amount(t) * side
                guard delta != 0 else { return p }
                p.z *= 1 + delta
                changed = true
                return p
            }
            if changed {
                edits.append(.replaceMesh(meshID: data.meshID, newMesh: try mesh.rebuildingWithPositions(points).get(),
                                          label: "Shape torso depth"))
            }
        }
        return try DocumentReducer.apply(command: .batch(commands: edits, label: "Shape body and clothing"),
                                         to: scene, selection: .init(), nextRevision: scene.revision).get().snapshot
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

    /// Vertex-to-surface samples in millimeters. Only the principal fabric
    /// counts towards the fit target. Trim can intentionally turn inward.
    public struct Clearance: Sendable, Equatable {
        /// Approximate garment regions by the dominant skin joint. The
        /// contact itself is measured on the posed cloth, in scene meters.
        public enum Region: String, CaseIterable, Sendable {
            case left = "Left sleeve", right = "Right sleeve", torso = "Torso", hem = "Hip / hem"
        }

        public struct Contact: Equatable, Sendable {
            public let frame: Int
            public let point: SIMD3<Double>
            public let gap: Double
        }

        public func lowest(_ region: Region, trim: Bool) -> Contact? {
            timeline.compactMap { (trim ? $0.trim : $0.fabric)[region] }.min { $0.gap < $1.gap }
        }

        public struct Frame: Equatable, Sendable {
            public let number, inside, tight, trimInside: Int
            public let minimum, trimMinimum: Double
            public fileprivate(set) var usedForFit: Bool
            public let fabric, trim: [Region: Contact]
        }
        public fileprivate(set) var timeline = [Frame]()
        public fileprivate(set) var bind, standing: Frame?

        // Only mark the additional peak frames after the original sweep.
        // Intervening counts must exclude every pose used by the solver.
        fileprivate mutating func includePeaks(_ peaks: Set<Int>) {
            for i in timeline.indices where !timeline[i].usedForFit && peaks.contains(timeline[i].number) {
                timeline[i].usedForFit = true
                betweenFrames -= 1
                betweenInside -= timeline[i].inside
                betweenTrimInside -= timeline[i].trimInside
            }
        }

        fileprivate func accepts(_ old: Self) -> Bool {
            func protected(_ a: Frame?, _ b: Frame?) -> Bool {
                guard let a, let b else { return a == nil && b == nil }
                return b.inside <= a.inside && b.trimInside <= a.trimInside
                    && b.minimum + 0.01 >= min(0, a.minimum) && b.trimMinimum + 0.01 >= min(0, a.trimMinimum)
            }
            return samples == old.samples && trimSamples == old.trimSamples
                && improves(old) && betweenInside <= old.betweenInside
                && trimMinimum + 0.01 >= old.trimMinimum && betweenTrimInside <= old.betweenTrimInside
                && protected(old.bind, bind) && protected(old.standing, standing)
                && zip(old.timeline, timeline).allSatisfy { a, b in
                    (a.inside > 0 || b.inside == 0) && (a.trimInside > 0 || b.trimInside == 0)
                }
        }
        public let ease: Double
        public fileprivate(set) var frames = 0, samples = 0, inside = 0, tight = 0
        public fileprivate(set) var trimSamples = 0, trimInside = 0
        public fileprivate(set) var trimMinimum = Double.infinity
        public fileprivate(set) var betweenFrames = 0, betweenInside = 0, betweenTrimInside = 0
        public fileprivate(set) var minimum = Double.infinity
        public fileprivate(set) var worstFrame = 0, worstStep = 0
        public fileprivate(set) var worstIsPose = false
        fileprivate var deficit = 0.0
        public static let target = 5.0

        fileprivate func improves(_ other: Self) -> Bool {
            // Never trade a deeper intersection for a better average, or
            // choose a fit that only moves problems from fabric into trim.
            // A jacket neckline can change its cut as ease changes. Keep
            // both the counts and their fractions comparable in that case.
            guard frames == other.frames, inside <= other.inside, tight <= other.tight, trimInside <= other.trimInside,
                  inside * other.samples <= other.inside * samples,
                  tight * other.samples <= other.tight * samples,
                  trimInside * other.trimSamples <= other.trimInside * trimSamples,
                  min(minimum, Self.target) + 0.001 >= min(other.minimum, Self.target) else { return false }
            return inside < other.inside || tight < other.tight || deficit < other.deficit - 0.001
        }
    }

    public struct FitReview: Sendable {
        public let current: Clearance
        public let proposal: Clearance?
        public let trials: Int
    }

    /// Rebuild from the recipe for each trial. Accepting a proposed fit
    /// changes just ease, so reopening and GLB delivery repeat the same fit.
    public func reviewFit() throws -> FitReview {
        guard motionFit == nil else {
            throw PolyCoreError.invalidOperation("Reset motion fit before comparing different cuts.")
        }
        let current = try measureFit()
        var best = current, trials = 1
        if current.tight > 0 {
            // A wider sleeve can intersect the torso as an arm lowers.
            // Try both directions, including a middle setting on each side.
            for ease in [fittings.ease / 2, (1 + fittings.ease) / 2, 0, 1] where ease != fittings.ease {
                try Task.checkCancellation()
                var candidate = self
                candidate.fittings.ease = ease
                let result = try candidate.measureFit()
                trials += 1
                if result.improves(best) { best = result }
                if best.tight == 0 { break }
            }
        }
        return FitReview(current: current, proposal: best == current ? nil : best, trials: trials)
    }

    /// Corrections are garment-local offsets, signed hundredths of a
    /// millimetre in vertex order. Never serialize faces, masks or weights.
    public struct MotionFit: Codable, Equatable, Sendable {
        fileprivate let surface: Data
        fileprivate let offsets: Data
        public let limitMM: Double
        public var amount = 1.0
        public fileprivate(set) var clip: HumanMove?

        var valid: Bool {
            surface.count == 32 && !offsets.isEmpty && offsets.count.isMultiple(of: 6)
                && offsets.count <= 180_000 && (2...16).contains(limitMM) && (0...1).contains(amount)
        }

        static func stamp(_ mesh: MeshHandle) -> Data {
            // Scene placement may change the final floating-point bits.
            // Check topology plus rest positions rounded to 0.01 mm.
            var hash = SHA256()
            hash.update(data: Data(MeshMotion.topology(of: mesh).utf8))
            var values = [Int32]()
            for vertex in mesh.vertices {
                let p = vertex.position
                for x in [p.x, p.y, p.z] { values.append(Int32((x * 100_000).rounded()).littleEndian) }
            }
            for face in mesh.faces { values.append(Int32(bitPattern: face.materialSlot).littleEndian) }
            values.withUnsafeBytes { hash.update(bufferPointer: $0) }
            return Data(hash.finalize())
        }

        fileprivate func moves(for mesh: MeshHandle) throws -> [SIMD3<Double>] {
            guard valid, surface == Self.stamp(mesh), offsets.count == mesh.vertexCount * 6 else {
                throw PolyCoreError.invalidOperation("The garment changed. Reset motion fit and fit again.")
            }
            return try offsets.withUnsafeBytes { bytes in
                func distance(_ i: Int) -> Double {
                    Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: Int16.self))) / 100_000
                }
                return try stride(from: 0, to: bytes.count, by: 6).map { i in
                    let d = SIMD3(distance(i), distance(i + 2), distance(i + 4))
                    guard simd_length(d) * 1000 <= limitMM + 0.001 else {
                        throw PolyCoreError.invalidOperation("A fabric offset exceeds its motion fit limit.")
                    }
                    return d * amount
                }
            }
        }
    }

    public struct MotionReview: Sendable {
        public let before, after: Clearance
        public let fit: MotionFit?
        public let moved: Int
        public let largestMM, averageMM: Double
        public fileprivate(set) var sourceFit: MotionFit? = nil
    }

    /// A different cut or set of body measurements requires a new set
    /// of offsets. Appearance, gestures and clips can reuse the same shell.
    public func sameCut(as old: Self) -> Bool {
        let f = fittings, g = old.fittings
        // A neutral chest setup adds weights without changing rest positions.
        // Keep the same fitted cut when the first controls are added or removed.
        let neutral = BreastDynamics.Shape()
        return (breastDynamics?.shape ?? neutral) == (old.breastDynamics?.shape ?? neutral)
            && f.outerwear == g.outerwear && f.ease == g.ease && f.sleeves == g.sleeves
            && f.shoulders == g.shoulders && f.chest == g.chest && f.waist == g.waist && f.hips == g.hips
            && controls.forearm == old.controls.forearm && controls.upperArm == old.controls.upperArm
            && controls.knee == old.controls.knee && height == old.height && width == old.width
            && head == old.head && legs == old.legs && detail == old.detail && hand == old.hand
            // The cut can meet a glove cuff and uses the lower face to
            // place the collar. Do not reuse offsets after a recut.
            && f.gloves == g.gloves && f.boots == g.boots && face == old.face && bodyProfile == old.bodyProfile
            && outfit == old.outfit && tone == old.tone && hemRoomMM == old.hemRoomMM
    }

    /// Move only the two inside rows of the turned lower edge. Keep the
    /// outside rim, fabric, binding, attached skin and coverage unchanged.
    func shapingHem(_ scene: DocumentSnapshot, on body: ObjectID) throws -> DocumentSnapshot {
        guard hemRoomMM > 0, fittings.outerwear != .none else { return scene }
        let (_, _, shell) = try outerShell(scene, body)
        let result = try shell.openingHem(limit: Double(hemRoomMM) / 1000, height: height)
        let command = DocumentCommand.replaceMesh(meshID: shell.mesh.meshID, newMesh: result, label: "Open inner hem")
        return try DocumentReducer.apply(command: command, to: scene, selection: .init(),
                                         nextRevision: scene.revision).get().snapshot
    }

    /// Correspondence between native garment materials and vertex indices.
    /// The body strips at openings must stay where the garment generator put them.
    private struct Shell {
        let mesh: MeshHandle
        let positions: [SIMD3<Double>]
        let indices: [UInt64: Int]
        let fabric, trim: Set<UInt64>
        let fixed: Set<Int>
        let neighbors: [[Int]]

        init(_ mesh: MeshHandle, slots: Int) throws {
            self.mesh = mesh
            positions = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
            let ids = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
            indices = ids
            var fabric = Set<UInt64>(), trim = Set<UInt64>(), fixed = Set<Int>()
            var links = Array(repeating: Set<Int>(), count: mesh.vertexCount)
            let corners = mesh.corners
            for face in mesh.faces {
                let start = Int(face.cornerStart), count = Int(face.cornerCount)
                for j in 0..<count {
                    let id = corners[start + j].vertexID
                    guard let i = ids[id], let n = ids[corners[start + (j + 1) % count].vertexID] else {
                        throw PolyCoreError.invalidOperation("A garment corner has no matching point.")
                    }
                    if Int(face.materialSlot) >= slots { fixed.insert(i); continue }
                    if face.materialSlot == 0 { fabric.insert(id) } else { trim.insert(id) }
                    links[i].insert(n)
                    links[n].insert(i)
                }
            }
            guard !fabric.isEmpty else { throw PolyCoreError.invalidOperation("No fabric found on the selected garment.") }
            self.fabric = fabric
            self.trim = trim.subtracting(fabric)
            self.fixed = fixed
            neighbors = links.map { $0.sorted() }
        }

        func openingHem(limit: Double, height: Double) throws -> MeshHandle {
            let unavailable = PolyCoreError.invalidOperation("Cannot isolate this lower fold. Keep the original hem.")
            // GarmentFit.finish constructs four connected strips. The open
            // inner edge has two neighbors along its loop and one across it.
            // Walk the lowest such loop without following jacket piping.
            let free = Set(trim.compactMap { indices[$0] }.filter { neighbors[$0].count == 3 })
            guard let low = free.min(by: { positions[$0].y < positions[$1].y }) else { throw unavailable }
            var ring: Set<Int> = [low], pending = [low]
            while let i = pending.popLast() {
                for j in neighbors[i] where free.contains(j) && ring.insert(j).inserted { pending.append(j) }
            }
            guard ring.count >= 6 else { throw unavailable }
            var moves = Array(repeating: SIMD3<Double>.zero, count: positions.count)
            var inner = Set<Int>()
            for i in ring {
                let inside = neighbors[i].filter { !ring.contains($0) }
                guard inside.count == 1, let turn = inside.first, inner.insert(turn).inserted,
                      !fixed.contains(i), !fixed.contains(turn),
                      positions[i].y - positions[low].y < height * 0.065,
                      neighbors[turn].count == 4 else { throw unavailable }
                let outside = neighbors[turn].filter { j in
                    j != i && !neighbors[j].contains(where: ring.contains)
                }
                guard outside.count == 1, let rim = outside.first,
                      trim.contains(mesh.vertices[turn].id), trim.contains(mesh.vertices[rim].id) else { throw unavailable }
                // Keep the roll's height and thickness. Never consume more
                // than a quarter of the local return, even on a narrow hem.
                var direction = positions[rim] - positions[turn]
                direction.y = 0
                let shift = direction * min(0.25, limit / max(1e-9, simd_length(direction)))
                moves[i] = shift
                moves[turn] = shift
            }
            for i in ring.union(inner) {
                for j in neighbors[i] where simd_distance(moves[i], moves[j]) >
                    0.36 * simd_distance(positions[i], positions[j]) + 0.00004 {
                    throw unavailable
                }
            }
            return try mesh.moving(to: zip(positions, moves).map(+)).get()
        }

        func adjusted(_ fit: MotionFit) throws -> MeshHandle {
            let moves = try fit.moves(for: mesh)
            var total = 0.0
            for i in moves.indices {
                total += simd_length(moves[i])
                if fixed.contains(i) && moves[i] != .zero {
                    throw PolyCoreError.invalidOperation("Motion fit cannot move attached skin.")
                }
                for j in neighbors[i] where j > i {
                    if simd_distance(moves[i], moves[j]) > 0.36 * simd_distance(positions[i], positions[j]) + 0.00004 {
                        throw PolyCoreError.invalidOperation("The requested fit stretches a seam too far.")
                    }
                }
            }
            guard total <= Double(fabric.count + trim.count) * 0.0025 else {
                throw PolyCoreError.invalidOperation("Motion fit would change too much of the garment.")
            }
            return try mesh.moving(to: zip(positions, moves).map(+)).get()
        }

        /// Resolve only triangles crossing the skin left by the existing
        /// coverage. Cache the local deformation derivative for each pose.
        struct WearPose {
            var grid: StudioSkinGrid
            let surface: MeshSurfaceIndex
            let points: [SIMD3<Double>]
            let axes: [Int: simd_double3x3]
            let incident: [Int: [SIMD3<Int>]]
        }

        func wearPose(worn: MeshHandle, triangles: [StudioTriangle],
                      surface: MeshSurfaceIndex, grid: StudioSkinGrid, place: simd_double4x4,
                      rig: SkeletonResource, solved: EvaluatedSkeleton, binding: MeshSkinBinding) throws -> WearPose {
            let back = place.inverse
            let matrices = rig.joints.map { bone -> simd_double4x4 in
                let bind = solved.place == nil ? bone.inverseBindMatrix : solved.jointInverseBindMatrices[bone.id] ?? bone.inverseBindMatrix
                return back * (solved.jointWorldMatrices[bone.id] ?? matrix_identity_double4x4) * bind * place
            }
            let motion = SkinningEvaluator.BoneMotion(matrices, dual: binding.useDualQuaternion)
            var points = positions
            var axes = [Int: simd_double3x3](), incident = [Int: [SIMD3<Int>]]()
            for v in worn.vertices {
                guard let i = indices[v.id] else { throw PolyCoreError.invalidOperation("Missing fitted point.") }
                points[i] = place.transformPoint(SIMD3(pgVec3d: v.position))
                guard let weights = binding.vertexWeights[v.id] else { continue }
                let zero = motion.move(.zero, weights)
                func axis(_ v: SIMD3<Double>) -> SIMD3<Double> {
                    place.transformDirection(motion.move(v, weights) - zero)
                }
                axes[i] = simd_double3x3(columns: (axis([1,0,0]), .zero, axis([0,0,1])))
            }
            for t in triangles {
                guard let a = indices[t.ids.x], let b = indices[t.ids.y], let c = indices[t.ids.z] else {
                    throw PolyCoreError.invalidOperation("Missing fitted triangle.")
                }
                let f = SIMD3(a,b,c)
                for i in [a,b,c] { incident[i, default: []].append(f) }
            }
            return WearPose(grid: grid, surface: surface, points: points, axes: axes, incident: incident)
        }

        func wearFit(_ active: Set<UInt64>, poses: inout [WearPose], limitMM: Double) throws -> MotionFit {
            // The contact solve cannot move trim or its shared boundary.
            // Preserve height, seam limits and orientation in every training pose.
            var moves = Array(repeating: SIMD3<Double>.zero, count: positions.count)
            let ids = mesh.vertices.map(\.id)
            let corners = mesh.corners
            var pinned = Set<UInt64>()
            for face in mesh.faces where face.materialSlot > 0 {
                let start = Int(face.cornerStart)
                for j in 0..<Int(face.cornerCount) { pinned.insert(corners[start+j].vertexID) }
            }
            let indices = ids.indices.filter { active.contains(ids[$0]) && !fixed.contains($0) && !pinned.contains(ids[$0]) }
            let axes: [SIMD3<Double>] = [[1,0,0],[-1,0,0],[0,0,1],[0,0,-1]]
            for step in [0.004, 0.003, 0.002, 0.001, 0.0005, 0.00025] {
                for i in indices {
                    try Task.checkCancellation()
                    let cap = min(limitMM, 14) / 1000
                    // Discourage solving a single frame at the expense of
                    // another. The final check still flags any regressions.
                    var limits = Array(repeating: 0, count: poses.count)
                    func cost(_ move: SIMD3<Double>, record: Bool = false) -> Double {
                        var score = 0.35 * simd_length_squared(move) * 1e6
                        for j in neighbors[i] {
                            let strain = simd_distance(move, moves[j]) / max(1e-8, simd_distance(positions[i], positions[j]))
                            if strain > (pinned.contains(ids[j]) ? 0.17 : 0.28) { return .infinity }
                            score += 50 * strain * strain
                        }
                        for n in poses.indices {
                            let points = poses[n].points, axes = poses[n].axes
                            func position(_ j: Int) -> SIMD3<Double> {
                                points[j] + (axes[j] ?? matrix_identity_double3x3) * (j == i ? move : moves[j])
                            }
                            let p = position(i)
                            if let hit = poses[n].surface.nearest(to: p, maxDistance: 0.03) {
                                let gap = simd_dot(p - hit.point, hit.normal) * 1000
                                score += 0.04 * pow(max(0, 1 - gap), 2)
                            }
                            var count = 0
                            for f in poses[n].incident[i] ?? [] {
                                let a = position(f.x), b = position(f.y), c = position(f.z)
                                let rest = simd_cross(points[f.y] - points[f.x], points[f.z] - points[f.x])
                                guard simd_dot(rest, simd_cross(b-a,c-a)) >= 0.6 * simd_length_squared(rest) else {
                                    return .infinity
                                }
                                var hit = false
                                poses[n].grid.crossings(StudioTriangle(a,b,c)) { _,_,extent in
                                    if !hit { count += 1 }
                                    score += (hit ? 1 : 18) + extent * 1000
                                    hit = true
                                }
                            }
                            if record { limits[n] = count }
                            else if count > limits[n] { score += 70 * Double(count - limits[n]) }
                        }
                        return score
                    }
                    let center = moves[i]
                    var best = cost(center, record: true)
                    for axis in axes {
                        let next = center + step * axis
                        guard simd_length(next) <= cap else { continue }
                        let trial = cost(next)
                        if trial < best {
                            moves[i] = next
                            best = trial
                        }
                    }
                }
            }
            return packed(moves, limitMM: limitMM)
        }

        // Transport a small displacement between the posed and bind spaces.
        // Limit spatial changes across each edge to avoid spikes at contacts.
        func fit(_ contacts: [UInt64: SIMD3<Double>], limitMM: Double,
                 trimScale: [UInt64: Double] = [:]) -> MotionFit {
            var goals = Array(repeating: SIMD3<Double>.zero, count: positions.count)
            let cap = limitMM * 0.001
            for (id, delta) in contacts {
                guard let i = indices[id], !fixed.contains(i) else { continue }
                goals[i] = delta * min(1, cap / max(1e-8, simd_length(delta)))
            }
            var moves = goals
            for _ in 0..<3 {
                let previous = moves
                for i in moves.indices where !fixed.contains(i) && !neighbors[i].isEmpty {
                    let smoothed = neighbors[i].reduce(SIMD3<Double>.zero) { $0 + previous[$1] } / Double(neighbors[i].count)
                    let keep = goals[i] == .zero ? 0.35 : 0.65
                    moves[i] = goals[i] * keep + smoothed * (1 - keep)
                }
            }
            for (id, factor) in trimScale {
                if let i = indices[id] { moves[i] *= factor }
            }
            project(&moves)
            return packed(moves, limitMM: limitMM)
        }

        // Posed samples have different local derivatives at the shoulder,
        // elbow and cuff. Evaluate trial moves against each posed surface.
        struct Contact {
            let surface: MeshSurfaceIndex
            var origin: SIMD3<Double>
            let jacobian: simd_double3x3
            let fabric: Bool
            var pose = false
            var savedMM = 0.0
        }

        func refined(_ samples: [[Contact]], initial: [SIMD3<Double>], limitMM: Double) throws -> MotionFit {
            let cap = limitMM / 1000
            var moves = initial
            let active = samples.indices.filter { i in
                guard !fixed.contains(i) else { return false }
                return samples[i].contains { s in
                    let point = s.origin + s.jacobian * initial[i]
                    guard let hit = s.surface.nearest(to: point) else { return false }
                    return simd_dot(point - hit.point, hit.normal) < 0 || hit.distance < 0.0075
                }
            }
            // Pattern search in bind space. Score in mm, balancing the peak,
            // repeated contacts and drift from the saved cut. Reproject edges
            // at each step and quantize only the final absolute displacement.
            let axes: [SIMD3<Double>] = [[1,0,0],[0,1,0],[0,0,1]]
            for step in [0.006, 0.004, 0.002, 0.001, 0.0005] {
                for _ in 0..<3 {
                    try Task.checkCancellation()
                    for i in active {
                        func penalty(_ move: SIMD3<Double>) -> Double {
                            var sum = 0.0, peak = 0.0
                            for sample in samples[i] {
                                let p = sample.origin + sample.jacobian * move
                                guard let hit = sample.surface.nearest(to: p) else { return .infinity }
                                var gap = (simd_dot(p - hit.point, hit.normal) < 0 ? -1.0 : 1.0) * hit.distance * 1000
                                // At a crease a different nearest triangle can reverse the sign.
                                // Do not reward a crossing that the actual displacement cannot reach.
                                if sample.savedMM < 0 && gap > 0 {
                                    let reach = simd_length(sample.jacobian * (move - initial[i])) * 1000
                                    if reach + 0.1 < gap - sample.savedMM { gap = -gap }
                                }
                                let depth = max(0, (sample.fabric ? 7.5 : 2.0) - gap)
                                peak = max(peak, depth)
                                sum += depth * depth + (gap < 0.3 ? 90 : 0)
                                if gap < 5.15 && sample.fabric { sum += 28 }
                                if sample.pose { sum += depth * depth * 1.5 + (gap < 0.3 ? 150 : 0) }
                            }
                            let drift = simd_distance_squared(initial[i], move) * 1e6
                            return sum / Double(samples[i].count) + 0.35 * peak * peak + 0.035 * drift
                        }
                        let center = moves[i]
                        var best = penalty(center)
                        for axis in axes {
                            for delta in [-step, step] {
                                var trial = center + axis * delta
                                trial *= min(1, cap / max(1e-8, simd_length(trial)))
                                let cost = penalty(trial)
                                if cost < best {
                                    best = cost
                                    moves[i] = trial
                                }
                            }
                        }
                    }
                    let last = moves
                    for i in moves.indices where !fixed.contains(i) && !neighbors[i].isEmpty {
                        let mean = neighbors[i].reduce(SIMD3<Double>.zero) { $0 + last[$1] } / Double(neighbors[i].count)
                        let mix = 0.08
                        moves[i] += mix * (mean - last[i])
                    }
                    project(&moves)
                }
            }
            // If a cuff crosses the wrist or a standing contact worsens, pin
            // that point to the saved cut during subsequent seam projections.
            var locked = Set<Int>()
            for _ in 0..<4 {
                for i in moves.indices where !locked.contains(i) {
                    for s in samples[i] where s.pose || !s.fabric {
                        let p = s.origin + s.jacobian * moves[i]
                        guard let hit = s.surface.nearest(to: p) else { continue }
                        let gap = (simd_dot(p - hit.point, hit.normal) < 0 ? -1000.0 : 1000.0) * hit.distance
                        if gap < min(-0.01, s.savedMM) {
                            moves[i] = initial[i]
                            locked.insert(i)
                            break
                        }
                    }
                }
                project(&moves, locked: locked)
            }
            return packed(moves, limitMM: limitMM)
        }

        private func project(_ moves: inout [SIMD3<Double>], locked: Set<Int> = []) {
            let fixed = self.fixed.union(locked)
            for _ in 0..<32 {
                var changed = false
                for i in moves.indices {
                    for j in neighbors[i] where j > i {
                        let delta = moves[i] - moves[j], length = simd_length(delta)
                        let bound = 0.31 * simd_distance(positions[i], positions[j])
                        guard length > bound + 0.000001 else { continue }
                        let excess = delta * (1 - bound / length)
                        if !fixed.contains(i) { moves[i] -= excess * (fixed.contains(j) ? 1 : 0.5) }
                        if !fixed.contains(j) { moves[j] += excess * (fixed.contains(i) ? 1 : 0.5) }
                        changed = true
                    }
                }
                if !changed { break }
            }
        }

        fileprivate func packed(_ moves: [SIMD3<Double>], limitMM: Double) -> MotionFit {
            var words = [Int16]()
            for v in moves {
                for x in [v.x, v.y, v.z] {
                    // A pinned hundredth of a millimeter may round-trip a
                    // few ulps below its integer. Preserve that exact word.
                    let scaled = x * 100_000
                    let integer = abs(scaled - scaled.rounded()) < 1e-8 ? scaled.rounded() : scaled
                    words.append(Int16(integer).littleEndian)
                }
            }
            return MotionFit(surface: MotionFit.stamp(mesh), offsets: words.withUnsafeBytes { Data($0) }, limitMM: limitMM)
        }
    }


    private func fitKey(_ fit: MotionFit, on shell: Shell) throws -> ShapeKey? {
        let moves = try fit.moves(for: shell.mesh)
        var deltas = [UInt64: SIMD3<Double>]()
        for (key, i) in shell.indices where moves[i] != .zero { deltas[key] = moves[i] }
        guard !deltas.isEmpty else { return nil }
        return ShapeKey(name: "Studio fit " + motion.title, vertexDeltas: deltas)
    }

    /// A clip-only fit is a local additive garment morph. Keep the original bind
    /// mesh (including all trim), standing pose and secondary clips untouched.
    func animateFit(_ scene: inout DocumentSnapshot, on body: ObjectID, clipID: ClipID) throws {
        guard let fit = motionFit, fit.clip == motion else { return }
        let (id, _, shell) = try outerShell(scene, body)
        guard let clip = scene.clips[clipID], let data = scene.objects[id]?.kind.meshData else {
            throw PolyCoreError.invalidOperation("Missing motion or fitted surface.")
        }
        guard let key = try fitKey(fit, on: shell) else { return }
        let path = AnimatedPath(id.rawValue, .shapeWeight, element: key.id.rawValue)
        let end = clip.terminalKeyFrame ?? clip.endFrame
        let keys = [clip.startFrame, end].map {
            Keyframe(tick: clip.tick(atFrame: $0), value: .scalar(1), interpolation: .linear)
        }
        var animation = scene.propertyAnimation ?? .init()
        animation.curves.append(.init(clipID: clip.id, target: path, keys: keys))
        let command = DocumentCommand.batch(commands: [
            .setShapeKeys(objectID: id, keys: data.shapeKeys + [key], label: "Fit garment in motion"),
            .setPropertyAnimation(animation)
        ], label: "Apply clip fit")
        scene = try DocumentReducer.apply(command: command, to: scene, selection: .init(),
                                          nextRevision: scene.revision).get().snapshot
    }

    public struct WearReview: Sendable {
        public struct Sample: Sendable {
            public fileprivate(set) var fabric = 0, trim = 0, near = 0
            public fileprivate(set) var arm = 0
            public fileprivate(set) var exposed = 0, lengthMM = 0.0
            public var crossed: Int { fabric + trim }
            public fileprivate(set) var focus: SIMD3<Double>?
            public fileprivate(set) var angle = 0
        }
        public struct Frame: Sendable {
            public let number: Int
            public let before, after: Sample
            public var worse: Bool {
                after.arm > before.arm || after.exposed > before.exposed
                    || after.fabric > before.fabric || after.trim > before.trim
            }
        }
        public let rows: [Frame]
        public let last: Int
        public let fit: MotionFit?
        public let moved: Int
        public let maximumMM: Double
        public let trimMM: Double
        public let training: [Int]
        public var peak: Frame { rows.max { $0.before.crossed < $1.before.crossed }! }
        public var exposedPeak: Frame { rows.max { $0.before.exposed < $1.before.exposed }! }
        public var warnings: [Frame] { rows.filter(\.worse) }
    }

    // A strict crossing of the dressed body is still often occluded by the
    // forearm or the cuff. Sample either side of its projected intersection.
    // Require a reversal of the frontmost skin and cloth depths close to
    // that intersection. These are inspection hints, never a pixel count.
    private static func sightline(_ point: SIMD3<Double>, _ tangent: SIMD3<Double>,
                                  skin: MeshSurfaceIndex, cloth: MeshSurfaceIndex) -> Int? {
        for angle in [0, 45, -45, 90, -90, 180, 135, -135] {
            let theta = Double(angle) * .pi / 180
            let axis = simd_normalize(SIMD3(sin(theta), 0.08, cos(theta)))
            let across = simd_cross(axis, tangent)
            guard simd_length_squared(across) > 1e-28 else { continue }
            let d = simd_normalize(across) * 0.00045
            func gap(_ origin: SIMD3<Double>) -> Double? {
                guard let a = skin.raycast(origin: origin, direction: -axis),
                      let b = cloth.raycast(origin: origin, direction: -axis),
                      abs(a.distance - 3) < 0.005, abs(b.distance - 3) < 0.005 else { return nil }
                return a.distance - b.distance
            }
            let eye = point + 3 * axis
            if let a = gap(eye - d), let b = gap(eye + d), min(a,b) < -0.00002, max(a,b) > 0.00002 {
                return angle
            }
        }
        return nil
    }

    public func reviewWear(model: Preview, limitMM: Double, allFrames: Bool,
                           progress: @Sendable (Int, Int) -> Void = { _,_ in }) throws -> WearReview {
        guard motionFit == nil, (2...16).contains(limitMM) else {
            throw PolyCoreError.invalidOperation("Reset the outerwear fit first and choose a limit of 2 to 16 mm.")
        }
        var cache = model
        let source = try cache.prepare(self, animated: true)
        return try scanWear(source, limitMM: limitMM, allFrames: allFrames, progress: progress)
    }

    /// Measure two independently animated skins and garments. Include the
    /// existing clip morph on both, without training another garment fit.
    public func reviewArm(model: Preview, adjustment: ArmAdjustment, last: Int,
                          progress: @Sendable (Int, Int) -> Void = { _,_ in }) throws -> WearReview {
        let trial = try adjustingArm(adjustment, last: last)
        guard trial != self else { throw PolyCoreError.invalidOperation("Adjust the arm or wrist first.") }
        var cache = model
        func pass(_ value: Self, offset: Int) throws -> WearReview {
            let source = try cache.prepare(value, animated: true)
            guard source.clipID.flatMap({ source.scene.clips[$0]?.endFrame }) == last else {
                throw PolyCoreError.invalidOperation("The clip length changed. Reopen arm clearance.")
            }
            return try value.scanWear(source, limitMM: nil, allFrames: true, left: adjustment.left) { done, count in
                progress(offset + done, 2 * count)
            }
        }
        let a = try pass(self, offset: 0)
        try Task.checkCancellation()
        let b = try pass(trial, offset: last + 1)
        let rows = zip(a.rows, b.rows).map { WearReview.Frame(number: $0.number, before: $0.before, after: $1.before) }
        return WearReview(rows: rows, last: last, fit: nil, moved: 0, maximumMM: 0, trimMM: 0, training: [])
    }

    /// Compare actual fitted surfaces at one scrubbed frame. No training or
    /// full clip scan. The other preview reuses the unadjusted standing cut.
    public func compareHem(in source: Preview.FrameSource, model: Preview, frame: Int,
                           original: Int, adjusted: Int) throws -> WearReview.Frame {
        guard let clip = source.clipID.flatMap({ source.scene.clips[$0] }),
              (0...clip.endFrame).contains(frame), motionFit == nil,
              hemRoomMM == original || hemRoomMM == adjusted else {
            throw PolyCoreError.invalidOperation("Select a frame on the unfitted outerwear.")
        }
        var cache = model
        func sample(_ amount: Int) throws -> WearReview.Sample {
            var other = self
            other.hemRoomMM = amount
            let value = amount == hemRoomMM ? source : try cache.prepare(other, animated: true)
            let result = try other.scanWear(value, limitMM: nil, allFrames: false, only: frame) { _,_ in }
            guard let item = result.rows.first else { throw PolyCoreError.invalidOperation("No hem sample.") }
            return item.before
        }
        let before = try sample(original)
        let after = original == adjusted ? before : try sample(adjusted)
        return .init(number: frame, before: before, after: after)
    }

    private func scanWear(_ source: Preview.FrameSource, limitMM: Double?, allFrames: Bool, left: Bool? = nil,
                          only: Int? = nil,
                          progress: @Sendable (Int, Int) -> Void) throws -> WearReview {
        let scene = source.scene, body = source.bodyID
        guard let rig = scene.skeletons[source.skeletonID], let clip = source.clipID.flatMap({ scene.clips[$0] }),
              let data = scene.objects[body]?.kind.meshData, let base = scene.meshes[data.meshID],
              clip.startFrame == 0, clip.endFrame > 0 else {
            throw PolyCoreError.invalidOperation("Choose an animated Studio figure.")
        }
        let (id, binding, shell) = try outerShell(scene, body)
        guard let garment = scene.objects[id]?.garment, let cloth = scene.objects[id]?.kind.meshData else {
            throw PolyCoreError.invalidOperation("Missing outerwear.")
        }
        // Evaluate the existing Hide Part groups on the rest cage, exactly
        // where the renderer fixes coverage before bending. Never change them.
        let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, frame: 0)
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
        guard let matrix = worlds[body], data.modifiers.filter(\.enabled).allSatisfy({
            if case .hide? = $0.kind.shaping, case .group? = $0.reach?.source { return true }
            return false
        }) else { throw PolyCoreError.invalidOperation("This skin stack cannot be checked in Wardrobe.") }
        let context = ModifierStackEvaluator.sceneContext(snapshot: scene, host: body, data: data,
                                                          world: matrix, matrices: worlds, seconds: 0)
        let cut = ModifierStackEvaluator.evaluate(baseMesh: base, modifiers: data.modifiers,
                                                  sceneContext: context, documentID: scene.documentID)
        guard cut.isValid, cut.allDiagnostics.isEmpty else { throw PolyCoreError.invalidOperation("Could not evaluate skin coverage.") }
        var armVertices = Set<UInt64>()
        var wrist: JointID?
        if let left {
            let side = try HumanBones(rig).side(isLeft: left)
            wrist = side.hand
            // The rig's roll helper is a child of the forearm alongside
            // the hand. Its skin participates even at zero wrist roll.
            let bones = Set([side.forearm, side.hand] + side.fingers.map(\.0))
            let indices = Set(rig.joints.indices.filter {
                let joint = rig.joints[$0]
                return joint.parentJointID == side.forearm || bones.contains(joint.id)
            })
            guard let weights = data.skinBinding?.vertexWeights else {
                throw PolyCoreError.invalidOperation("Missing arm weights.")
            }
            for (id, w) in weights {
                var share: Float = 0
                for i in w.slots where indices.contains(Int(w.joint(i))) { share += w.share(i) }
                if share >= 0.5 { armVertices.insert(id) }
            }
            guard !armVertices.isEmpty else { throw PolyCoreError.invalidOperation("Missing forearm and hand skin.") }
        }
        let last = clip.endFrame
        let sample = StudioClothingRange.Coverage.sampled.frames(in: self, anchor: last / 2, last: last)
        let training = limitMM == nil ? [] : (sample.count <= 13 ? sample : (0...12).map { last * $0 / 12 })
        let checks = only.map { [$0] } ?? (allFrames ? Array(0...last) : training)
        let total = training.count + checks.count
        var touched = Set<UInt64>(), poses = [Shell.WearPose]()
        var candidate: MotionFit?
        var adjusted: ShapeKey?
        var rows = [WearReview.Frame]()
        progress(0, total)
        for (step, frame) in (training + checks).enumerated() {
            try Task.checkCancellation()
            let learning = step < training.count
            if step == training.count, let limitMM {
                let fit = try shell.wearFit(touched, poses: &poses, limitMM: limitMM)
                candidate = fit
                poses.removeAll()
                // Validate the constraints, then evaluate the same additive
                // morph as playback. Moving the bind cage first can flip a
                // quad diagonal when skinning splits a folded face.
                _ = try shell.adjusted(fit)
                adjusted = try fitKey(fit, on: shell)
                adjusted?.weight = 1
            }
            let evaluation = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, frame: frame)
            let pose = evaluation.pose
            let w = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            guard !evaluation.hasErrors, let bodyWorld = w[body], let place = w[id] else {
                throw PolyCoreError.invalidOperation("Failed to sample the dressed figure.")
            }
            let solved = try SkinningEvaluator.checkedSkeleton(rig, pose: pose, objectWorldMatrices: w, curves: scene.rigCurves)
            func bend(_ mesh: MeshHandle, _ m: simd_double4x4, _ data: MeshObjectData, trial: ShapeKey? = nil) -> MeshHandle {
                var keys = data.shownShapeKeys()
                if let trial { keys.append(trial) }
                return SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: m, shapeKeys: keys,
                                             skinBinding: data.skinBinding, evaluatedSkeleton: solved, pose: pose, skeleton: rig)
            }
            let skin = bend(cut.mesh, bodyWorld, data)
            let index = try skin.makeSurfaceIndex(targetToSource: bodyWorld, documentID: scene.documentID).get()
            var grid = try StudioSkinGrid(skin, world: bodyWorld)
            var affected = Set<UInt64>()
            func inspect(_ trial: ShapeKey? = nil) throws -> WearReview.Sample {
                var sample = WearReview.Sample()
                let worn = bend(shell.mesh, place, cloth, trial: trial)
                defer { withExtendedLifetime(worn) {} }
                let outer = learning ? nil : try worn.makeSurfaceIndex(targetToSource: place, documentID: scene.documentID).get()
                // Prefer the cluster with the most exposed contacts. A single
                // long collar crossing can otherwise steal focus from a cuff.
                var density = [SIMD3<Int>: Int]()
                var bestCount = 0, bestLength = 0.0
                let triangles = try StudioTriangle.triangles(worn, world: place, slots: garment.tints.count)
                for t in triangles {
                    var crossed = false, exposed = false, arm = false
                    grid.crossings(t) { other, point, extent in
                        if wrist != nil && (armVertices.contains(other.ids.x) || armVertices.contains(other.ids.y)
                                            || armVertices.contains(other.ids.z)) { arm = true }
                        crossed = true
                        sample.lengthMM += 1000 * extent
                        if let outer {
                            let line = simd_cross(simd_cross(t.b-t.a,t.c-t.a), simd_cross(other.b-other.a,other.c-other.a))
                            let angle = Self.sightline(point, line, skin: index, cloth: outer)
                            if angle != nil { exposed = true }
                            let cell = SIMD3<Int>((point / (height * 0.05)).rounded(.toNearestOrAwayFromZero))
                            if angle != nil { density[cell, default: 0] += 1 }
                            let count = angle == nil ? 0 : density[cell, default: 0]
                            if count > bestCount || (count == bestCount && extent > bestLength) {
                                bestCount = count
                                bestLength = extent
                                sample.focus = point
                                sample.angle = angle ?? (point.z < 0 ? 180 : 0)
                            }
                        }
                    }
                    guard crossed else { continue }
                    if t.slot == 0 { sample.fabric += 1 } else { sample.trim += 1 }
                    if arm { sample.arm += 1 }
                    if exposed { sample.exposed += 1 }
                    if learning { for j in 0..<3 { affected.insert(t.ids[j]) } }
                }
                if learning {
                    touched.formUnion(affected)
                    poses.append(try shell.wearPose(worn: worn, triangles: triangles, surface: index, grid: grid,
                                                    place: place, rig: rig, solved: solved, binding: binding))
                } else {
                    for v in worn.vertices where shell.fabric.contains(v.id) || shell.trim.contains(v.id) {
                        let p = place.transformPoint(SIMD3(pgVec3d: v.position))
                        if let hit = index.nearest(to: p, maxDistance: 0.005),
                           hit.distance < 0.005, simd_dot(p - hit.point, hit.normal) >= 0 { sample.near += 1 }
                    }
                }
                if let wrist {
                    guard let hand = solved.jointWorldMatrices[wrist] else {
                        throw PolyCoreError.invalidOperation("Missing evaluated wrist.")
                    }
                    sample.focus = hand.transformPoint(.zero)
                }
                return sample
            }
            let before = try inspect()
            if let adjusted {
                try Task.checkCancellation()
                rows.append(.init(number: frame, before: before, after: try inspect(adjusted)))
            } else if !learning {
                rows.append(.init(number: frame, before: before, after: before))
            }
            progress(step + 1, total)
        }
        if limitMM == nil {
            return WearReview(rows: rows, last: last, fit: nil, moved: 0, maximumMM: 0, trimMM: 0, training: [])
        }
        guard var fit = candidate else { throw PolyCoreError.invalidOperation("No frames to check.") }
        fit.clip = motion
        let lengths = try fit.moves(for: shell.mesh).map { simd_length($0) * 1000 }
        let trim = shell.trim.compactMap { shell.indices[$0].map { lengths[$0] } }.max() ?? 0
        func totalOf(_ score: (WearReview.Sample) -> Int) -> Int {
            rows.reduce(0) { $0 + score($1.after) - score($1.before) }
        }
        let better = totalOf(\.crossed) < 0 && totalOf(\.exposed) <= 0 && totalOf(\.trim) <= 0
        return WearReview(rows: rows, last: last, fit: better ? fit : nil,
                          moved: lengths.filter { $0 > 0 }.count, maximumMM: lengths.max() ?? 0,
                          trimMM: trim, training: training)
    }

    func fitCommands(in scene: DocumentSnapshot, on body: ObjectID) throws -> [DocumentCommand] {
        guard hasGarmentFit else { return [] }
        return try garments.compactMap { garment in
            guard let fit = self[fit: garment.kind] else { return nil }
            guard let id = scene.garments(on: body).first(where: { scene.objects[$0]?.garment?.kind == garment.kind }),
                  let meshID = scene.objects[id]?.kind.meshData?.meshID, let mesh = scene.meshes[meshID] else {
                throw PolyCoreError.invalidOperation("Missing garment for the saved fit.")
            }
            let shell = try Shell(mesh, slots: garment.tints.count)
            // Recipe loading builds a standing figure to validate the cut.
            // Validate clip offsets there too, but never move the base mesh.
            let corrected = try shell.adjusted(fit)
            guard fit.clip == nil else { return nil }
            return .replaceMesh(meshID: meshID, newMesh: corrected, label: "Fit " + garment.kind.title)
        }
    }

    func fitAdjustment(_ fit: MotionFit, scene: DocumentSnapshot, body: ObjectID) throws -> DocumentCommand {
        let (_, _, shell) = try outerShell(scene, body)
        return .replaceMesh(meshID: shell.mesh.meshID, newMesh: try shell.adjusted(fit), label: "Fit clothing through motion")
    }

    private func outerShell(_ scene: DocumentSnapshot, _ body: ObjectID) throws -> (ObjectID, MeshSkinBinding, Shell) {
        guard let id = scene.garments(on: body).first(where: {
            scene.objects[$0]?.garment?.kind == .shirt || scene.objects[$0]?.garment?.kind == .jacket
        }), let garment = scene.objects[id]?.garment, let data = scene.objects[id]?.kind.meshData,
              let binding = data.skinBinding, let mesh = scene.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Choose a shirt, blouse or jacket.")
        }
        return (id, binding, try Shell(mesh, slots: garment.tints.count))
    }

    /// Fit only from the original sparse samples. Judge the rebuilt garment
    /// independently on every playable frame, including the intervening poses.
    /// For an already fitted garment, measure the saved offsets at the
    /// current strength against the uncorrected garment, without refitting.
    public func reviewMotion(limitMM: Double) throws -> MotionReview {
        guard motionFit?.clip == nil else { throw PolyCoreError.invalidOperation("Reset the clip fit first.") }
        guard (2...16).contains(limitMM) else { throw PolyCoreError.invalidOperation("Choose a limit of 2 to 16 mm.") }
        var base = self
        base.motionFit = nil
        let made = try base.make(), (_, _, shell) = try base.outerShell(made.scene, made.bodyID)
        var contacts = [UInt64: SIMD3<Double>]()
        if let fit = motionFit {
            let lengths = try fit.moves(for: shell.mesh).map { simd_length($0) * 1000 }
            let before = try base.scan(made, allFrames: true, collect: false, contacts: &contacts)
            let after = try measureFit(allFrames: true)
            return MotionReview(before: before, after: after, fit: fit,
                                moved: lengths.filter { $0 > 0 }.count, largestMM: lengths.max() ?? 0,
                                averageMM: lengths.reduce(0, +) / Double(shell.fabric.count + shell.trim.count))
        }
        var trimGaps = [Int: [UInt64: Double]]()
        _ = try base.scan(made, allFrames: false, collect: true, contacts: &contacts, trimSample: { frame, id, gap in
            trimGaps[frame, default: [:]][id] = gap
        })
        let first = shell.fit(contacts, limitMM: limitMM)
        var candidate = base
        candidate.motionFit = first
        // Re-evaluate the bent garment. Its nearest surface can change at
        // a crease. Accumulate the residual in the original bind space.
        contacts.removeAll(keepingCapacity: true)
        _ = try candidate.scan(candidate.make(), allFrames: false, collect: true, contacts: &contacts)
        let delta = try first.moves(for: shell.mesh)
        for (id, i) in shell.indices where delta[i] != .zero { contacts[id, default: .zero] += delta[i] }
        var fit = shell.fit(contacts, limitMM: limitMM)
        candidate.motionFit = fit
        // Pulling a cuff away from the torso can push its other side into
        // the wrist. Where a trim point crossed the skin in any fitting
        // pose, use at most 65% of its previous gap, then constrain seams
        // again. The intervening clip frames remain independent checks.
        var scale = [UInt64: Double]()
        _ = try candidate.scan(candidate.make(), allFrames: false, collect: false, contacts: &contacts, trimSample: { frame, id, gap in
            guard gap < -0.01, let old = trimGaps[frame]?[id], old >= -0.01 else { return }
            scale[id] = min(scale[id] ?? 1, 0.65 * max(0, old) / (old - gap))
        })
        if !scale.isEmpty {
            fit = shell.fit(contacts, limitMM: limitMM, trimScale: scale)
            candidate.motionFit = fit
        }
        let before = try base.scan(made, allFrames: true, collect: false, contacts: &contacts)
        let after = try candidate.measureFit(allFrames: true)
        let lengths = try fit.moves(for: shell.mesh).map { simd_length($0) * 1000 }
        return MotionReview(before: before, after: after, fit: after.accepts(before) ? fit : nil,
                            moved: lengths.filter { $0 > 0 }.count, largestMM: lengths.max() ?? 0,
                            averageMM: lengths.reduce(0, +) / Double(shell.fabric.count + shell.trim.count))
    }

    /// Replace the saved offsets in a single transaction. Train on the
    /// standard samples plus the saved garment's deepest fabric and trim
    /// frames. Compare both meshes on the same full clip and control poses.
    public func refineMotion() throws -> MotionReview {
        guard let old = motionFit, old.clip == nil else { throw PolyCoreError.invalidOperation("Apply a motion fit before refining it.") }
        var base = self
        base.motionFit = nil
        let made = try base.make(), (_, _, shell) = try base.outerShell(made.scene, made.bodyID)
        let initial = try old.moves(for: shell.mesh)
        var unused = [UInt64: SIMD3<Double>]()
        var before = try base.scan(made, allFrames: true, collect: false, contacts: &unused, applying: old)
        var peaks: Set<Int> = [before.worstFrame]
        if before.trimSamples > 0, let trim = before.timeline.min(by: { $0.trimMinimum < $1.trimMinimum }) {
            peaks.insert(trim.number)
        }
        before.includePeaks(peaks)
        let fit = try base.refinement(made, shell: shell, old: old, initial: initial, limit: old.limitMM, peaks: peaks)
        let after = try base.scan(made, allFrames: true, collect: false, contacts: &unused, applying: fit, extra: peaks)
        let lengths = try fit.moves(for: shell.mesh).map { simd_length($0) * 1000 }
        return MotionReview(before: before, after: after, fit: after.accepts(before) ? fit : nil,
                            moved: lengths.filter { $0 > 0 }.count, largestMM: lengths.max() ?? 0,
                            averageMM: lengths.reduce(0, +) / Double(shell.fabric.count + shell.trim.count), sourceFit: old)
    }

    private func refinement(_ made: Result, shell: Shell, old: MotionFit, initial: [SIMD3<Double>], limit: Double,
                            peaks: Set<Int>) throws -> MotionFit {
        var samples = Array(repeating: [Shell.Contact](), count: shell.positions.count)
        var unused = [UInt64: SIMD3<Double>]()
        _ = try scan(made, allFrames: false, collect: false, contacts: &unused, applying: old, extra: peaks, training: { i, sample in
            var entry = sample
            entry.origin -= sample.jacobian * initial[i]
            samples[i].append(entry)
        })
        guard let id = made.scene.objects[made.bodyID]?.kind.meshData?.meshID,
              let body = made.scene.meshes[id] else { throw PolyCoreError.invalidOperation("Missing rest body.") }
        let bind = try body.makeSurfaceIndex().get()
        for id in shell.fabric.union(shell.trim) {
            guard let i = shell.indices[id], let hit = bind.nearest(to: shell.positions[i]) else { continue }
            let gap = (simd_dot(shell.positions[i] - hit.point, hit.normal) < 0 ? -1000.0 : 1000.0) * hit.distance
            // The bind mesh may have a deliberately narrow cut near the hem.
            if gap < 16 + Clearance.target {
                samples[i].append(.init(surface: bind, origin: shell.positions[i], jacobian: matrix_identity_double3x3,
                                        fabric: shell.fabric.contains(id) && gap >= Clearance.target))
            }
        }
        return try shell.refined(samples, initial: initial, limitMM: limit)
    }

    public func measureFit(allFrames: Bool = false) throws -> Clearance {
        guard fittings.outerwear != .none else { throw PolyCoreError.invalidOperation("Choose a shirt, blouse or jacket.") }
        var unused = [UInt64: SIMD3<Double>]()
        return try scan(make(), allFrames: allFrames, collect: false, contacts: &unused)
    }

    private func scan(_ made: Result, allFrames: Bool, collect: Bool, contacts: inout [UInt64: SIMD3<Double>],
                      applying: MotionFit? = nil, extra: Set<Int> = [],
                      training: ((Int, Shell.Contact) -> Void)? = nil,
                      trimSample: ((Int, UInt64, Double) -> Void)? = nil) throws -> Clearance {
        var scene = made.scene
        if let applying {
            let command = try fitAdjustment(applying, scene: scene, body: made.bodyID)
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init(),
                                              nextRevision: scene.revision).get().snapshot
        }
        guard let rig = scene.skeletons[made.skeletonID], let clip = made.clipID.flatMap({ scene.clips[$0] }) else {
            throw PolyCoreError.invalidOperation("Missing garment motion.")
        }
        let (clothID, binding, shell) = try outerShell(scene, made.bodyID)
        let fabric = shell.fabric, trim = shell.trim
        var regions = [UInt64: Clearance.Region]()
        if allFrames {
            let bones = try HumanBones(rig)
            let parents = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.parentJointID) })
            func region(_ joint: JointID) -> Clearance.Region {
                var id: JointID? = joint
                while let current = id {
                    if current == bones.left.upperArm || current == bones.left.shoulder { return .left }
                    if current == bones.right.upperArm || current == bones.right.shoulder { return .right }
                    if current == bones.chest || current == bones.spine { return .torso }
                    if current == bones.hips { return .hem }
                    id = parents[current] ?? nil
                }
                return .torso
            }
            let labels = rig.joints.map { region($0.id) }
            for (id, influence) in binding.vertexWeights {
                if let slot = influence.slots.max(by: { influence.share($0) < influence.share($1) }) {
                    regions[id] = labels[Int(influence.joint(slot))]
                }
            }
        }
        var depths = [UInt64: Double]()
        var result = Clearance(ease: fittings.ease)
        func sample(_ action: AnimationClip, frame: Int, step: Int?, standing: Bool, bind: Bool = false) throws {
            try Task.checkCancellation()
            let between = step == nil
            if between { result.betweenFrames += 1 }
            let evaluation = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: action.id, frame: frame)
            guard !evaluation.hasErrors else { throw PolyCoreError.invalidOperation("Cannot evaluate clothing at frame \(frame).") }
            let pose = evaluation.pose
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let solved = try SkinningEvaluator.checkedSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves)
            func bent(_ id: ObjectID) -> MeshHandle? {
                if bind, let data = scene.objects[id]?.kind.meshData { return scene.meshes[data.meshID] }
                return SceneEvaluator.posedMesh(id, snapshot: scene, pose: pose, quality: .full, matrices: worlds, skeletons: [rig.id: solved])
            }
            guard let body = bent(made.bodyID), let cloth = bent(clothID),
                  let bodyWorld = worlds[made.bodyID], let clothWorld = worlds[clothID] else {
                throw PolyCoreError.invalidOperation("Could not evaluate the fitted surfaces at frame \(frame).")
            }
            let surface = try body.makeSurfaceIndex(targetToSource: bodyWorld, documentID: scene.documentID).get()
            let previousInside = result.inside, previousTrim = result.trimInside, previousTight = result.tight
            var panelHits = [Clearance.Region: Clearance.Contact](), trimHits = panelHits
            var lowest = Double.infinity, trimLowest = Double.infinity
            let motion: SkinningEvaluator.BoneMotion?
            if (collect || training != nil) && !between {
                let back = clothWorld.inverse
                let matrices = rig.joints.map { bone -> simd_double4x4 in
                    let bind = solved.place == nil ? bone.inverseBindMatrix : solved.jointInverseBindMatrices[bone.id] ?? bone.inverseBindMatrix
                    let now = solved.jointWorldMatrices[bone.id] ?? matrix_identity_double4x4
                    return back * now * bind * clothWorld
                }
                motion = SkinningEvaluator.BoneMotion(matrices, dual: binding.useDualQuaternion)
            } else { motion = nil }
            let start = result.samples
            defer { withExtendedLifetime(cloth) {} }
            for vertex in cloth.vertices {
                let panel = fabric.contains(vertex.id)
                guard panel || trim.contains(vertex.id) else { continue }
                let point = clothWorld.transformPoint(SIMD3(pgVec3d: vertex.position))
                guard let hit = surface.nearest(to: point) else { throw PolyCoreError.invalidOperation("No skin surface at frame \(frame).") }
                let gap = hit.distance * (simd_dot(point - hit.point, hit.normal) < 0 ? -1000 : 1000)
                if let training, let motion, gap < 36, let weights = binding.vertexWeights[vertex.id],
                   let i = shell.indices[vertex.id] {
                    let origin = motion.move(.zero, weights)
                    func column(_ axis: SIMD3<Double>) -> SIMD3<Double> {
                        clothWorld.transformDirection(motion.move(axis, weights) - origin)
                    }
                    let j = simd_double3x3(columns: (column([1,0,0]), column([0,1,0]), column([0,0,1])))
                    training(i, .init(surface: surface, origin: point, jacobian: j, fabric: panel,
                                      pose: standing, savedMM: gap))
                }
                if let region = regions[vertex.id] {
                    if panel && gap < (panelHits[region]?.gap ?? .infinity) {
                        panelHits[region] = .init(frame: frame, point: point, gap: gap)
                    } else if !panel && gap < (trimHits[region]?.gap ?? .infinity) {
                        trimHits[region] = .init(frame: frame, point: point, gap: gap)
                    }
                }
                // g is the derivative of the signed gap with respect to
                // local position. This works for either native skinning mode.
                // Leave room for the smoothing step, which shares the
                // correction with neighboring points. Trim wraps inward.
                let target = panel ? Clearance.target * 1.5 : 2
                if collect, let motion, gap < target, gap < depths[vertex.id, default: .infinity],
                   let weights = binding.vertexWeights[vertex.id] {
                    let origin = motion.move(.zero, weights)
                    func slope(_ axis: SIMD3<Double>) -> Double {
                        simd_dot(hit.normal, clothWorld.transformDirection(motion.move(axis, weights) - origin))
                    }
                    let g = SIMD3(slope([1,0,0]), slope([0,1,0]), slope([0,0,1]))
                    let distance = (target - gap) * 0.001
                    contacts[vertex.id] = g * (distance / max(simd_length_squared(g), 0.15))
                    depths[vertex.id] = gap
                }
                if !panel {
                    trimSample?(standing ? -1 : frame, vertex.id, gap)
                    result.trimSamples += 1
                    trimLowest = min(trimLowest, gap)
                    result.trimMinimum = min(result.trimMinimum, gap)
                    if gap < -0.01 {
                        result.trimInside += 1
                        if between { result.betweenTrimInside += 1 }
                    }
                    continue
                }
                result.samples += 1
                lowest = min(lowest, gap)
                if gap < -0.01 {
                    result.inside += 1
                    if between { result.betweenInside += 1 }
                }
                if gap < Clearance.target {
                    result.tight += 1
                    result.deficit += Clearance.target - gap
                }
                if gap < result.minimum {
                    result.minimum = gap
                    result.worstFrame = frame
                    result.worstStep = step ?? (frame - action.startFrame) * 24 / max(1, action.endFrame - action.startFrame)
                    result.worstIsPose = standing
                }
            }
            guard result.samples - start == fabric.count else { throw PolyCoreError.invalidOperation("Garment topology changed.") }
            if allFrames {
                result.timeline.append(.init(number: frame, inside: result.inside - previousInside,
                                             tight: result.tight - previousTight, trimInside: result.trimInside - previousTrim,
                                             minimum: lowest, trimMinimum: trimLowest, usedForFit: !between,
                                             fabric: panelHits, trim: trimHits))
            }
            result.frames += 1
        }
        var steps = [Int: Int]()
        for step in stride(from: 0, through: 24, by: 2) {
            let frame = clip.startFrame + (clip.endFrame - clip.startFrame) * step / 24
            if steps[frame] == nil { steps[frame] = step }
        }
        for frame in extra where steps[frame] == nil { steps[frame] = 0 }
        for frame in clip.startFrame...clip.endFrame where allFrames || steps[frame] != nil {
            try sample(clip, frame: frame, step: steps[frame], standing: false)
        }
        if applying != nil && allFrames {
            // Keep the bind mesh and the saved pose out of clip totals.
            let clipResult = result
            try sample(clip, frame: clip.startFrame, step: 0, standing: false, bind: true)
            let rest = result.timeline.last
            var picture: Clearance.Frame?
            if posture != nil {
                guard let pose = scene.clips.values.first(where: { $0.name.hasSuffix(" Picture Pose") }) else {
                    throw PolyCoreError.invalidOperation("Missing standing pose.")
                }
                try sample(pose, frame: pose.startFrame, step: 0, standing: true)
                picture = result.timeline.last
            }
            result = clipResult
            result.bind = rest
            result.standing = picture
        }
        if !allFrames, posture != nil {
            guard let pose = scene.clips.values.first(where: { $0.name.hasSuffix(" Picture Pose") }) else {
                throw PolyCoreError.invalidOperation("Missing standing pose.")
            }
            try sample(pose, frame: pose.startFrame, step: 0, standing: true)
        }
        return result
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
            let change = try HandPosing.command(for: request, in: scene, carriedMesh: nil,
                                                plainOverride: tune.articulated(request.plain)).command
            scene = try DocumentReducer.apply(command: change, to: scene, selection: .init(),
                                              nextRevision: start.revision).get().snapshot
        }
        return scene
    }
}

/// Strict intersections of the triangles actually used for display. A
/// coplanar overlap or a point/edge touch is not a transverse crossing.
struct StudioTriangle {
    typealias V = SIMD3<Double>
    let a, b, c, lo, hi: V
    let ids: SIMD3<UInt64>
    let slot: Int

    init(_ a: V, _ b: V, _ c: V, ids: SIMD3<UInt64> = .zero, slot: Int = 0) {
        self.a = a; self.b = b; self.c = c
        self.ids = ids; self.slot = slot
        lo = simd_min(a, simd_min(b, c))
        hi = simd_max(a, simd_max(b, c))
    }

    static func triangles(_ mesh: MeshHandle, world: simd_double4x4, slots: Int = .max) throws -> [Self] {
        let display = try mesh.triangulateDisplay().get().displayMesh
        defer { withExtendedLifetime((mesh, display)) {} }
        let vertices = display.vertices, indices = display.indices
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map {
            ($0.id, world.transformPoint(V(pgVec3d: $0.position)))
        })
        var result = [Self]()
        result.reserveCapacity(indices.count / 3)
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = vertices[Int(indices[i])], slot = Int(a.materialSlot)
            guard slot < slots else { continue }  // attached skin at the openings
            let ids = SIMD3(a.vertexID, vertices[Int(indices[i+1])].vertexID, vertices[Int(indices[i+2])].vertexID)
            guard let p = points[ids.x], let q = points[ids.y], let r = points[ids.z] else {
                throw PolyCoreError.invalidOperation("Missing vertex in the display surface.")
            }
            result.append(Self(p, q, r, ids: ids, slot: slot))
        }
        return result
    }

    func crosses(_ other: Self) -> (point: V, length: Double)? {
        guard !any(hi .< other.lo), !any(lo .> other.hi) else { return nil }
        // Intersect each triangle with the other's plane, then overlap
        // their two intervals along the shared line in meters.
        let eps = 1e-8
        func slice(_ t: Self, _ plane: Self) -> (V, V)? {
            let n = simd_cross(plane.b - plane.a, plane.c - plane.a)
            let size = simd_length(n)
            guard size > 1e-14 else { return nil }
            let s = simd_dot(t.a - plane.a, n), u = simd_dot(t.b - plane.a, n), v = simd_dot(t.c - plane.a, n)
            guard min(s,u,v) < -eps * size, max(s,u,v) > eps * size else { return nil }
            // Choose the vertex on the opposite side from both others.
            func cut(_ x: V, _ y: V, _ z: V, _ dx: Double, _ dy: Double, _ dz: Double) -> (V,V) {
                (x + (y - x) * (dx / (dx - dy)), x + (z - x) * (dx / (dx - dz)))
            }
            if (u < 0) == (v < 0) { return cut(t.a,t.b,t.c,s,u,v) }
            if (s < 0) == (v < 0) { return cut(t.b,t.a,t.c,u,s,v) }
            return cut(t.c,t.a,t.b,v,s,u)
        }
        guard let (p,q) = slice(self, other), let (r,s) = slice(other, self) else { return nil }
        let span = simd_distance(p, q)
        guard span > eps else { return nil }
        let axis = (q - p) / span
        let x = simd_dot(r-p,axis), y = simd_dot(s-p,axis)
        let start = max(0,min(x,y)), end = min(span,max(x,y))
        guard end - start > eps else { return nil }
        return (p + axis * ((start + end) / 2), end - start)
    }
}

/// Bucket triangles by their full bounds. De-duplicate visits when a
/// garment/body pair spans several cells. No sampling of edges or frames.
private struct StudioSkinGrid {
    typealias V = SIMD3<Double>
    let skin: [StudioTriangle]
    let start: V
    let scale: Double
    private var bins = [Int: [Int]]()
    private var seen: [Int]
    private var serial = 0

    init(_ mesh: MeshHandle, world: simd_double4x4) throws {
        skin = try StudioTriangle.triangles(mesh, world: world)
        let low = skin.reduce(V(repeating: .infinity)) { simd_min($0, $1.lo) }
        let high = skin.reduce(V(repeating: -.infinity)) { simd_max($0, $1.hi) }
        guard !skin.isEmpty, low.isFinite, high.isFinite else {
            throw PolyCoreError.invalidOperation("No finite body surface.")
        }
        start = low
        scale = 64 / max(0.001, (high - low).max())
        seen = Array(repeating: 0, count: skin.count)
        for (i,t) in skin.enumerated() {
            if i.isMultiple(of: 2048) { try Task.checkCancellation() }
            let box = bounds(t)
            for x in box.x { for y in box.y { for z in box.z {
                bins[x + 65 * (y + 65 * z), default: []].append(i)
            } } }
        }
    }

    private func bounds(_ t: StudioTriangle) -> (x: ClosedRange<Int>, y: ClosedRange<Int>, z: ClosedRange<Int>) {
        let a = simd_clamp((t.lo - start) * scale, V.zero, V(repeating: 64))
        let b = simd_clamp((t.hi - start) * scale, V.zero, V(repeating: 64))
        return (Int(a.x)...Int(b.x), Int(a.y)...Int(b.y), Int(a.z)...Int(b.z))
    }

    mutating func crossings(_ t: StudioTriangle, _ visit: (StudioTriangle, V, Double) -> Void) {
        serial += 1
        let box = bounds(t)
        for x in box.x { for y in box.y { for z in box.z {
            guard let list = bins[x + 65 * (y + 65 * z)] else { continue }
            for i in list where seen[i] != serial {
                seen[i] = serial
                if let hit = t.crosses(skin[i]) { visit(skin[i], hit.point, hit.length) }
            }
        } } }
    }
}

extension StudioCharacter {
    public struct PoseClothing: Sendable {
        /// Crossed counts unique garment faces. Pairs and summed segment length
        /// include every skin triangle. Inside and near are separate vertex tests.
        public struct Surface: Equatable, Sendable {
            public fileprivate(set) var crossed = 0, pairs = 0, inside = 0, near = 0
            public fileprivate(set) var lengthMM = 0.0, minimumMM = Double.infinity
        }
        public struct Area: Sendable {
            public fileprivate(set) var count = 0
            public fileprivate(set) var point = SIMD3<Double>.zero
            fileprivate var longest = 0.0
        }
        public struct Piece: Sendable {
            public let kind: Garment.Kind
            public let name: String
            public fileprivate(set) var fabric = Surface(), trim = Surface()
            public fileprivate(set) var regions = [Clearance.Region: Area]()
            public var crossed: Int { fabric.crossed + trim.crossed }
            public var lengthMM: Double { fabric.lengthMM + trim.lengthMM }
        }
        public let frame: Int
        public fileprivate(set) var pieces = [Piece]()
        public fileprivate(set) var trial: Piece?
        public fileprivate(set) var replacement: MotionFit?
        public fileprivate(set) var moved = 0
        public fileprivate(set) var maximumMM = 0.0
    }

    private struct Patch {
        var report: PoseClothing.Piece
        var affected = Set<UInt64>()
        var faces = [StudioTriangle]()
    }

    /// Inputs are the posed figure and the original unshifted garment meshes.
    /// Measure the saved and trial shells against exactly the same body.
    fileprivate func inspectClothing(_ scene: DocumentSnapshot, rig id: SkeletonID, wearer: ObjectID,
                                     clip: ClipID, frame: Int, adjusting kind: Garment.Kind?,
                                     region: Clearance.Region?, budgetMM: Double,
                                     compare: Garment.Kind? = nil, trial: MotionFit? = nil) throws -> PoseClothing {
        guard let rig = scene.skeletons[id], let action = scene.clips[clip],
              (action.startFrame...action.endFrame).contains(frame), (1...10).contains(budgetMM) else {
            throw PolyCoreError.invalidOperation("Choose a motion frame and a shift between 1 and 10 mm.")
        }
        func sample(_ frame: Int) throws -> (EvaluatedPose, [ObjectID: simd_double4x4], EvaluatedSkeleton,
                                              MeshHandle, simd_double4x4, MeshSurfaceIndex) {
            try Task.checkCancellation()
            let evaluation = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip, frame: frame)
            guard !evaluation.hasErrors else { throw PolyCoreError.invalidOperation("Cannot evaluate this pose.") }
            let pose = evaluation.pose
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let solved = try SkinningEvaluator.checkedSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves)
            guard let body = SceneEvaluator.posedMesh(wearer, snapshot: scene, pose: pose, quality: .full,
                                                      matrices: worlds, skeletons: [id: solved]), let world = worlds[wearer] else {
                throw PolyCoreError.invalidOperation("No posed body surface.")
            }
            let surface = try body.makeSurfaceIndex(targetToSource: world, documentID: scene.documentID).get()
            return (pose, worlds, solved, body, world, surface)
        }
        let (pose, worlds, solved, body, world, surface) = try sample(frame)
        var grid = try StudioSkinGrid(body, world: world)
        let human = try HumanBones(rig)
        var report = PoseClothing(frame: frame)
        let parents = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.parentJointID) })
        for piece in scene.garments(on: wearer) {
            try Task.checkCancellation()
            guard let garment = scene.objects[piece]?.garment, let data = scene.objects[piece]?.kind.meshData,
                  let binding = data.skinBinding, let original = scene.meshes[data.meshID], let place = worlds[piece] else {
                throw PolyCoreError.invalidOperation("A fitted piece is missing its skin or mesh.")
            }
            if let compare, garment.kind != compare { continue }
            let labels = rig.joints.map { node -> Clearance.Region in
                var current: JointID? = node.id
                while let bone = current {
                    if bone == human.left.upperArm || bone == human.left.shoulder || (garment.kind == .boots && bone == human.left.thigh) { return .left }
                    if bone == human.right.upperArm || bone == human.right.shoulder || (garment.kind == .boots && bone == human.right.thigh) { return .right }
                    if bone == human.chest || bone == human.spine { return .torso }
                    if bone == human.hips { return .hem }
                    current = parents[bone] ?? nil
                }
                return .torso
            }
            let shell = try Shell(original, slots: garment.tints.count)
            let saved = self[fit: garment.kind]
            let active = kind == garment.kind && saved?.clip == nil
            let title = garment.shirtShape == .blouse ? "Blouse" : garment.kind.title
            var zones = [UInt64: Clearance.Region]()
            for (key, weight) in binding.vertexWeights {
                if let i = weight.slots.max(by: { weight.share($0) < weight.share($1) }) {
                    let joint = Int(weight.joint(i))
                    guard labels.indices.contains(joint) else { throw PolyCoreError.invalidOperation("Missing clothing joint.") }
                    zones[key] = labels[joint]
                }
            }

            func inspect(_ fit: MotionFit?, collect: Bool) throws -> Patch {
                let bind = try fit.map { try shell.adjusted($0) } ?? original
                let cloth = SkinningEvaluator.deformMesh(baseMesh: bind, meshWorldMatrix: place, shapeKeys: data.shownShapeKeys(),
                                                         skinBinding: binding, evaluatedSkeleton: solved, pose: pose, skeleton: rig)
                defer { withExtendedLifetime(cloth) {} }
                let tris = try StudioTriangle.triangles(cloth, world: place, slots: garment.tints.count)
                var result = Patch(report: .init(kind: garment.kind, name: title))
                var panels = PoseClothing.Surface(), trim = PoseClothing.Surface()
                if collect { result.faces = tris }
                for (ordinal, t) in tris.enumerated() {
                    if ordinal.isMultiple(of: 256) { try Task.checkCancellation() }
                    let zone = zones[t.ids.y] == zones[t.ids.z] ? (zones[t.ids.y] ?? .torso) : (zones[t.ids.x] ?? .torso)
                    var pairs = 0, length = 0.0
                    grid.crossings(t) { _, point, extent in
                        length += extent
                        pairs += 1
                        var area = result.report.regions[zone] ?? PoseClothing.Area()
                        if extent > area.longest { area.longest = extent; area.point = point }
                        result.report.regions[zone] = area
                    }
                    if pairs > 0 {
                        if collect && (region == nil || region == zone) {
                            for k in 0..<3 { result.affected.insert(t.ids[k]) }
                        }
                        result.report.regions[zone, default: .init()].count += 1
                        if t.slot == 0 { panels.crossed += 1; panels.pairs += pairs; panels.lengthMM += length * 1000 }
                        else { trim.crossed += 1; trim.pairs += pairs; trim.lengthMM += length * 1000 }
                    }
                }
                for v in cloth.vertices {
                    let isPanel = shell.fabric.contains(v.id)
                    guard isPanel || shell.trim.contains(v.id) else { continue }
                    let p = place.transformPoint(SIMD3(pgVec3d: v.position))
                    guard let hit = surface.nearest(to: p) else { throw PolyCoreError.invalidOperation("Missing body sample.") }
                    let gap = hit.distance * (simd_dot(p - hit.point, hit.normal) < 0 ? -1000 : 1000)
                    var group = isPanel ? panels : trim
                    group.minimumMM = min(group.minimumMM, gap)
                    if gap < -0.01 { group.inside += 1 }
                    else if gap >= 0 && gap < 5 { group.near += 1 }
                    if isPanel { panels = group } else { trim = group }
                }
                result.report.fabric = panels
                result.report.trim = trim
                return result
            }
            let start = try inspect(saved, collect: active)
            report.pieces.append(start.report)
            if compare != nil {
                try Task.checkCancellation()
                if let trial { report.trial = try inspect(trial, collect: false).report }
                break
            }
            guard active, !start.affected.isEmpty else { continue }
            func skinMotion(_ solved: EvaluatedSkeleton, _ place: simd_double4x4) -> SkinningEvaluator.BoneMotion {
                let back = place.inverse
                let matrices = rig.joints.map { bone -> simd_double4x4 in
                    let bind = solved.place == nil ? bone.inverseBindMatrix : solved.jointInverseBindMatrices[bone.id] ?? bone.inverseBindMatrix
                    return back * (solved.jointWorldMatrices[bone.id] ?? matrix_identity_double4x4) * bind * place
                }
                return SkinningEvaluator.BoneMotion(matrices, dual: binding.useDualQuaternion)
            }
            let motion = skinMotion(solved, place)
            let zero = Array(repeating: SIMD3<Double>.zero, count: shell.positions.count)
            // Search only incident faces of crossed triangles. Score a bind-space
            // move with its posed position, guard the local orientation and
            // preserve the edge, attached-skin and total movement constraints.
            let initial = try saved?.moves(for: original) ?? zero
            let limit = saved?.limitMM ?? 14
            let ids = original.vertices.map(\.id)
            var points = zero
            var incident = Array(repeating: [SIMD3<Int>](), count: ids.count)
            for t in start.faces {
                guard let a = shell.indices[t.ids.x], let b = shell.indices[t.ids.y], let c = shell.indices[t.ids.z] else {
                    throw PolyCoreError.invalidOperation("Invalid fitted face.")
                }
                points[a] = t.a; points[b] = t.b; points[c] = t.c
                for i in [a,b,c] { incident[i].append([a,b,c]) }
            }
            let baseline = points
            let affected = ids.indices.filter {
                start.affected.contains(ids[$0]) && !shell.fixed.contains($0) && (region == nil || zones[ids[$0]] == region)
            }
            // Protect close points across the motion too. These additional
            // samples constrain the search, not the current-frame counts.
            var guards = Array(repeating: [Shell.Contact](), count: ids.count)
            let anchors = Set((0...16).map { action.startFrame + (action.endFrame - action.startFrame) * $0 / 16 })
            for f in anchors.sorted() where f != frame {
                let (_, transforms, other, _, _, skin) = try sample(f)
                guard let matrix = transforms[piece] else { throw PolyCoreError.invalidOperation("Missing garment transform.") }
                let bones = skinMotion(other, matrix)
                for i in affected {
                    guard let weights = binding.vertexWeights[ids[i]] else { continue }
                    let p = matrix.transformPoint(bones.move(shell.positions[i] + initial[i], weights))
                    guard let hit = skin.nearest(to: p), hit.distance < 0.018 else { continue }
                    let gap = hit.distance * (simd_dot(p - hit.point, hit.normal) < 0 ? -1000 : 1000)
                    let origin = bones.move(.zero, weights)
                    func axis(_ v: SIMD3<Double>) -> SIMD3<Double> {
                        matrix.transformDirection(bones.move(v, weights) - origin)
                    }
                    let j = simd_double3x3(columns: (axis([1,0,0]), axis([0,1,0]), axis([0,0,1])))
                    guards[i].append(.init(surface: skin, origin: p, jacobian: j,
                                            fabric: shell.fabric.contains(ids[i]), savedMM: gap))
                }
            }
            var next = initial
            let axes: [SIMD3<Double>] = [[1,0,0],[0,1,0],[0,0,1]]
            for step in [0.002, 0.001, 0.001, 0.0005, 0.0005, 0.00025, 0.00025, 0.00012] {
                try Task.checkCancellation()
                for (ordinal, i) in affected.enumerated() {
                    if ordinal.isMultiple(of: 32) { try Task.checkCancellation() }
                    guard let pull = binding.vertexWeights[ids[i]] else { continue }
                    let origin = motion.move(.zero, pull)
                    func position(_ delta: SIMD3<Double>) -> SIMD3<Double> {
                        baseline[i] + place.transformDirection(motion.move(delta - initial[i], pull) - origin)
                    }
                    func gap(_ point: SIMD3<Double>) -> Double {
                        guard let hit = surface.nearest(to: point) else { return -.infinity }
                        return hit.distance * (simd_dot(point - hit.point, hit.normal) < 0 ? -1000 : 1000)
                    }
                    let oldGap = gap(baseline[i])
                    func cost(_ move: SIMD3<Double>) -> Double {
                        let p = position(move)
                        let newGap = gap(p)
                        guard newGap >= min(0, oldGap) - 0.01 else { return .infinity }
                        let drift = simd_distance_squared(move, initial[i]) * 1e6
                        var score = 0.12 * drift + 2.75 * max(0, min(4,oldGap + 3) - newGap)
                        // A moving contact may leave one sample and approach another.
                        // At each point protect both frequency and worst depth
                        // over the guard frames, within the storage precision.
                        var extraInside = 0, deepest = 0.0, previousDepth = 0.0
                        for check in guards[i] {
                            let q = check.origin + check.jacobian * (move - initial[i])
                            guard let hit = check.surface.nearest(to: q) else { return .infinity }
                            let g = hit.distance * (simd_dot(q - hit.point, hit.normal) < 0 ? -1000 : 1000)
                            extraInside += (g < -0.01 ? 1 : 0) - (check.savedMM < -0.01 ? 1 : 0)
                            deepest = min(deepest, g)
                            previousDepth = min(previousDepth, check.savedMM)
                        }
                        guard extraInside <= 0, deepest >= previousDepth - 0.01 else { return .infinity }
                        for f in incident[i] {
                            let a = f.x == i ? p : points[f.x], b = f.y == i ? p : points[f.y], c = f.z == i ? p : points[f.z]
                            let normal = simd_cross(baseline[f.y] - baseline[f.x], baseline[f.z] - baseline[f.x])
                            guard simd_dot(normal, simd_cross(b-a,c-a)) > 0.55 * simd_length_squared(normal) else { return .infinity }
                            var hit = false
                            grid.crossings(StudioTriangle(a,b,c)) { _,_,len in
                                score += len * 1000 + (hit ? 0.5 : 12)
                                hit = true
                            }
                        }
                        return score
                    }
                    let center = next[i]
                    var best = cost(center)
                    for axis in axes {
                        for delta in [-step, step] {
                            let move = center + axis * min(budgetMM / 1000, abs(delta)) * (delta < 0 ? -1.0 : 1.0)
                            guard simd_length(move) <= limit / 1000, simd_distance(move, initial[i]) <= budgetMM / 1000 + 1e-10,
                                  shell.neighbors[i].allSatisfy({ j in
                                      simd_distance(move, next[j]) <= 0.34 * simd_distance(shell.positions[i], shell.positions[j])
                                  }) else { continue }
                            let trial = cost(move)
                            if trial < best {
                                best = trial
                                next[i] = move
                            }
                        }
                    }
                    points[i] = position(next[i])
                }
            }
            let fit = shell.packed(next, limitMM: limit)
            let shifts = try zip(fit.moves(for: original), initial).map { simd_distance($0,$1) * 1000 }
            guard let largest = shifts.max(), largest <= budgetMM + 0.02,
                  (try? shell.adjusted(fit)) != nil else { continue }
            // Remeasure the quantized result after full skinning and triangulation.
            let trial = try inspect(fit, collect: false).report
            let first = start.report
            guard trial.crossed < first.crossed, trial.lengthMM <= first.lengthMM,
                  trial.fabric.crossed <= first.fabric.crossed, trial.trim.crossed <= first.trim.crossed,
                  Clearance.Region.allCases.allSatisfy({
                      (trial.regions[$0]?.count ?? 0) <= (first.regions[$0]?.count ?? 0)
                  }),
                  trial.fabric.inside <= first.fabric.inside, trial.trim.inside <= first.trim.inside else { continue }
            if let region, (trial.regions[region]?.count ?? 0) >= (first.regions[region]?.count ?? 0) { continue }
            report.trial = trial
            report.replacement = fit
            report.maximumMM = largest
            report.moved = shifts.filter { $0 > 0.001 }.count
        }
        return report
    }
}

extension StudioCharacter.Preview {
    /// An automatic blink is timed by the temporary body's ID. A closed lid
    /// can trigger triangulation of the entire skin, changing contact even
    /// at a sleeve. Keep authored poses and expressions in both fit passes.
    mutating func clothingSource(_ recipe: StudioCharacter) throws -> FrameSource {
        try recipe.validate()
        var clean = recipe
        clean.clearGarmentFits()
        clean.autoBlink = false
        return try prepare(clean, animated: true)
    }

    /// Keep the character and animation cache warm while comparing two cuts.
    /// Only the garment-local offsets change between the two measurements.
    public mutating func clothing(_ recipe: StudioCharacter, frame: Int, adjusting: Garment.Kind? = nil,
                                  region: StudioCharacter.Clearance.Region? = nil,
                                  budgetMM: Double = 6) throws -> StudioCharacter.PoseClothing {
        let base = try clothingSource(recipe)
        guard let clip = base.clipID else { throw PolyCoreError.invalidOperation("Choose a motion to check clothing.") }
        return try recipe.inspectClothing(base.scene, rig: base.skeletonID, wearer: base.bodyID,
                                          clip: clip, frame: frame, adjusting: adjusting, region: region, budgetMM: budgetMM)
    }
}

/// A read-only comparison of one garment with its proposed rest shape.
/// Frames are whole, playable frames. No interpolated or unmeasured entries.
public struct StudioClothingRange: Sendable {
    public typealias Piece = StudioCharacter.PoseClothing.Piece
    public typealias Region = StudioCharacter.Clearance.Region

    public enum Coverage: String, CaseIterable, Sendable {
        case keys = "Pose keys", sampled = "Sample", all = "All frames"

        public func frames(in recipe: StudioCharacter, anchor: Int, last: Int) -> [Int] {
            guard last >= 0, (0...last).contains(anchor) else { return [] }
            if self == .all { return Array(0...last) }
            var chosen = Set([anchor])
            for region in StudioCharacter.PoseRegion.allCases {
                for key in recipe.poseKeys(region, last: last) { chosen.insert(key.frame) }
            }
            if self == .sampled {
                for i in 0...8 { chosen.insert(last * i / 8) }
            }
            return chosen.sorted()
        }
    }

    public enum Metric: String, CaseIterable, Sendable {
        case crossed = "All crossings", fabric = "Fabric", trim = "Trim"
        case left = "Left", right = "Right", torso = "Torso", hem = "Hip / hem"
        case length = "Intersection mm", inside = "Inside samples"

        public var region: Region? {
            switch self {
            case .left: .left
            case .right: .right
            case .torso: .torso
            case .hem: .hem
            default: nil
            }
        }

        public func value(_ piece: Piece) -> Double {
            switch self {
            case .crossed: Double(piece.crossed)
            case .fabric: Double(piece.fabric.crossed)
            case .trim: Double(piece.trim.crossed)
            case .length: piece.lengthMM
            case .inside: Double(piece.fabric.inside + piece.trim.inside)
            default: Double(region.flatMap { piece.regions[$0]?.count } ?? 0)
            }
        }

        public func increased(_ row: Frame) -> Bool {
            row.change(self) > (self == .length ? 0.01 : 0)
        }
    }

    public struct Frame: Sendable {
        public let number: Int
        public let source: Piece
        public let adjusted: Piece?

        public init(number: Int, source: Piece, adjusted: Piece?) {
            self.number = number
            self.source = source
            self.adjusted = adjusted
        }

        public func change(_ metric: Metric) -> Double {
            adjusted.map { metric.value($0) - metric.value(source) } ?? 0
        }

        public var regionalIncrease: Bool {
            Region.allCases.contains { area in
                (adjusted?.regions[area]?.count ?? 0) > (source.regions[area]?.count ?? 0)
            }
        }

        /// Use a common center even if that contact disappears in the trial.
        public func focus(_ metric: Metric) -> Region? {
            if let region = metric.region { return region }
            let regions = Region.allCases
            func count(_ r: Region) -> Int { source.regions[r]?.count ?? 0 }
            func increase(_ r: Region) -> Int { (adjusted?.regions[r]?.count ?? 0) - count(r) }
            if let worse = regions.max(by: { increase($0) < increase($1) }), increase(worse) > 0 { return worse }
            return regions.filter { count($0) > 0 }.max { count($0) < count($1) }
        }
    }

    /// Keep prior measurements when expanding a review. Changing the fit
    /// starts a fresh table. A partial scan never implies a clean frame.
    public struct Table: Sendable {
        public let anchor: Int
        public let last: Int
        public private(set) var rows: [Frame]

        public init(_ current: Frame, last: Int) {
            anchor = current.number
            self.last = last
            rows = [current]
        }

        public mutating func record(_ row: Frame) {
            guard (0...last).contains(row.number), !rows.contains(where: { $0.number == row.number }) else { return }
            rows.append(row)
            if rows.count > 1 && rows[rows.count - 2].number > row.number { rows.sort { $0.number < $1.number } }
        }

        public func pending(_ frames: [Int]) -> [Int] {
            let seen = Set(rows.map(\.number))
            return frames.filter { !seen.contains($0) }
        }

        public func worse(_ metric: Metric) -> [Frame] {
            rows.filter { metric.increased($0) }.sorted {
                let a = $0.change(metric), b = $1.change(metric)
                return a == b ? $0.number < $1.number : a > b
            }
        }

        public func peak(_ metric: Metric, adjusted: Bool) -> Frame? {
            func value(_ f: Frame) -> Double {
                metric.value(adjusted ? f.adjusted ?? f.source : f.source)
            }
            return rows.max { value($0) < value($1) }
        }

    }

    private let base: StudioCharacter.Preview.FrameSource
    private let recipe: StudioCharacter
    private let kind: Garment.Kind
    private let fit: StudioCharacter.MotionFit?

    /// Copy the warm model by value on a worker. The drawing actor can keep
    /// evaluating independent viewpoints and exact frames during the scan.
    public init(model: StudioCharacter.Preview, recipe: StudioCharacter,
                kind: Garment.Kind, trial: StudioCharacter.MotionFit?) throws {
        var model = model
        self.base = try model.clothingSource(recipe)
        self.recipe = recipe
        self.kind = kind
        self.fit = trial
    }

    public func measure(_ frame: Int) throws -> Frame {
        try Task.checkCancellation()
        guard let clip = base.clipID else { throw PolyCoreError.invalidOperation("Missing clothing motion.") }
        let pair = try recipe.inspectClothing(base.scene, rig: base.skeletonID, wearer: base.bodyID,
                                              clip: clip, frame: frame, adjusting: nil, region: nil, budgetMM: 6,
                                              compare: kind, trial: fit)
        guard let before = pair.pieces.first, before.kind == kind else {
            throw PolyCoreError.invalidOperation("The selected garment is unavailable.")
        }
        return Frame(number: frame, source: before, adjusted: pair.trial)
    }
}
