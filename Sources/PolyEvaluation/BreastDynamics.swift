import Foundation
import PolyCore
import simd

/// A reusable mask in the neutral frame of a paired anatomical region.
/// Local X points away from the midline on both sides. Y points up.
public enum AnatomyMask {
    public enum Side: String, Sendable, Codable { case left, right, both }
    public static let capacity = 256

    public struct Stamp: Hashable, Sendable, Codable {
        public let side: Side
        public let x, y, radius, value: Double

        public init(side: Side, x: Double, y: Double, radius: Double, value: Double) {
            self.side = side
            self.x = x
            self.y = y
            self.radius = radius
            self.value = value
        }

        fileprivate func validate() throws {
            guard (-1...1).contains(x), (-1...1).contains(y), (0.08...2).contains(radius),
                  (0...1).contains(value) else {
                throw PolyCoreError.invalidOperation("Use coordinates from −1 to 1, radius 0.08 to 2 and influence 0 to 1.")
            }
        }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: BreastDynamics.Field.self)
            for key in fields.allKeys where CodingKeys(stringValue: key.stringValue) == nil {
                throw DecodingError.dataCorruptedError(forKey: key, in: fields,
                    debugDescription: "Unknown mask field ‘\(key.stringValue)’.")
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(side: c.decode(Side.self, forKey: .side), x: c.decode(Double.self, forKey: .x),
                          y: c.decode(Double.self, forKey: .y), radius: c.decode(Double.self, forKey: .radius),
                          value: c.decode(Double.self, forKey: .value))
            try validate()
        }
    }

    /// Validate once before rasterizing the editor or binding thousands of points.
    public struct Field: Sendable {
        private let stamps: [Stamp]
        public init(_ stamps: [Stamp]?) throws {
            if let stamps, !(1...capacity).contains(stamps.count) {
                throw PolyCoreError.invalidOperation("Use 1 to \(capacity) mask stamps, or clear the mask.")
            }
            self.stamps = stamps ?? []
            for stamp in self.stamps { try stamp.validate() }
        }

        public func influence(left: Bool, x: Double, y: Double) -> Double {
            guard x*x + y*y < 1 else { return 0 }
            var fraction = 1.0
            for stamp in stamps where stamp.side == .both || stamp.side == (left ? .left : .right) {
                let dx = x - stamp.x, dy = y - stamp.y
                let d2 = dx*dx + dy*dy
                guard d2 < stamp.radius * stamp.radius else { continue }
                let t = min(1, 2 * (1 - d2.squareRoot() / stamp.radius))
                fraction += (stamp.value - fraction) * (t*t*(3 - 2*t))
            }
            return min(1, max(0, fraction))
        }
    }
}

/// Authored in a Studio recipe, independent of scene or generated joint IDs.
public struct BreastDynamics: Hashable, Codable, Sendable {
    public struct Shape: Hashable, Codable, Sendable {
        public var projection = 0.0
        public var spacing = 0.0
        public var placement = 0.0
        public var fullness = 0.0
        public init() {}
    }

    public var shape = Shape()
    public var enabled = true
    public var left = DynamicBone()
    /// Absent when the response settings are linked. Each side always has its own state.
    public var right: DynamicBone?
    public var garmentSupport = 0.0
    public var armContact = true
    public var mask: [AnatomyMask.Stamp]?

    public func maskInfluence(left: Bool, x: Double, y: Double) throws -> Double {
        guard (-1...1).contains(x), (-1...1).contains(y) else {
            throw PolyCoreError.invalidOperation("Mask coordinates must be between −1 and 1.")
        }
        return try AnatomyMask.Field(mask).influence(left: left, x: x, y: y)
    }

    public init() {}

    public func validate() throws {
        _ = try AnatomyMask.Field(mask)
        guard left.valid, right?.valid != false, (0...1).contains(garmentSupport),
              (0...1).contains(shape.projection),
              [shape.spacing, shape.placement, shape.fullness].allSatisfy({ (-1...1).contains($0) }) else {
            throw PolyCoreError.invalidOperation("Check the shape, support and movement ranges in Body Dynamics.")
        }
    }

    /// The region is defined in the neutral body's own coordinates. Use the
    /// same smooth field through the full thickness of a fitted top and trim.
    private struct Region {
        typealias V = SIMD3<Double>
        let height, width, span, center, spread, radius, vertical, depth: Double
        init(_ body: StudioCharacter, _ shape: Shape) {
            height = body.height
            width = min(height * 0.112 * body.width, height * (1 - body.head - body.legs - 0.022) * 0.62)
            span = height * (1 - body.head - body.legs - 0.022)
            center = height * body.legs + span * (0.695 + shape.placement * 0.048)
            spread = width * (0.465 + shape.spacing * 0.092)
            radius = width * (0.50 + shape.fullness * 0.06)
            vertical = span * (0.20 + shape.fullness * 0.026)
            depth = height * shape.projection * 0.032
        }
        // Axial motion changes the volume under the whole moving patch.
        // Keep the normal excursion small relative to both its radius and
        // the authored relief. Leave the tangential axes independent.
        var normalTravel: Double {
            min(height * 0.008, min(radius, vertical) * 0.024 + depth * 0.07)
        }

        func coordinates(_ p: V) -> SIMD2<Double> {
            [(abs(p.x) - spread) / radius, (p.y - center) / vertical]
        }

