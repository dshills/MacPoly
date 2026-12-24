import Foundation
import simd

/// Keep the authored values behind the abbreviated inspector text. Only edited cells are parsed.
public struct TransformFields: Sendable {
    public struct Vector: Sendable {
        public var x, y, z: String

        init(_ values: SIMD3<Double>, format: (Double) -> String) {
            x = format(values.x)
            y = format(values.y)
            z = format(values.z)
        }

        func edited(_ values: SIMD3<Double>, format: (Double) -> String,
                    parse: (String) -> Double?) throws -> SIMD3<Double> {
            var result = values
            for (axis, text) in [x, y, z].enumerated() where text != format(values[axis]) {
                guard let value = parse(text.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite else {
                    throw PolyCoreError.invalidOperation("Enter a finite transform value. Positions also accept m, cm and mm.")
                }
                result[axis] = value
            }
            return result
        }
    }

    public let objectID: ObjectID
    public let unit: LengthUnit
    private let local: Transform
    private let displayed: Transform
    private let parent: simd_double4x4?
    public let world: Bool
    public var position, rotation, scale: Vector

    /// `frame` is what the object's transform is relative to while a bone holds it, in place of its parent.
    public init(snapshot: DocumentSnapshot, object: SceneObject, world: Bool, frame: simd_double4x4? = nil) throws {
        objectID = object.id
        unit = snapshot.displayUnit
        local = object.transform
        self.world = world
        if world, let frame {
            parent = frame
        } else if world, let id = object.parentID {
            parent = snapshot.worldMatrix(objectID: id)
        } else if world, let placement = snapshot.placementTransform(for: object.collectionID), placement != .identity {
            parent = placement.matrix
        } else {
            parent = nil
        }
        if let parent {
            displayed = try Transform.decompose(matrix: parent * local.matrix)
        } else {
            displayed = local
        }
        position = Vector(displayed.translation, format: Self.lengthFormat(unit))
        rotation = Vector(displayed.rotation.toEulerXYZDegrees(), format: Self.angleFormat)
        scale = Vector(displayed.scale, format: Self.scaleFormat)
    }

    private static func lengthFormat(_ unit: LengthUnit) -> (Double) -> String {
        { value in
            // Turning a place into another space leaves traces far smaller than an atom.
            guard abs(value) > 1e-12 else { return "0" }
            let text = unit.format(value, maxFractionDigits: 4, includeUnit: false)
            return value != 0 && text == "0" ? String(unit.fromMeters(value)) : text
        }
    }

    private static func angleFormat(_ degrees: Double) -> String {
        let text = String(format: "%.2f", degrees)
        return text == "-0.00" ? "0.00" : text
    }
    private static func scaleFormat(_ value: Double) -> String {
        abs(value) < 0.0001 ? String(value) : String(format: "%.4f", value)
    }

    public func editedTransform() throws -> Transform? {
        var desired = displayed
        desired.translation = try position.edited(displayed.translation, format: Self.lengthFormat(unit)) {
            LengthUnit.parse($0, defaultUnit: unit)
        }
        desired.scale = try scale.edited(displayed.scale, format: Self.scaleFormat, parse: Double.init)
        let originalAngles = displayed.rotation.toEulerXYZDegrees()
        let angles = try rotation.edited(originalAngles, format: Self.angleFormat, parse: Double.init)
        if (0..<3).contains(where: { (angles[$0] - originalAngles[$0]).truncatingRemainder(dividingBy: 360) != 0 }) {
            desired.rotation = Quatd.fromEulerXYZDegrees(angles).ensuredSignContinuity(relativeTo: displayed.rotation)
        }
        guard desired != displayed else { return nil }
        try desired.validate()
        guard let parent else { return desired }

        // Apply translation as a delta so unaffected local axes do not round-trip through the parent.
        var result = local
        if desired.translation != displayed.translation {
            let inverse = parent.inverse
            guard inverse.isFinite else { throw TransformError.singularParentMatrix }
            result.translation += inverse.transformDirection(desired.translation - displayed.translation)
        }
        // Scaling a world basis column by a factor scales the same local column by that factor.
        // This preserves the original quaternion and which local axes were mirrored.
        result.scale *= desired.scale / displayed.scale
        if desired.rotation != displayed.rotation {
            // A rotated basis under nonuniform parent scale may require shear. Keep the local
            // scale signs on their authored axes instead of moving every reflection to X.
            let signs = SIMD3<Double>(result.scale.x.sign == .minus ? -1 : 1,
                                      result.scale.y.sign == .minus ? -1 : 1,
                                      result.scale.z.sign == .minus ? -1 : 1)
            desired.scale *= signs
            let converted = try Transform.reparent(worldMatrix: desired.matrix, newParentWorld: parent)
            result.rotation = converted.rotation.ensuredSignContinuity(relativeTo: local.rotation)
            let convertedScale = converted.scale * signs
            for i in 0..<3 where abs(result.scale[i] - convertedScale[i]) > 32 * result.scale[i].ulp {
                result.scale[i] = convertedScale[i]
            }
        }
        try result.validate()
        return result == local ? nil : result
    }

    /// The same edits on the object as it stands now. It may have moved since the fields were filled, and cells that nobody
    /// touched must never put it back.
    public func onto(_ scene: DocumentSnapshot, frame: simd_double4x4? = nil) throws -> TransformFields? {
        guard scene.displayUnit == unit, let object = scene.objects[objectID] else { return nil }
        var now = try TransformFields(snapshot: scene, object: object, world: world, frame: frame)
        func carry(_ mine: Vector, _ shown: Vector, _ target: inout Vector) {
            if mine.x != shown.x { target.x = mine.x }
            if mine.y != shown.y { target.y = mine.y }
            if mine.z != shown.z { target.z = mine.z }
        }
        carry(position, Vector(displayed.translation, format: Self.lengthFormat(unit)), &now.position)
        carry(rotation, Vector(displayed.rotation.toEulerXYZDegrees(), format: Self.angleFormat), &now.rotation)
        carry(scale, Vector(displayed.scale, format: Self.scaleFormat), &now.scale)
        return now
    }
}
