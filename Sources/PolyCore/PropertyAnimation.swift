import Foundation

public enum AnimatedChannel: String, Codable, CaseIterable, Sendable {
    case constraintInfluence
    case locationX, locationY, locationZ, scaleX, scaleY, scaleZ
    case lightIntensity, lightRed, lightGreen, lightBlue, cameraFocalLength
    case cameraSensorWidth, cameraSensorHeight, cameraShiftX, cameraShiftY, cameraFocusDistance, cameraFStop
    case baseRed, baseGreen, baseBlue, opacity, roughness, metallic, emissionRed, emissionGreen, emissionBlue
    case jointX, jointY, jointZ, jointAngle, shapeWeight
    case faceControlX, faceControlY
    case bevelWidth, thickness, deformFactor, modifierNumber, geometryInput, shaderInput, custom

    public var isObjectProperty: Bool {
        switch self {
        case .baseRed, .baseGreen, .baseBlue, .opacity, .roughness, .metallic, .emissionRed, .emissionGreen,
             .emissionBlue, .shaderInput, .jointX, .jointY, .jointZ, .jointAngle: false
        default: true
        }
    }

    public var component: Int {
        switch self {
        case .faceControlY, .locationY, .scaleY, .lightGreen, .baseGreen, .emissionGreen, .jointY: 1
        case .locationZ, .scaleZ, .lightBlue, .baseBlue, .emissionBlue, .jointZ: 2
        case .opacity: 3
        default: 0
        }
    }
}

/// Entity and element UUIDs survive renames and changes in array order.
/// String keys name a socket, a typed shader constant or a custom property.
public struct AnimatedPath: Hashable, Codable, Sendable, CustomStringConvertible {
    public let owner: UUID
    public let channel: AnimatedChannel
    public let element: UUID?
    public let key: String?

    public init(_ owner: UUID, _ channel: AnimatedChannel, element: UUID? = nil, key: String? = nil) {
        self.owner = owner
        self.channel = channel
        self.element = element
        self.key = key
    }

    public var description: String {
        [owner.uuidString, channel.rawValue, element?.uuidString, key].compactMap { $0 }.joined(separator: "/")
    }

    public func defaultValue(in doc: DocumentSnapshot, custom: [CustomProperty]) throws -> Double {
        let host = doc.objects[ObjectID(rawValue: owner)]
        let material = doc.materials[MaterialID(rawValue: owner)]
        let axis = channel.component
        let needsElement: Bool = switch channel {
        case .jointX, .jointY, .jointZ, .jointAngle, .shapeWeight, .faceControlX, .faceControlY, .bevelWidth, .thickness, .deformFactor, .modifierNumber, .geometryInput, .constraintInfluence: true
        default: false
        }
        let needsKey = channel == .geometryInput || channel == .shaderInput || channel == .custom || channel == .modifierNumber
        guard (element != nil) == needsElement, (key != nil) == needsKey,
              key.map({ !$0.isEmpty && $0.utf8.count <= 128 }) ?? true else {
            throw DriverError(description, "Invalid path components.")
        }
        switch channel {
        case .constraintInfluence:
            if let c = host?.constraints.first(where: { $0.id == element }), c.kind.influenceTakesKeys {
                return c.influence
            }
        case .locationX, .locationY, .locationZ:
            if let host { return host.transform.translation[axis] }
        case .scaleX, .scaleY, .scaleZ:
            if let host { return host.transform.scale[axis] }
        case .lightIntensity, .lightRed, .lightGreen, .lightBlue:
            if case .light(let light) = host?.kind {
                return channel == .lightIntensity ? light.intensity : light.color[axis]
            }
        case .cameraFocalLength:
            if case .camera(let camera) = host?.kind, case .perspective(let mm) = camera.projection { return mm }
        case .cameraSensorWidth, .cameraSensorHeight, .cameraShiftX, .cameraShiftY, .cameraFocusDistance, .cameraFStop:
            if let value = host?.kind.cameraData?.optics.value(of: channel) { return value }
        case .baseRed, .baseGreen, .baseBlue, .opacity:
            if let material { return material.baseColorFactor[axis] }
        case .roughness:
            if let material { return material.roughnessFactor }
        case .metallic:
            if let material { return material.metallicFactor }
        case .emissionRed, .emissionGreen, .emissionBlue:
            if let material { return material.emissiveFactor[axis] }
        case .jointX, .jointY, .jointZ, .jointAngle:
            if let rig = doc.skeletons[SkeletonID(rawValue: owner)],
               let joint = rig.joints.first(where: { $0.id.rawValue == element }) {
                let local = rig.poseOverrides[joint.id] ?? joint.restLocalTransform
                return channel == .jointAngle ? local.rotation.angularDistanceRadians(to: joint.restLocalTransform.rotation) : local.translation[axis]
            }
        case .shapeWeight:
            if let shape = host?.kind.meshData?.shapeKeys.first(where: { $0.id.rawValue == element }) { return shape.weight }
        case .faceControlX, .faceControlY:
            if let control = host?.kind.meshData?.faceControls.first(where: { $0.id == element }) { return control.value[axis] }
        case .bevelWidth, .thickness, .deformFactor:
            if let mod = host?.kind.meshData?.modifiers.first(where: { $0.id.rawValue == element }) {
                switch (channel, mod.kind) {
                case (.bevelWidth, .bevel(let width, _, _, _, _)): return width
                case (.thickness, .solidify(let value, _, _)): return value
                case (.deformFactor, .simpleDeform(_, _, _, let factor)): return factor
                default: break
                }
            }
        case .modifierNumber:
            if let key, let value = host?.kind.meshData?.modifiers.first(where: { $0.id.rawValue == element })?[number: key] { return value }
        case .geometryInput:
            if let node = host?.kind.meshData?.geometryGraph?.nodes.first(where: { $0.id.rawValue == element }),
               let key, case .float(let value) = node.parameters[key] { return value }
            if let graph = host?.kind.meshData?.geometryGraph, let key, let node = graph.nodes.first(where: { $0.id.rawValue == element }),
               case .float(let value) = graph.setting(key, of: node), node.kind == .group { return value }
            if let graph = host?.kind.meshData?.geometryGraph, graph.id.rawValue == element, let key,
               let value = graph.animatedValue(key) { return value }
        case .shaderInput:
            if let program = material?.shaderGraph?.program, !program.baked,
               let node = program.nodes.first(where: { $0.id == key && $0.op == .constant }),
               case .float(let value) = node.value { return value }
        case .custom:
            if host != nil, let property = custom.first(where: { $0.path == self }) { return property.value }
        }
        throw DriverError(description, "Missing or incompatible property.")
    }