        func amount(_ p: V) -> Double {
            let x = abs(p.x)
            guard p.z > 0, x > width * 0.035, x < spread + radius, abs(p.y - center) < vertical else { return 0 }
            let uv = coordinates(p)
            let distance = simd_length_squared(uv)
            guard distance < 1 else { return 0 }
            func fade(_ x: Double) -> Double {
                let t = min(1, max(0, x))
                return t * t * (3 - 2 * t)
            }
            return fade(1 - distance) * fade((x / width - 0.035) / 0.20) * fade(p.z / (height * 0.036))
        }
    }

    public struct Setup: Sendable {
        public let scene: DocumentSnapshot
        public let controls: [DynamicMotion.Control]
        public let rigID: SkeletonID
        public let influenced: [ObjectID: Int]
        public let protected: [ObjectID: Int]
        fileprivate var seatPlanes: [JointID: Double] = [:]

        fileprivate var drive: DynamicMotion.StudioDrive?

        /// Only for newly generated Studio clips. Existing user clips use DynamicMotion.baked.
        public func animated(_ clips: [ClipID], idle: Set<ClipID> = []) throws -> DocumentSnapshot {
            guard !controls.isEmpty else { return scene }
            var result = scene
            if clips.isEmpty {
                let still = try DynamicMotion(scene: scene, rigID: rigID, clipID: nil, controls: controls, seatPlanes: seatPlanes,
                                              drive: drive, followsIdle: false)
                for (joint, transform) in still.transforms(at: 0) {
                    result.skeletons[rigID]?.poseOverrides[joint] = transform
                }
            }
            for id in clips {
                let motion = try DynamicMotion(scene: scene, rigID: rigID, clipID: id, controls: controls, seatPlanes: seatPlanes,
                                               drive: drive, followsIdle: idle.contains(id))
                result.clips[id]?.tracks += motion.tracks()
            }
            return result
        }
    }

    /// Always bind against the unmodified cut. The caller retains that cut for
    /// cancellation, undo, or rebuilding after a fit or settings change.
    public func prepare(_ recipe: StudioCharacter, in source: DocumentSnapshot, body: ObjectID) throws -> Setup {
        try validate()
        guard recipe.detail != .lowPoly, let rigID = source.objects[body]?.kind.meshData?.skinBinding?.skeletonID,
              var rig = source.skeletons[rigID], rig.joints.count <= 65534 else {
            throw PolyCoreError.invalidOperation("Choose a detailed Studio body with an editable skeleton.")
        }
        let human = try HumanBones(rig)
        let rest = rig.restWorldMatrices()
        guard let chest = rest[human.chest], let chestIndex = rig.joints.firstIndex(where: { $0.id == human.chest }),
              !rig.joints.contains(where: { ["Breast.L","Breast.R"].contains($0.name) }) else {
            throw PolyCoreError.invalidOperation("Choose the original cut before adding breast controls.")
        }
        let region = Region(recipe, shape)
        let field = try AnatomyMask.Field(mask)
        let frame = source.matrix(of: body, asSeenBy: rig)
        let original = rig.joints.count
        let armIndices = rig.joints.indices.filter {
            rig.joints[$0].id == human.left.upperArm || rig.joints[$0].id == human.right.upperArm
        }.map { UInt16($0) }
        var scene = source, controls = [DynamicMotion.Control]()
        let tops = source.objectOrder.filter { id in
            guard let obj = source.objects[id], obj.parentID == body, let garment = obj.garment else { return false }
            return garment.kind == .shirt || garment.kind == .jacket
        }
        if enabled {
            for leftSide in [true, false] {
                let x = region.spread * (leftSide ? 1.0 : -1.0)
                let p = frame.transformPoint([x, region.center, region.height * 0.061 + region.depth * 0.75])
                let local = Transform(translation: chest.inverse.transformPoint(p))
                let helper = JointNode(name: leftSide ? "Breast.L" : "Breast.R", parentJointID: human.chest,
                                       restLocalTransform: local, inverseBindMatrix: (chest * local.matrix).inverse,
                                       boneLength: region.height * 0.022)
                rig.joints.append(helper)
                var response = leftSide ? left : (right ?? left)
                if !tops.isEmpty { response.support = max(response.support, garmentSupport) }
                // The rib cage and midline remain outside the local travel envelope.
                response.travel.x = min(response.travel.x, region.spread * 0.50)
                response.travel.z = min(response.travel.z, region.normalTravel)
                var proxies = [DynamicMotion.Control.Collider]()
                if armContact {
                    // Match DetailedBody.Size.armR and the outer deltoid
                    // extent. Use Studio's individual girth controls so a slim
                    // runner isn't constrained by a taller, wider arm proxy.
                    let base = region.height * (recipe.body.face.style == .anime ? 0.0245 : 0.030)
                        * recipe.width.squareRoot()
                    let upper = base * 1.24 * recipe.controls.upperArm
                    let lower = base * 1.02 * recipe.controls.forearm
                    for arm in [human.left, human.right] {
                        proxies.append(.init(arm.upperArm, arm.forearm, radius: upper))
                        proxies.append(.init(arm.forearm, arm.hand, radius: lower))
                    }
                }
                controls.append(.init(helper.id, settings: response, colliders: proxies))
            }
            rig.bodyDynamics = controls
            scene.skeletons[rigID] = rig
        }
        var counts = [ObjectID: Int](), protected = [ObjectID: Int]()
        var eligible = [0, 0]
        for id in [body] + tops {
            try Task.checkCancellation()
            guard var data = scene.objects[id]?.kind.meshData, var skin = data.skinBinding,
                  skin.skeletonID == rigID, let mesh = scene.meshes[data.meshID] else {
                throw PolyCoreError.invalidOperation("Refit the top to the selected body before enabling dynamics.")
            }
            let into = frame.inverse * source.matrix(of: id, asSeenBy: rig)
            let back = into.inverse
            let base = UInt16(chestIndex)
            var points = [SIMD3<Double>]()
            points.reserveCapacity(mesh.vertexCount)
            defer { withExtendedLifetime(mesh) {} }
            for v in mesh.vertices {
                let position = SIMD3<Double>(pgVec3d: v.position)
                let p = into.transformPoint(position)
                let weight = region.amount(p)
                let lift = weight * region.depth
                points.append(lift > 0 ? back.transformPoint(p + SIMD3(0,0,lift)) : position)
                guard enabled, weight > 1e-5, let old = skin.vertexWeights[v.id], old.total(of: base) > 0 else { continue }
                let side = p.x > 0 ? 0 : 1
                // The underarm shares triangles with the sleeve. Keep that seam
                // attached and fade smoothly to the mobile chest farther inside.
                let arm = armIndices.reduce(Float(0)) { $0 + old.total(of: $1) }
                let t = max(0, 1 - arm / 0.08)
                // The rest lift and rig solve stay independent of paint. Return
                // the attenuated share to the chest on both skin and clothing.
                let available = old.total(of: base) * Float(0.90 * weight) * t * t * (3 - 2 * t)
                guard available > 1e-6 else { continue }
                let uv = region.coordinates(p)
                let taken = available * Float(field.influence(left: side == 0, x: uv.x, y: uv.y))
                // A fully pinned side is a valid edit. Distinguish it from a
                // generated cut that had no eligible points before masking.
                if taken <= 1e-6, id == body { eligible[side] += 1 }
                guard taken > 1e-6 else { continue }
                let next = UInt16(original + side)
                var pairs = old.shares.filter { $0.bone != base }
                pairs.append((base, old.total(of: base) - taken))
                pairs.append((next, taken))
                guard pairs.count <= VertexSkinInfluence.most,
                      let changed = VertexSkinInfluence(shares: pairs, limit: VertexSkinInfluence.most) else {
                    protected[id, default: 0] += 1
                    continue
                }
                skin.vertexWeights[v.id] = changed
                counts[id, default: 0] += 1
                if id == body { eligible[side] += 1 }
            }
            if region.depth > 0 {
                scene.meshes[data.meshID] = try mesh.rebuildingWithPositions(points).get()
            }
            data.skinBinding = skin
            scene.objects[id]?.kind = .mesh(data)
        }
        guard !enabled || (eligible.min() ?? 0) > 0 else {
            throw PolyCoreError.invalidOperation("The selected chest region has no mobile points. Check its weights.")
        }
        return Setup(scene: scene, controls: controls, rigID: rigID, influenced: counts, protected: protected)
    }
}

