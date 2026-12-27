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

        /// Only for newly generated Studio clips. Existing user clips use DynamicMotion.baked.
        public func animated(_ clips: [ClipID]) throws -> DocumentSnapshot {
            guard !controls.isEmpty else { return scene }
            var result = scene
            if clips.isEmpty {
                let still = try DynamicMotion(scene: scene, rigID: rigID, clipID: nil, controls: controls)
                for (joint, transform) in still.transforms(at: 0) {
                    result.skeletons[rigID]?.poseOverrides[joint] = transform
                }
            }
            for id in clips {
                let motion = try DynamicMotion(scene: scene, rigID: rigID, clipID: id, controls: controls)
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
        func check(_ scope: any Decoder, _ allowed: [String]) throws {
            let fields = try scope.container(keyedBy: Field.self)
            for key in fields.allKeys where !allowed.contains(key.stringValue) {
                throw DecodingError.dataCorruptedError(forKey: key, in: fields,
                    debugDescription: "Unknown body dynamics field ‘\(key.stringValue)’.")
            }
        }
        try check(decoder, ["shape", "enabled", "armContact", "garmentSupport", "left", "right", "mask"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try check(c.superDecoder(forKey: .shape), ["projection", "spacing", "placement", "fullness"])
        for side: CodingKeys in [.left, .right] where c.contains(side) {
            if try c.decodeNil(forKey: side) { continue }
            try check(c.superDecoder(forKey: side),
                      ["frequency", "damping", "inertia", "gravityResponse", "travel", "support", "tiltDegrees"])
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