    public func checked(_ value: Double) throws -> Double {
        guard value.isFinite else { throw DriverError(description, "Non-finite property value.") }
        // A curve or driver may overshoot these. They stop at the end of their travel, like the slider itself.
        if channel == .shapeWeight { return max(ShapeKey.limits.lowerBound, min(ShapeKey.limits.upperBound, value)) }
        if channel.isFaceControl { return max(-1, min(1, value)) }
        let valid: Bool = switch channel {
        case .baseRed, .baseGreen, .baseBlue, .opacity, .metallic, .roughness, .constraintInfluence,
             .lightRed, .lightGreen, .lightBlue: (0...1).contains(value)
        case .lightIntensity, .emissionRed, .emissionGreen, .emissionBlue: value >= 0
        case .cameraFocalLength, .bevelWidth: value > 0
        case .cameraSensorWidth, .cameraSensorHeight: CameraOptics.sensorRange.contains(value)
        case .cameraShiftX, .cameraShiftY: CameraOptics.shiftRange.contains(value)
        case .cameraFocusDistance: CameraFocus.distanceRange.contains(value)
        case .cameraFStop: CameraFocus.fStopRange.contains(value)
        case .scaleX, .scaleY, .scaleZ, .thickness: abs(value) >= 1e-9
        default: true
        }
        guard valid else { throw DriverError(description, "Property value \(value) is outside its valid range.") }
        return value
    }
}

public struct PropertyCurve: Codable, Hashable, Sendable, Identifiable {
    public let id: TrackID
    public let clipID: ClipID
    public let target: AnimatedPath
    public var keys: [Keyframe]
    public var extrapolation: TrackExtrapolation
    public var channel: ActionChannel?
    public init(id: TrackID = TrackID(), clipID: ClipID, target: AnimatedPath, keys: [Keyframe],
                extrapolation: TrackExtrapolation = .constant, channel: ActionChannel? = nil) {
        self.id = id
        self.clipID = clipID
        self.target = target
        self.keys = keys.sorted { $0.tick < $1.tick }
        self.extrapolation = extrapolation
        self.channel = channel
    }
}

public struct PropertyDriver: Codable, Hashable, Sendable {
    public let target: AnimatedPath
    public var expression: String
    public var variables: [String: AnimatedPath]
    public init(target: AnimatedPath, expression: String, variables: [String: AnimatedPath] = [:]) {
        self.target = target
        self.expression = expression
        self.variables = variables
    }
}

public struct CustomProperty: Codable, Hashable, Sendable {
    public let path: AnimatedPath
    public var value: Double
    public init(objectID: ObjectID, key: String, value: Double) {
        path = .init(objectID.rawValue, .custom, key: key)
        self.value = value
    }
}

public struct PropertyAnimation: Codable, Hashable, Sendable {
    public var curves: [PropertyCurve]
    public var drivers: [PropertyDriver]
    public var custom: [CustomProperty]
    public init(curves: [PropertyCurve] = [], drivers: [PropertyDriver] = [], custom: [CustomProperty] = []) {
        self.curves = curves
        self.drivers = drivers
        self.custom = custom
    }

    public var isEmpty: Bool { curves.isEmpty && drivers.isEmpty && custom.isEmpty }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public func validate(in doc: DocumentSnapshot) throws { _ = try plan(in: doc) }

    public struct Step: Sendable {
        public let driver: PropertyDriver
        public let expression: DriverExpression
    }