private let boneFields = ["frequency", "damping", "inertia", "gravityResponse", "travel", "support", "tiltDegrees"]

private func checkDynamicsKeys(_ scope: any Decoder, _ allowed: [String]) throws {
    let fields = try scope.container(keyedBy: BreastDynamics.Field.self)
    for key in fields.allKeys where !allowed.contains(key.stringValue) {
        throw DecodingError.dataCorruptedError(forKey: key, in: fields,
            debugDescription: "Unknown body dynamics field ‘\(key.stringValue)’.")
    }
}

/// Decode against the exact keys in the native schema. Swift's default Codable
/// decoder ignores unknown keys, which would drop misspelled edits on save.
extension BreastDynamics {
    fileprivate struct Field: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public init(from decoder: any Decoder) throws {
        try checkDynamicsKeys(decoder, ["shape", "enabled", "armContact", "garmentSupport", "left", "right", "mask"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try checkDynamicsKeys(c.superDecoder(forKey: .shape), ["projection", "spacing", "placement", "fullness"])
        for side: CodingKeys in [.left, .right] where c.contains(side) {
            if try c.decodeNil(forKey: side) { continue }
            try checkDynamicsKeys(c.superDecoder(forKey: side), boneFields)
        }
        mask = try c.decodeIfPresent([AnatomyMask.Stamp].self, forKey: .mask)
        shape = try c.decode(Shape.self, forKey: .shape)
        left = try c.decode(DynamicBone.self, forKey: .left)
        right = try c.decodeIfPresent(DynamicBone.self, forKey: .right)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        armContact = try c.decode(Bool.self, forKey: .armContact)
        garmentSupport = try c.decode(Double.self, forKey: .garmentSupport)
        try validate()
    }
}

extension StudioCharacter {
    /// A factory for explicit settings. No preset identifier is required to
    /// reload a saved character. The v1 defaults are locked by the migration tests.
    public enum DynamicsPreset: String, CaseIterable, Sendable {
        case naturalV1 = "natural-v1"
    }

    public enum DynamicsGroup: String, CaseIterable, Sendable {
        case chest = "breastDynamics", lower = "lowerBodyDynamics", upper = "upperBodyDynamics"
    }

    public var hasMissingDynamics: Bool {
        breastDynamics == nil || lowerBodyDynamics == nil || upperBodyDynamics == nil
    }

    /// Fill missing groups only. Explicitly disabled profiles, asymmetric
    /// overrides, painted masks and zero support are all authored settings.
    public func applyingDynamicsPreset(_ preset: DynamicsPreset, excluding skipped: Set<DynamicsGroup> = []) throws -> StudioCharacter {
        var result = self
        switch preset {
        case .naturalV1:
            if breastDynamics == nil, !skipped.contains(.chest) { result.breastDynamics = BreastDynamics() }
            if lowerBodyDynamics == nil, !skipped.contains(.lower) { result.lowerBodyDynamics = LowerBodyDynamics() }
            if upperBodyDynamics == nil, !skipped.contains(.upper) { result.upperBodyDynamics = UpperBodyDynamics() }
        }
        if motionFit?.clip != nil, !result.sameFitMotion(as: self) { result.motionFit = nil }
        _ = try result.encoded()
        return result
    }
}

extension StudioCharacter {
    /// Accepts just the breastDynamics member. Null removes the setup. A null
    /// right side relinks to left, while an omitted side preserves its state.
    public func applyingBreastDynamicsPatch(_ data: Data) throws -> StudioCharacter {
        typealias Object = [String: Any]
        guard data.count <= 256 * 1024 else { throw PolyCoreError.invalidOperation("Body Dynamics patch exceeds 256 KB.") }
        var result = self
        let patch = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        if patch is NSNull {
            result.breastDynamics = nil
        } else {
            guard let changes = patch as? Object,
                  var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(breastDynamics ?? .init())) as? Object
            else { throw PolyCoreError.invalidOperation("Supply an object or null for Body Dynamics.") }
            for key in ["shape", "left", "right", "enabled", "armContact", "garmentSupport", "mask"] {
                guard let value = changes[key] else { continue }
                if let fields = value as? Object, var base = (object[key] ?? (key == "right" ? object["left"] : nil)) as? Object {
                    for name in fields.keys where base[name] == nil {
                        throw PolyCoreError.invalidOperation("Unknown body dynamics setting ‘\(key).\(name)’.")
                    }
                    base.merge(fields) { _, new in new }
                    object[key] = base
                } else {
                    object[key] = value
                }
            }
            for key in changes.keys where !object.keys.contains(key) {
                throw PolyCoreError.invalidOperation("Unknown body dynamics setting ‘\(key)’.")
            }
            result.breastDynamics = try JSONDecoder().decode(BreastDynamics.self, from: JSONSerialization.data(withJSONObject: object))
        }
        // Mirror the Studio editor. A new cut invalidates all offsets. A
        // response-only change invalidates just the animated outerwear fit.
        if !result.sameCut(as: self) {
            result.clearGarmentFits()
        } else if motionFit?.clip != nil, !result.sameFitMotion(as: self) {
            result.motionFit = nil
        }
        _ = try result.encoded()
        return result
    }
}


/// Two independent pairs on the generated detailed Studio rig. All distances
/// are metres. An absent right response follows edits to the left response.
public struct LowerBodyDynamics: Hashable, Codable, Sendable {
    public struct Profile: Hashable, Codable, Sendable {
        public var enabled = true
        public var left: DynamicBone
        public var right: DynamicBone?
        public var mask: [AnatomyMask.Stamp]?

