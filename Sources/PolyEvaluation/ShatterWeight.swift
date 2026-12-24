import Foundation
import PolyCore
import PolyGeometry
import simd

/// What the pieces of an object weigh, and what that means for their bonds.
enum ShatterWeight {
    /// Kilograms per cubic metre, about that of stone. The same for every strength, which only says how pieces hold together.
    static let density = 2_400.0
    /// For a mass that comes from the size.
    static let range = 0.05...100_000

    /// The mass the object has. Nil for the usual 1 kg, which it gets from Falls whatever its size.
    static func given(_ object: SceneObject) -> Double? {
        object.physics.flatMap { $0.mass == ObjectPhysics().mass ? nil : $0.mass }
    }

    static func mass(volume: Double) -> Double { simd_clamp(volume * density, range.lowerBound, range.upperBound) }

    /// See `ShatterGroup.sizeFactor`. What a bond feels when something lands grows with the size and the density. Balls,
    /// cups, blocks and statues from 0.1 to 3 m were dropped from their own height, or a metre, and set down at 0.1 m/s.
    /// With this number the usual strength lies between the two for all of them.
    static func sizeFactor(mass: Double, volume: Double) -> Double {
        simd_clamp(mass / (volume * density) * cbrt(volume) * 6, ShatterGroup.sizeFactorRange.lowerBound, ShatterGroup.sizeFactorRange.upperBound)
    }
}

extension Shatter {
    /// Kilograms of all pieces together, before the object is broken. Nil when only breaking it can tell, because modifiers,
    /// shape keys or sculpting change its volume.
    public static func mass(of object: SceneObject, in snapshot: DocumentSnapshot, settings: ShatterSettings) -> Double? {
        if let mass = settings.mass ?? ShatterWeight.given(object) { return mass }
        guard PhysicsShapeReader.isPlain(object, in: snapshot), let mesh = object.kind.meshData.flatMap({ snapshot.meshes[$0.meshID] }) else { return nil }
        let volume = abs(mesh.signedVolume * simd_determinant(snapshot.worldMatrix(objectID: object.id)))
        return volume > 0 && volume.isFinite ? ShatterWeight.mass(volume: volume) : nil
    }
}