    public func plan(in doc: DocumentSnapshot) throws -> [Step] {
        guard curves.count <= 4096, drivers.count <= 512, custom.count <= 4096 else {
            throw DriverError("propertyAnimation", "Animation resource limit exceeded.")
        }
        var settings = Set<AnimatedPath>()
        for property in custom {
            guard property.path.channel == .custom, property.value.isFinite, settings.insert(property.path).inserted else {
                throw DriverError(property.path.description, "Invalid or duplicate custom property.")
            }
            _ = try property.path.defaultValue(in: doc, custom: custom)
        }
        var targets = [ClipID: Set<AnimatedPath>]()
        var ids = Set<TrackID>()
        for curve in curves {
            guard doc.clips[curve.clipID] != nil, ids.insert(curve.id).inserted,
                  curve.channel == nil || curve.channel?.trackID == curve.id,
                  targets[curve.clipID, default: []].insert(curve.target).inserted, curve.target.channel != .jointAngle,
                  (1...100_000).contains(curve.keys.count) else {
                throw DriverError(curve.target.description, "Missing clip, invalid key count, read-only or duplicate curve.")
            }
            _ = try curve.target.defaultValue(in: doc, custom: custom)
            var last = Int64.min
            for key in curve.keys {
                guard key.tick > last, key.tick.magnitude <= 1 << 60,
                      case .scalar(let v) = key.value, v.isFinite,
                      [key.inTangent, key.outTangent].allSatisfy({ $0 == nil || ($0?.count == 1 && $0?.first?.isFinite == true) }) else {
                    throw DriverError(curve.target.description, "Keys must be finite, scalar and strictly increasing.")
                }
                last = key.tick
            }
            try curve.channel?.validate(keys: curve.keys, isQuaternion: false)
        }

        var outputs = [AnimatedPath: Step]()
        for driver in drivers {
            let path = driver.target.description
            guard outputs[driver.target] == nil, driver.variables.count <= 16, driver.target.channel != .jointAngle else {
                throw DriverError(path, "Duplicate driver, read-only target or too many inputs.")
            }
            _ = try driver.target.defaultValue(in: doc, custom: custom)
            let expression = try DriverExpression(driver.expression, path: path)
            guard expression.variables.subtracting(["time","tick"]) == Set(driver.variables.keys) else {
                throw DriverError(path, "Bind exactly the named inputs. Time and tick are reserved.")
            }
            for key in driver.variables.keys.sorted() {
                _ = try driver.variables[key]!.defaultValue(in: doc, custom: custom)
            }
            outputs[driver.target] = Step(driver: driver, expression: expression)
        }
        var complete = Set<AnimatedPath>(), stack = [AnimatedPath](), steps = [Step]()
        func visit(_ path: AnimatedPath) throws {
            guard !complete.contains(path), let step = outputs[path] else { return }
            if let start = stack.firstIndex(of: path) {
                let chain = (Array(stack[start...]) + [path]).map(\.description).joined(separator: " → ")
                throw DriverError(path.description, "Driver cycle: \(chain).")
            }
            stack.append(path)
            for key in step.driver.variables.keys.sorted() { try visit(step.driver.variables[key]!) }
            stack.removeLast()
            complete.insert(path)
            steps.append(step)
        }
        for driver in drivers { try visit(driver.target) }
        return steps
    }
}

extension AnimatedPath {
    /// A UUID identifies an owner only within the kind of resource named by its channel.
    enum Owner: Hashable {
        case object(ObjectID), skeleton(SkeletonID), material(MaterialID)
    }

    var typedOwner: Owner {
        if channel.isObjectProperty { return .object(ObjectID(rawValue: owner)) }
        if let joint = CurveTarget.property(self).joint { return .skeleton(joint.skeleton) }
        return .material(MaterialID(rawValue: owner))
    }
}

extension PropertyAnimation {
    /// Remove only settings owned by the deleted resources or by links that go with them.
    func removingOwners(_ ids: Set<AnimatedPath.Owner>, with links: [LostObjectLink] = []) -> PropertyAnimation? {
        func isGone(_ path: AnimatedPath) -> Bool { ids.contains(path.typedOwner) || links.removing(path) != nil }
        let result = PropertyAnimation(curves: curves.filter { !isGone($0.target) }, drivers: drivers.filter { !isGone($0.target) }, custom: custom.filter { !isGone($0.path) })
        return result.isEmpty ? nil : result
    }

    /// Handles and eases go with their keys. Settings that never had a key stay, so validation still refuses them.
    func droppingSettings(ofKeysRemovedFrom old: PropertyAnimation?) -> PropertyAnimation {
        var result = self
        let before = Dictionary((old?.curves ?? []).map { ($0.id, $0.keys) }) { a, _ in a }
        for i in curves.indices {
            guard var channel = curves[i].channel, let keys = before[curves[i].id], keys != curves[i].keys else { continue }
            let gone = Set(keys.map(\.id)).subtracting(curves[i].keys.map(\.id))
            channel.handles.removeAll { gone.contains($0.keyID) }
            channel.eases?.removeAll { gone.contains($0.keyID) }
            if channel.eases?.isEmpty == true { channel.eases = nil }
            result.curves[i].channel = channel
        }
        return result
    }
}