        fileprivate init(frequency: Double, travel: SIMD3<Double>) {
            left = DynamicBone()
            left.frequency = frequency
            left.damping = 0.82
            left.gravityResponse = 0.28
            left.travel = travel
            left.tiltDegrees = 3
        }

        public func maskInfluence(left: Bool, x: Double, y: Double) throws -> Double {
            guard (-1...1).contains(x), (-1...1).contains(y) else {
                throw PolyCoreError.invalidOperation("Mask coordinates must be between −1 and 1.")
            }
            return try AnatomyMask.Field(mask).influence(left: left, x: x, y: y)
        }

        fileprivate func validate() throws {
            _ = try AnatomyMask.Field(mask)
            guard left.valid, right?.valid != false else {
                throw PolyCoreError.invalidOperation("Check the lower-body response ranges.")
            }
        }

        public init(from decoder: any Decoder) throws {
            try checkDynamicsKeys(decoder, ["enabled", "left", "right", "mask"])
            let c = try decoder.container(keyedBy: CodingKeys.self)
            for side: CodingKeys in [.left, .right] where c.contains(side) {
                if try c.decodeNil(forKey: side) { continue }
                try checkDynamicsKeys(c.superDecoder(forKey: side), boneFields)
            }
            enabled = try c.decode(Bool.self, forKey: .enabled)
            left = try c.decode(DynamicBone.self, forKey: .left)
            right = try c.decodeIfPresent(DynamicBone.self, forKey: .right)
            mask = try c.decodeIfPresent([AnatomyMask.Stamp].self, forKey: .mask)
            try validate()
        }
    }

    public var enabled = true
    public var glutes = Profile(frequency: 4.2, travel: [0.010, 0.014, 0.012])
    public var thighs = Profile(frequency: 5, travel: [0.008, 0.010, 0.009])
    public var garmentSupport = 0.0
    /// Optional horizontal seat relative to the figure's floor, baked into Studio keys.
    public var seatHeight: Double?
    public init() {}

    public func validate() throws {
        try glutes.validate()
        try thighs.validate()
        guard (0...1).contains(garmentSupport), seatHeight.map({ (0.1...1.5).contains($0) }) ?? true else {
            throw PolyCoreError.invalidOperation("Use support from 0 to 1 and a seat height from 0.1 to 1.5 m.")
        }
    }

    public init(from decoder: any Decoder) throws {
        try checkDynamicsKeys(decoder, ["enabled", "glutes", "thighs", "garmentSupport", "seatHeight"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        glutes = try c.decode(Profile.self, forKey: .glutes)
        thighs = try c.decode(Profile.self, forKey: .thighs)
        garmentSupport = try c.decode(Double.self, forKey: .garmentSupport)
        seatHeight = try c.decodeIfPresent(Double.self, forKey: .seatHeight)
        try validate()
    }
}

extension StudioCharacter {
    /// Merge just the lowerBodyDynamics member. Whole arrays replace, null
    /// removes optional values, and the updated left seeds a new right.
    public func applyingLowerBodyDynamicsPatch(_ data: Data) throws -> StudioCharacter {
        var result = self
        result.lowerBodyDynamics = try Self.mergingDynamics(data, with: lowerBodyDynamics ?? .init())
        if motionFit?.clip != nil, !result.sameFitMotion(as: self) { result.motionFit = nil }
        _ = try result.encoded()
        return result
    }

    public func applyingUpperBodyDynamicsPatch(_ data: Data) throws -> StudioCharacter {
        var result = self
        result.upperBodyDynamics = try Self.mergingDynamics(data, with: upperBodyDynamics ?? .init())
        if motionFit?.clip != nil, !result.sameFitMotion(as: self) { result.motionFit = nil }
        _ = try result.encoded()
        return result
    }

    private static func mergingDynamics<T: Codable>(_ data: Data, with initialValue: T) throws -> T? {
        typealias Object = [String: Any]
        guard data.count <= 256 * 1024 else { throw PolyCoreError.invalidOperation("Body dynamics patch exceeds 256 KB.") }
        let patch = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        if patch is NSNull {
            return nil
        }
        guard let changes = patch as? Object else {
            throw PolyCoreError.invalidOperation("Supply an object or null for Body Dynamics.")
        }
        func merge(_ changes: Object, into base: Object) -> Object {
            var next = base
            // Right is intentionally last. No other key depends on edit order.
            for key in changes.keys.sorted() {
                if let edit = changes[key] as? Object,
                   let old = (next[key] ?? (key == "right" ? next["left"] : nil)) as? Object {
                    next[key] = merge(edit, into: old)
                } else {
                    next[key] = changes[key]
                }
            }
            return next
        }
        let initial = try JSONEncoder().encode(initialValue)
        guard let base = try JSONSerialization.jsonObject(with: initial) as? Object else {
            throw PolyCoreError.invalidOperation("Cannot read body dynamics settings.")
        }
        let merged = try JSONSerialization.data(withJSONObject: merge(changes, into: base))
        return try JSONDecoder().decode(T.self, from: merged)
    }
}

extension StudioCharacter {
    /// Build all regions before evaluating any clip. Both preview and insertion
    /// use the same bind order and one completed IK pose per solver sample.
    func dynamicsSetup(in source: DocumentSnapshot, body: ObjectID) throws -> BreastDynamics.Setup? {
        var setup = try breastDynamics?.prepare(self, in: source, body: body)
        if let lower = lowerBodyDynamics, lower.enabled, lower.glutes.enabled || lower.thighs.enabled {
            setup = try lower.bind(self, in: setup?.scene ?? source, body: body, upper: setup)
        }
        if let upper = upperBodyDynamics, upper.enabled,
           upper.abdomen.enabled || upper.waist.enabled || upper.upperArms.enabled {
            setup = try upper.bind(self, in: setup?.scene ?? source, body: body, prior: setup)
        }
        return setup
    }
}

extension LowerBodyDynamics {
    private typealias V = SIMD3<Double>
    private struct Patch {
        let left, rear: Bool
        let parent, helper: UInt16
        let center: V
        let radius, extent, height: Double
        let mask: AnatomyMask.Field

        func fraction(_ p: V) -> (available: Double, painted: Double) {
            guard (p.x > 0) == left else { return (0, 0) }
            let x = (abs(p.x) - abs(center.x)) / radius
            let y = (p.y - center.y) / extent
            let r2 = x*x + y*y
            guard r2 < 1 else { return (0, 0) }
            func fade(_ value: Double) -> Double {
                let t = min(1, max(0, value))
                return t*t*(3 - 2*t)
            }
            // Protect the central seam, belt, anterior hip fold and knee.
            let seam = fade((abs(p.x) / height - 0.009) / 0.021)
            let surface = rear ? fade((-p.z / height - 0.012) / 0.034)
                               : fade((0.88 - y) / 0.48)
            let available = 0.80 * fade(1 - r2) * seam * surface
            return (available, available * mask.influence(left: left, x: x, y: y))
        }
    }

    fileprivate func bind(_ recipe: StudioCharacter, in source: DocumentSnapshot, body: ObjectID,
                          upper: BreastDynamics.Setup?) throws -> BreastDynamics.Setup {
        try validate()
        guard recipe.detail != .lowPoly, let rigID = source.objects[body]?.kind.meshData?.skinBinding?.skeletonID,
              var rig = source.skeletons[rigID], rig.joints.count <= 65532 else {
            throw PolyCoreError.invalidOperation("Choose a detailed Studio body with an editable skeleton.")
        }
        let human = try HumanBones(rig)
        let rest = rig.restWorldMatrices()
        let frame = source.matrix(of: body, asSeenBy: rig)
        let local = frame.inverse
        let h = recipe.height, w = recipe.width, bulk = w.squareRoot()
        var scene = source, patches = [Patch]()
        var controls = upper?.controls ?? [], planes = [JointID: Double]()
        // Studio's fitted trousers and shorts are material panels of the
        // body cage. Separate fitted trousers use the same field. Free skirt
        // panels and their waistband belong to the existing cloth rig.
        let pants = source.objectOrder.filter {
            source.objects[$0]?.parentID == body && source.objects[$0]?.garment?.kind == .trousers
        }
        // Studio shirts and jackets end near the hip. Protect their lower
        // edge through flexion, then ease back to full transfer over the
        // exposed thigh. A short blouse leaves the region free. Skirt panels
        // have independent secondary motion, so reserve room under the yoke.
        let skirt = recipe.outfit == .layered || recipe.outfit == .pleated
        let longTop = recipe.fittings.outerwear == .shirt || recipe.fittings.outerwear == .jacket
        func clearance(at p: V) -> Double {
            if skirt { return 0.20 }
            guard longTop else { return 1 }
            let t = min(1, max(0, (recipe.legs - p.y / h - 0.042) / 0.055))
            return 0.20 + 0.80 * t*t*(3 - 2*t)
        }
        let fitted = !pants.isEmpty || recipe.outfit == .fitted || recipe.outfit == .shorts
        for (rear, profile) in [(true, glutes), (false, thighs)] where profile.enabled {
            let field = try AnatomyMask.Field(profile.mask)
            for left in [true, false] {
                let leg = left ? human.left : human.right
                let parent = rear ? human.hips : leg.thigh
                let name = (rear ? "Glute" : "UpperThigh") + (left ? ".L" : ".R")
                guard let world = rest[parent], let hip = rest[leg.thigh], let knee = rest[leg.shin],
                      let index = rig.joints.firstIndex(where: { $0.id == parent }),
                      !rig.joints.contains(where: { $0.name == name }) else {
                    throw PolyCoreError.invalidOperation("Choose the original Studio cut before binding \(name).")
                }
                let a = local.transformPoint(hip.transformPoint(.zero))
                let b = local.transformPoint(knee.transformPoint(.zero))
                let length = a.y - b.y
                guard length > 0 else { throw PolyCoreError.invalidOperation("Check the Studio leg proportions.") }
                // Match DetailedBody's seat and the actual resized femur.
                let center = rear ? V((left ? 1 : -1) * h * 0.042 * w, h * (recipe.legs - 0.018), -h * 0.034 * bulk)
                                  : a + (b - a) * 0.40
                let radius = h * (rear ? 0.053 * w : 0.078 * bulk)
                let extent = rear ? min(h * 0.041, length * 0.28) : length * 0.35
                let t = Transform(translation: world.inverse.transformPoint(frame.transformPoint(center)))
                let helper = JointNode(name: name, parentJointID: parent, restLocalTransform: t,
                                       inverseBindMatrix: (world * t.matrix).inverse, boneLength: h * 0.020)
                patches.append(Patch(left: left, rear: rear, parent: UInt16(index), helper: UInt16(rig.joints.count),
                                     center: center, radius: radius, extent: extent, height: h, mask: field))
                rig.joints.append(helper)
                var response = left ? profile.left : profile.right ?? profile.left
                if fitted { response.support = max(response.support, garmentSupport) }
                let limit = min(extent * 0.25, radius * 0.22)
                response.travel = simd_min(response.travel, V(repeating: limit))
                controls.append(.init(helper.id, settings: response))
                if let seatHeight {
                    let depth = h * (rear ? 0.042 : 0.050) * bulk
                    planes[helper.id] = frame.transformPoint([0, seatHeight + depth, 0]).y
                }
            }
        }
        rig.bodyDynamics = controls
        scene.skeletons[rigID] = rig
        var influenced = upper?.influenced ?? [:], protected = upper?.protected ?? [:]
        var eligible = Set<UInt16>()
        for id in [body] + pants {
            guard var data = scene.objects[id]?.kind.meshData, var skin = data.skinBinding,
                  skin.skeletonID == rigID, let mesh = scene.meshes[data.meshID] else {
                throw PolyCoreError.invalidOperation("Refit the trousers before enabling lower body motion.")
            }
            let into = local * source.matrix(of: id, asSeenBy: rig)
            defer { withExtendedLifetime(mesh) {} }
            for (i, v) in mesh.vertices.enumerated() {
                if i.isMultiple(of: 512) { try Task.checkCancellation() }
                let p = into.transformPoint(V(pgVec3d: v.position))
                guard p.y < h * (recipe.legs + 0.023), let old = skin.vertexWeights[v.id] else { continue }
                // Each side can draw only from its own two distinct donors.
                // Split each original share once. Overlap therefore stays
                // within 80% of the original pelvis + same-side thigh budget.
                var pairs = old.shares
                let originalCount = pairs.count
                for patch in patches {
                    let weights = patch.fraction(p)
                    guard weights.available > 0, let slot = pairs.firstIndex(where: { $0.bone == patch.parent }) else { continue }
                    if id == body { eligible.insert(patch.helper) }
                    let take = pairs[slot].share * Float(weights.painted * clearance(at: p))
                    guard take > 1e-6 else { continue }
                    pairs[slot].share -= take
                    pairs.append((patch.helper, take))
                }
                guard pairs.count > originalCount else { continue }
                guard pairs.count <= VertexSkinInfluence.most,
                      let next = VertexSkinInfluence(shares: pairs, limit: VertexSkinInfluence.most) else {
                    protected[id, default: 0] += 1
                    continue
                }
                skin.vertexWeights[v.id] = next
                influenced[id, default: 0] += 1
            }
            data.skinBinding = skin
            scene.objects[id]?.kind = .mesh(data)
        }
        guard eligible.count == patches.count else {
            throw PolyCoreError.invalidOperation("A lower body control has no eligible Studio weights.")
        }
        return .init(scene: scene, controls: controls, rigID: rigID, influenced: influenced,
                     protected: protected, seatPlanes: planes)
    }
}

/// Artist controls for the torso and upper arms. Breath is an input to the
/// attachment pose, independently adjustable from the spring response.
public struct UpperBodyDynamics: Hashable, Codable, Sendable {
    public typealias Profile = LowerBodyDynamics.Profile
    public enum Breathing: String, Codable, Sendable { case followPose, hold, off }
    public var enabled = true
    public var abdomen = Profile(frequency: 4.8, travel: [0.007, 0.009, 0.010])
    public var waist = Profile(frequency: 5.2, travel: [0.008, 0.007, 0.006])
    public var upperArms = Profile(frequency: 5.8, travel: [0.005, 0.008, 0.007])
    public var garmentSupport = 0.0
    public var armContact = true
    public var breathing = Breathing.followPose
    public var breathAmount = 0.55

    public init() {}

    public func validate() throws {
        try abdomen.validate()
        try waist.validate()
        try upperArms.validate()
        guard (0...1).contains(garmentSupport), (0...1).contains(breathAmount) else {
            throw PolyCoreError.invalidOperation("Use upper body support and breath amount from 0 to 1.")
        }
    }

    public init(from decoder: any Decoder) throws {
        try checkDynamicsKeys(decoder, ["enabled", "abdomen", "waist", "upperArms", "garmentSupport",
                                        "armContact", "breathing", "breathAmount"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        abdomen = try c.decode(Profile.self, forKey: .abdomen)
        waist = try c.decode(Profile.self, forKey: .waist)
        upperArms = try c.decode(Profile.self, forKey: .upperArms)
        garmentSupport = try c.decode(Double.self, forKey: .garmentSupport)
        armContact = try c.decode(Bool.self, forKey: .armContact)
        breathing = try c.decode(Breathing.self, forKey: .breathing)
        breathAmount = try c.decode(Double.self, forKey: .breathAmount)
        try validate()
    }
}

extension UpperBodyDynamics {
    private typealias V = SIMD3<Double>
    private enum Region: String { case abdomen = "Abdomen", waist = "Waist", arm = "UpperArmSoft" }

    private struct Patch {
        let region: Region
        let left: Bool
        let donor, helper: UInt16
        let center: V
        let radius, extent, partition, gain: Double
        let field: AnatomyMask.Field

        func fraction(_ p: V) -> (base: Double, masked: Double) {
            func smooth(_ value: Double) -> Double {
                let t = min(1, max(0, value))
                return t*t*(3 - 2*t)
            }
            let sign = left ? 1.0 : -1.0
            let x = (p.x - center.x) * sign / radius, y = (p.y - center.y) / extent
            let d = x*x + y*y
            guard d < 1 else { return (0,0) }
            let surface: Double
            if region == .arm {
                // X runs down the outstretched arm. Leave both joints fixed.
                surface = 1
            } else {
                // Partition the spine share before masking. Blending the
                // centerline avoids a stationary seam during inhalation.
                let side = smooth(0.5 + sign * p.x / (partition * 0.55))
                let flank = smooth(0.5 + (abs(p.x) - max(0, p.z)) / partition)
                if region == .abdomen {
                    surface = side * (1 - flank) * smooth(p.z / (radius * 0.48))
                } else {
                    surface = side * flank * smooth(abs(p.x) / radius)
                }
            }
            let base = gain * surface * smooth(1 - d)
            return (base, base * field.influence(left: left, x: x, y: y))
        }
    }

    fileprivate func bind(_ recipe: StudioCharacter, in source: DocumentSnapshot, body: ObjectID,
                          prior: BreastDynamics.Setup?) throws -> BreastDynamics.Setup {
        try validate()
        guard recipe.detail != .lowPoly, let rigID = source.objects[body]?.kind.meshData?.skinBinding?.skeletonID,
              var rig = source.skeletons[rigID], rig.joints.count <= 65530 else {
            throw PolyCoreError.invalidOperation("Choose a detailed Studio body with an editable skeleton.")
        }
        let human = try HumanBones(rig)
        let rest = rig.restWorldMatrices()
        guard let spine = human.spine, let hips = rest[human.hips], let chest = rest[human.chest] else {
            throw PolyCoreError.invalidOperation("The upper body needs a pelvis, spine and chest.")
        }
        let frame = source.matrix(of: body, asSeenBy: rig)
        let local = frame.inverse
        let h = recipe.height, w = recipe.width, hip = h * recipe.legs
        let trunk = h * (1 - recipe.head - recipe.legs - 0.022)
        let armRadius = h * (recipe.body.face.style == .anime ? 0.0245 : 0.030) * w.squareRoot()
        let tops = source.objectOrder.filter { id in
            guard let obj = source.objects[id], obj.parentID == body, let kind = obj.garment?.kind else { return false }
            return kind == .shirt || kind == .jacket
        }
        var drive = DynamicMotion.StudioDrive(hips: human.hips, chest: human.chest,
            chestUp: simd_normalize(chest.inverse.transformDirection(frame.transformDirection([0,1,0]))),
            hipsForward: simd_normalize(hips.inverse.transformDirection(frame.transformDirection([0,0,1]))),
            mode: breathing, style: recipe.controls.style)
        var scene = source, patches = [Patch]()
        var controls = prior?.controls ?? []
        let regions: [(Region, Profile)] = [(.abdomen, abdomen), (.waist, waist), (.arm, upperArms)]
        for (region, profile) in regions where profile.enabled {
            let field = try AnatomyMask.Field(profile.mask)
            for left in [true, false] {
                let sign = left ? 1.0 : -1.0
                let arm = left ? human.left : human.right
                let parent = region == .arm ? arm.upperArm : spine
                let name = region.rawValue + (left ? ".L" : ".R")
                guard let world = rest[parent], let elbow = rest[arm.forearm],
                      let index = rig.joints.firstIndex(where: { $0.id == parent }),
                      !rig.joints.contains(where: { $0.name == name }) else {
                    throw PolyCoreError.invalidOperation("Choose the original Studio cut before binding \(name).")
                }
                let center: V, radius: Double, extent: Double, expansion: V
                switch region {
                case .abdomen:
                    center = [sign * h * 0.022 * w, hip + trunk * 0.36, h * 0.052 * w.squareRoot()]
                    radius = h * 0.060 * w
                    extent = trunk * 0.154
                    expansion = [0, 0, 0.008]
                case .waist:
                    center = [sign * h * 0.071 * w, hip + trunk * 0.34, 0]
                    radius = h * 0.050 * w
                    extent = trunk * 0.134
                    expansion = [sign * 0.005, 0, 0]
                case .arm:
                    let a = local.transformPoint(world.transformPoint(.zero))
                    let b = local.transformPoint(elbow.transformPoint(.zero))
                    center = a + (b-a) * 0.51
                    radius = simd_distance(a,b) * 0.27
                    extent = armRadius * recipe.controls.upperArm * 1.65
                    expansion = .zero
                }
                let t = Transform(translation: world.inverse.transformPoint(frame.transformPoint(center)))
                let helper = JointNode(name: name, parentJointID: parent, restLocalTransform: t,
                                       inverseBindMatrix: (world * t.matrix).inverse, boneLength: h * 0.016)
                // Leave a larger fixed margin at the elbow and shoulder.
                // A fitted sleeve needs room when the arm crosses the trunk.
                let coverage = region == .arm && !tops.isEmpty ? min(1, recipe.fittings.sleeves / 0.60) : 0
                patches.append(Patch(region: region, left: left, donor: UInt16(index), helper: UInt16(rig.joints.count),
                                     center: center, radius: radius, extent: extent, partition: h * 0.055 * w,
                                     gain: 0.72 - 0.32 * coverage, field: field))
                rig.joints.append(helper)
                var response = left ? profile.left : profile.right ?? profile.left
                if !tops.isEmpty { response.support = max(response.support, garmentSupport) }
                let limit = min(radius, extent) * 0.15
                response.travel = simd_min(response.travel, V(repeating: limit))
                controls.append(.init(helper.id, settings: response))
                var nearby = [DynamicMotion.Control.Collider]()
                if armContact {
                    if region == .arm {
                        nearby.append(.init(human.hips, human.chest, radius: h * 0.079 * w + armRadius * recipe.controls.upperArm))
                    } else {
                        for limb in [human.left, human.right] {
                            nearby.append(.init(limb.upperArm, limb.forearm, radius: armRadius * 1.20 * recipe.controls.upperArm))
                            nearby.append(.init(limb.forearm, limb.hand, radius: armRadius * recipe.controls.forearm))
                        }
                    }
                }
                let direction = world.inverse.transformDirection(frame.transformDirection(expansion))
                let bent = simd_clamp(direction * breathAmount, -response.travel, response.travel)
                drive.attachments[helper.id] = .init(expansion: bent * (1 - response.support),
                                                     nearby: nearby, fade: h * 0.028)
            }
        }
        rig.bodyDynamics = controls
        scene.skeletons[rigID] = rig
        var influenced = prior?.influenced ?? [:], protected = prior?.protected ?? [:]
        var eligible = Set<UInt16>()
        for id in [body] + tops {
            guard var data = scene.objects[id]?.kind.meshData, var skin = data.skinBinding,
                  skin.skeletonID == rigID, let mesh = scene.meshes[data.meshID] else {
                throw PolyCoreError.invalidOperation("Refit the top before enabling upper body dynamics.")
            }
            let into = local * source.matrix(of: id, asSeenBy: rig)
            defer { withExtendedLifetime(mesh) {} }
            for (i,v) in mesh.vertices.enumerated() {
                if i.isMultiple(of: 512) { try Task.checkCancellation() }
                let p = into.transformPoint(V(pgVec3d: v.position))
                guard p.y > hip + trunk * 0.20, let old = skin.vertexWeights[v.id] else { continue }
                var pairs = old.shares
                let count = pairs.count
                for patch in patches {
                    let amount = patch.fraction(p)
                    guard amount.base > 1e-6, let slot = pairs.firstIndex(where: { $0.bone == patch.donor }) else { continue }
                    if id == body { eligible.insert(patch.helper) }
                    let share = old.total(of: patch.donor) * Float(amount.masked)
                    guard share > 1e-6 else { continue }
                    pairs[slot].share -= share
                    pairs.append((patch.helper, share))
                }
                guard pairs.count > count else { continue }
                guard pairs.count <= VertexSkinInfluence.most, pairs.allSatisfy({ $0.share >= 0 }),
                      let next = VertexSkinInfluence(shares: pairs, limit: VertexSkinInfluence.most) else {
                    protected[id, default: 0] += 1
                    continue
                }
                skin.vertexWeights[v.id] = next
                influenced[id, default: 0] += 1
            }
            data.skinBinding = skin
            scene.objects[id]?.kind = .mesh(data)
        }
        guard eligible.count == patches.count else {
            throw PolyCoreError.invalidOperation("An upper body control has no eligible points. Check the original Studio cut.")
        }
        return .init(scene: scene, controls: controls, rigID: rigID, influenced: influenced,
                     protected: protected, seatPlanes: prior?.seatPlanes ?? [:], drive: drive)
    }
}
